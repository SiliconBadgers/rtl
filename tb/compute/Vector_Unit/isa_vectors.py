"""Generate directed SIMD cases from the signature catalogue."""

import argparse
import math
import re
import struct
from pathlib import Path

from isa_differential import numeric_cases

ROOT = Path(__file__).resolve().parents[3]
FAMILIES = ("CONTROL", "ALU", "PRODUCT", "REDUCE", "CAST", "SPECIAL", "DATA")
LANES = 4
OLD = 0xA5A5_A5A5_A5A5_A5A5


def signatures():
    """Read the published encodings and operand roles, independently of the RTL."""
    catalogue = (ROOT / "docs/simd-isa-signatures.md").read_text()
    for sig, name, *roles in re.findall(
        r"^\| `(\d+)` \| `([.\w]+)` \| (.*?) \| (.*?) \| (.*?) \| (.*?) \|",
        catalogue,
        re.MULTILINE,
    ):
        yield FAMILIES.index(name.split(".")[0]), int(sig), name, roles


def bits(value, kind):
    if kind.startswith("F"):
        return int.from_bytes(struct.pack(">e" if kind == "F16" else ">f", value), "big")
    width = int(kind.lstrip("IRAWU"))
    return value & ((1 << width) - 1)


def word(family, sig, d=4, a=1, b=2, c=0, pm=0):
    return (family << 29) | (sig << 22) | (d << 18) | (a << 13) | (b << 8) | (c << 3) | pm


def alu(operation, a, b, width):
    if operation in ("ADD", "ADD_SAT"):
        return a + b
    if operation in ("SUB", "SUB_SAT"):
        return a - b
    if operation == "EQ":
        return int(a == b)
    if operation == "LT":
        return int(a < b)
    if operation == "AND":
        return a & b
    if operation == "XOR":
        return a ^ b
    if operation == "SHL":
        return a << b if b < width else 0
    if operation == "SHR":
        return a >> b
    if operation == "CLZ":
        return width - (a & ((1 << width) - 1)).bit_length()
    if operation == "RSHIFT_RNE":
        return round(a / (1 << b))
    raise ValueError(operation)


def primary_case(family, sig, name, roles):
    d_kind, a_kind, b_kind, c_kind = (role.split()[0].strip("`") for role in roles)
    operation = name.split(".")[1].split("_F")[0]
    d = 12 if family == 3 else 4
    a = 1 if " (unused)" not in roles[1] else 0
    b = 2 if " (unused)" not in roles[2] else 0
    c = 3 if " (unused)" not in roles[3] else 0
    av = [5, 6, -7, -8] if a_kind.startswith(("I", "F")) else [5, 6, 7, 8]
    bv = [2, 3, 2, 3]
    cv = [1, 2, 3, 4]
    secondary = [OLD] * LANES
    predicate = 0
    vl = LANES

    if family == 0:
        d, a, b = [(0, 18, 0), (1, 0, 0), (1, 0, 0)][sig]
        vl = 1 if sig == 0 else LANES
        predicate = 15 if sig == 1 else 0
        result = [OLD] * LANES
    elif family == 1:
        if operation in ("SHL", "SHR", "RSHIFT_RNE"):
            bv = [1, 2, 1, 64]
        if operation == "CLZ":
            av[0] = 0
        if operation in ("EQ", "LT"):
            d = 1
            bv[0] = av[0]
            bv[1] = 9
            predicate = sum(
                alu(operation, x, y, 0) << lane
                for lane, (x, y) in enumerate(zip(av, bv, strict=True))
            )
            result = [OLD] * LANES
        elif operation == "SELECT":
            c = 0
            result = [bits(x, d_kind) for x in av]
        else:
            result = [
                bits(alu(operation, x, y, int(a_kind[1:])), d_kind)
                for x, y in zip(av, bv, strict=True)
            ]
    elif family == 2:
        if sig < 5:
            result = [x * y + z for x, y, z in zip(av, bv, cv, strict=True)]
        elif sig < 7:
            result = [round(x * y / (1 << z)) for x, y, z in zip(av, bv, cv, strict=True)]
        else:
            result = [x * y for x, y in zip(av, bv, strict=True)]
        result = [bits(x, d_kind) for x in result]
    elif family == 3:
        reducer = sum if sig < 6 else max if sig < 12 else min
        result = [OLD] * LANES
        result[0] = bits(reducer(av), d_kind)
    elif family == 4:
        if d_kind.startswith("U"):
            av = list(map(abs, av))
        bv = [0, 0, 0, 0] if d_kind.startswith("F") and a_kind.startswith("F") else [1, -1, -1, 0]
        scaled = [x * 2.0**e for x, e in zip(av, bv, strict=True)]
        result = [bits(x if d_kind.startswith("F") else round(x), d_kind) for x in scaled]
    elif family == 5:
        if sig < 2:
            values = [x / y for x, y in zip(av, bv, strict=True)]
        elif sig < 4:
            values = [1 / x for x in av]
        elif sig < 8:
            c = 5
            values = [math.trunc(x / y) for x, y in zip(av, bv, strict=True)]
            secondary = [bits(x - q * y, d_kind) for x, y, q in zip(av, bv, values, strict=True)]
        elif sig < 12:
            bv = [2] * LANES
            values = [round(x / y) for x, y in zip(av, bv, strict=True)]
        elif sig < 14:
            av = [0, 2, 16, (1 << int(a_kind[1:])) - 1]
            values = [math.isqrt(x) for x in av]
        elif sig < 16:
            av = [0, 1, -1, -4]
            values = [math.exp(x) for x in av]
        else:
            av = [1, 2, 4, 9]
            values = [1 / math.sqrt(x) for x in av]
        result = [bits(x, d_kind) for x in values]
    else:
        av = [0xDEAD_BEEF_FFFF_FC01, 0x1234_5678_7FC0_0001, 3, 4]
        bv = [3, 2, 1, 0]
        values = av if sig < 3 else [av[i] for i in bv] if sig < 6 else list(range(LANES))
        result = [bits(x, d_kind) for x in values]

    # Leave irrelevant operand registers populated. The encoding still uses zero
    # for every unused operand, as required by the ISA.
    # Keep all source bits for DATA so narrow copies and permutations must clear
    # the high portion of the destination themselves.
    if a_kind.startswith(("F", "I", "U")):
        av = [bits(x, a_kind) for x in av]
    elif not a_kind.startswith("RAW"):
        av = [0] * LANES
    bv = [bits(x, b_kind) if b_kind.startswith(("F", "I", "U", "RAW")) else 0 for x in bv]
    cv = [bits(x, c_kind) if c_kind.startswith(("F", "I", "U", "RAW")) else 0 for x in cv]
    return (
        name,
        word(family, sig, d, a, b, c),
        0,
        0,
        0,
        vl,
        predicate,
        av,
        bv,
        cv,
        result,
        secondary,
        0,
        0 if family == sig == 0 else LANES,
    )


def cases():
    defined = list(signatures())
    legal = {(family, sig) for family, sig, _, _ in defined}
    if len(defined) != 135 or len(legal) != 135:
        raise ValueError("expected 135 distinct catalogue signatures")
    for entry in defined:
        yield primary_case(*entry)

    # Invalid signatures must fault even with no enabled lanes.
    empty = [0] * LANES
    old = [OLD] * LANES
    for family in range(8):
        for sig in range(128):
            if (family, sig) not in legal:
                yield (
                    f"reserved_{family}_{sig}",
                    word(family, sig, 0, 0, 0),
                    0,
                    1,
                    0,
                    0,
                    0,
                    empty,
                    empty,
                    empty,
                    old,
                    old,
                    0,
                    0,
                )

    def directed(
        name,
        cmd,
        av=empty,
        bv=empty,
        cv=empty,
        result=old,
        secondary=old,
        *,
        strict=0,
        error=0,
        sat=0,
        vl=4,
        predicate=0,
        mask=0,
        start_vl=4,
    ):
        return (
            name,
            cmd,
            strict,
            error,
            sat,
            vl,
            predicate,
            av,
            bv,
            cv,
            result,
            secondary,
            mask,
            start_vl,
        )

    for stage, family, sig, av, bv, cv, result in (
        (0, 1, 82, [0x7FFF_FFFF, 2, 3, 4], [1, 3, 4, 5], empty, [0x7FFF_FFFF, 5, 7, 9]),
        (
            1,
            1,
            90,
            [0x8000_0000, 2, 3, 4],
            [1, 3, 4, 5],
            empty,
            [0x8000_0000, 0xFFFF_FFFF, 0xFFFF_FFFF, 0xFFFF_FFFF],
        ),
        (2, 2, 5, [0x7FFF_FFFF, 2, 3, 4], [2, 3, 4, 5], empty, [0x7FFF_FFFF, 6, 12, 20]),
        (3, 4, 50, [128, 2, 3, 4], empty, empty, [127, 2, 3, 4]),
    ):
        cmd = word(family, sig, c=3 if family == 2 else 0)
        yield directed(f"permissive_{stage}", cmd, av, bv, cv, result, sat=1 << (3 * stage))
        yield directed(f"strict_{stage}", cmd, av, bv, cv, strict=1, error=1, sat=1 << (3 * stage))
        yield directed(f"masked_strict_{stage}", cmd | 7, av, bv, cv, strict=1, predicate=0)

    yield directed(
        "enabled_lane_fault_is_atomic", word(5, 4, c=5), [7, 7, 7, 7], [2, 0, 2, 2], error=1
    )
    yield directed(
        "masked_divide_by_zero",
        word(5, 4, c=5, pm=1),
        [7, 7, 7, 7],
        [0, 2, 2, 0],
        result=[OLD, 3, 3, OLD],
        secondary=[OLD, 1, 1, OLD],
        predicate=6,
        mask=6,
    )
    yield directed(
        "invalid_permute_index_is_atomic", word(6, 5), [1, 2, 3, 4], [3, 4, 1, 0], error=1
    )
    yield directed(
        "permute_reads_disabled_source",
        word(6, 5, pm=1),
        [1, 2, 3, 4],
        [99, 3, 99, 99],
        result=[OLD, 4, OLD, OLD],
        predicate=2,
        mask=2,
    )
    yield directed(
        "select_has_distinct_predicate_and_mask",
        word(1, 34, c=2, pm=1),
        [1, 2, 3, 4],
        [5, 6, 7, 8],
        result=[OLD, 6, 7, OLD],
        predicate=6,
        mask=6,
    )
    yield directed("floating_nonfinite_is_atomic", word(1, 0), [0x3C00, 0x7C00, 0, 0], error=1)
    yield directed("unsigned_subtract_underflow", word(1, 11), [2, 2, 2, 2], [1, 3, 1, 1], error=1)
    yield directed(
        "signed_divide_overflow",
        word(5, 4, c=5),
        [0x8000_0000, 2, 2, 2],
        [0xFFFF_FFFF, 2, 2, 2],
        error=1,
    )
    yield directed("cast_exponent_out_of_range", word(4, 50), [1, 1, 1, 1], [0, 256, 0, 0], error=1)
    yield directed(
        "float_to_float_exponent_must_be_zero", word(4, 1), [0x3C00] * LANES, [0, 0, 1, 0], error=1
    )
    yield directed(
        "mulshift_exponent_out_of_range",
        word(2, 5, c=3),
        [1] * LANES,
        [1] * LANES,
        [0, 64, 0, 0],
        error=1,
    )
    yield directed(
        "vl_disables_numeric_fault",
        word(1, 0),
        [0x3C00, 0x3C00, 0x7C00, 0x7C00],
        [0x3C00] * LANES,
        result=[0x4000, 0x4000, OLD, OLD],
        vl=2,
        start_vl=2,
    )
    yield directed(
        "pnot_keeps_predicate_above_vl",
        word(0, 2, d=1, a=0, b=0),
        vl=2,
        start_vl=2,
        predicate=12,
        mask=15,
    )
    yield directed("vl_zero_skips_divisor_validation", word(5, 4, c=5), vl=0, start_vl=0)
    yield directed(
        "empty_f16_min_writes_zero",
        word(3, 12, d=12, b=0),
        result=[0, OLD, OLD, OLD],
        vl=0,
        start_vl=0,
    )
    yield directed(
        "f16_min_keeps_first_signed_zero",
        word(3, 12, d=12, b=0),
        [0x8000, 0, 0, 0],
        result=[0x8000, OLD, OLD, OLD],
    )
    # Adjacent physical pairs produce zero; a sequential fold would produce negative one.
    yield directed(
        "floating_sum_uses_physical_tree",
        word(3, 1, d=12, b=0),
        [bits(x, "F32") for x in (2**24, 1, -(2**24), -1)],
        result=[0, OLD, OLD, OLD],
    )
    # The exact product leaves -2^-20 after cancellation. A rounded F16 product leaves zero.
    yield directed(
        "fma_rounds_only_after_addition",
        word(2, 0, c=3),
        [0x3C01] * LANES,
        [0x3BFE] * LANES,
        [0xBC00] * LANES,
        result=[0x8010] * LANES,
    )
    yield directed(
        "cast_retains_subnormals_and_rounds_ties",
        word(4, 48),
        [1, 3, 0xFFFF_FFFD, 2],
        [0xFFFF_FFE7] * LANES,
        result=[0, 2, 0x8002, 1],
    )
    yield directed(
        "cast_negative_to_unsigned_saturates",
        word(4, 51),
        [0xFFFF_FFFF, 0, 1, 2],
        result=[0, 0, 1, 2],
        sat=1 << 9,
    )
    yield directed(
        "masked_saturation_allows_other_writes",
        word(1, 82, pm=1),
        [0x7FFF_FFFF, 2, 3, 4],
        [1] * LANES,
        result=[OLD, 3, 4, OLD],
        strict=1,
        predicate=6,
        mask=6,
    )
    yield directed("integer_sum_overflow", word(3, 3, d=12, b=0), [(1 << 63) - 1, 1, 0, 0], error=1)
    yield directed(
        "count_multiple_saturations",
        word(1, 84),
        [0x7FFF_FFFF_FFFF_FFFF, 0x8000_0000_0000_0000, 5, 6],
        [1, 0xFFFF_FFFF_FFFF_FFFF, 3, 4],
        result=[0x7FFF_FFFF_FFFF_FFFF, 0x8000_0000_0000_0000, 8, 10],
        sat=2,
    )
    for name, cmd, av, bv in (
        ("signed_add_overflow", word(1, 2), [0x7FFF_FFFF] * LANES, [1] * LANES),
        ("signed_product_overflow", word(2, 7), [0x7FFF_FFFF_FFFF_FFFF] * LANES, [2] * LANES),
        ("unsigned_product_overflow", word(2, 8), [0xFFFF_FFFF_FFFF_FFFF] * LANES, [2] * LANES),
        ("f16_add_overflow", word(1, 0), [0x7BFF] * LANES, [0x7BFF] * LANES),
        ("float_cast_overflow", word(4, 8), [bits(1e6, "F32")] * LANES, empty),
        ("f16_division_negative_zero", word(5, 0), [0x3C00] * LANES, [0x8000] * LANES),
        ("f32_exponential_overflow", word(5, 15, b=0), [bits(100, "F32")] * LANES, empty),
        ("f16_rsqrt_negative_operand", word(5, 16, b=0), [0xBC00] * LANES, empty),
    ):
        yield directed(name, cmd, av, bv, error=1)
    yield directed(
        "scalar_select_uses_lowest_enabled_lane",
        word(1, 34, d=12, a=18, b=8, c=2, pm=1),
        result=[4, OLD, OLD, OLD],
        predicate=6,
        mask=6,
    )
    yield directed(
        "scalar_divmod_writes_both_outputs",
        word(5, 4, d=12, a=8, b=9, c=13),
        result=[2, OLD, OLD, OLD],
        secondary=[0, OLD, OLD, OLD],
    )
    yield directed(
        "scalar_divmod_fault_preserves_outputs", word(5, 4, d=12, a=8, b=16, c=13), error=1
    )
    yield directed(
        "scalar_copy_of_raw_ones",
        word(6, 2, d=12, a=19, b=0),
        result=[(1 << 64) - 1, OLD, OLD, OLD],
    )
    yield directed(
        "in_place_permute_snapshots_sources",
        word(6, 5, a=4),
        [1, 2, 3, 4],
        [3, 2, 1, 0],
        result=[4, 3, 2, 1],
    )
    for name, cmd in (
        ("scalar_vector_input", word(1, 3, d=12)),
        ("nonzero_unused_operand", word(6, 0)),
        ("reserved_register_code", word(6, 0, a=20, b=0)),
        ("predicate_zero_destination", word(1, 18, d=0)),
        ("predicate_choice_out_of_range", word(1, 34, c=8)),
        ("masked_control", word(0, 2, d=1, a=0, b=0, pm=1)),
        ("divmod_same_destination", word(5, 4, c=4)),
        ("divmod_mixed_destination", word(5, 4, c=12)),
        ("setvl_too_large", word(0, 0, d=0, a=19, b=0)),
    ):
        yield directed(name, cmd, error=1)


def pad_directed(entry, lanes):
    name, cmd, strict, error, sat, vl, predicate, a, b, c, d, second, mask, start_vl = entry
    if name == "invalid_permute_index_is_atomic":
        b = [3, lanes, 1, 0]
    if lanes > LANES:
        extra = lanes - LANES
        a = a + ([OLD] if (cmd >> 13) & 31 == 4 else [0]) * extra
        b = b + [0] * extra
        c = c + [0] * extra
        d = d + [OLD] * extra
        second = second + [OLD] * extra
    # Saturation counters grow with the physical lane count.
    sat = sum(((sat >> (3 * stage)) & 7) << (lanes.bit_length() * stage) for stage in range(4))
    return name, cmd, strict, error, sat, vl, predicate, a, b, c, d, second, mask, start_vl


def print_case(entry):
    name, cmd, strict, error, sat, vl, predicate, a, b, c, d, second, mask, start_vl = entry
    print(
        name,
        f"{cmd:08x}",
        strict,
        error,
        f"{sat:x}",
        vl,
        f"{predicate:x}",
        f"{mask:x}",
        start_vl,
        *(f"{value:016x}" for cells in (a, b, c, d, second) for value in cells),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lanes", choices=(4, 8), default=LANES, type=int)
    parser.add_argument("--seed", type=int)
    args = parser.parse_args()
    for entry in cases():
        print_case(pad_directed(entry, args.lanes))
    if args.seed is not None:
        for entry in numeric_cases(signatures(), word, OLD, args.lanes, args.seed, alu):
            print_case(entry)


if __name__ == "__main__":
    main()
