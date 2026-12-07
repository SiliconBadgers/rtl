"""Generate seeded SIMD arithmetic cases with exact rational reference results."""

import math
import random
from decimal import Decimal, localcontext
from fractions import Fraction

FLOAT_FORMATS = {"F16": (5, 10), "F32": (8, 23)}
SAT_STAGES = {"ADD_SAT": 0, "SUB_SAT": 1, "MULSHIFT": 2, "CAST": 3}


def power_of_two(exponent):
    return Fraction(1 << exponent) if exponent >= 0 else Fraction(1, 1 << -exponent)


def decode(raw, kind):
    """Read the low bits of a register cell as the declared operand type."""
    if kind in FLOAT_FORMATS:
        exponent_bits, fraction_bits = FLOAT_FORMATS[kind]
        exponent_mask = (1 << exponent_bits) - 1
        fraction_mask = (1 << fraction_bits) - 1
        exponent = (raw >> fraction_bits) & exponent_mask
        bias = exponent_mask >> 1
        if exponent == exponent_mask:
            raise ArithmeticError("nonfinite floating operand")
        significand = raw & fraction_mask
        if exponent:
            significand |= 1 << fraction_bits
        sign = -1 if raw & (1 << (exponent_bits + fraction_bits)) else 1
        return sign * significand * power_of_two(max(exponent, 1) - bias - fraction_bits)
    width = int(kind[1:])
    modulus = 1 << width
    value = raw % modulus
    return value - modulus if kind.startswith("I") and value >= modulus // 2 else value


def encode_float(value, kind):
    """Round an exact rational directly to the destination IEEE representation."""
    exponent_bits, fraction_bits = FLOAT_FORMATS[kind]
    bias = (1 << (exponent_bits - 1)) - 1
    sign_field = int(value < 0) << (exponent_bits + fraction_bits)
    magnitude = abs(Fraction(value))
    if not magnitude:
        return 0
    exponent = magnitude.numerator.bit_length() - magnitude.denominator.bit_length()
    if magnitude < power_of_two(exponent):
        exponent -= 1
    exponent = max(exponent, 1 - bias)
    significand = round(magnitude / power_of_two(exponent - fraction_bits))
    if significand == 2 << fraction_bits:
        exponent += 1
        significand >>= 1
    if exponent > bias:
        raise ArithmeticError("nonfinite floating result")
    if significand < 1 << fraction_bits:
        return sign_field | significand
    return sign_field | ((exponent + bias) << fraction_bits) | (significand - (1 << fraction_bits))


def encode_integer(value, kind, saturating):
    width = int(kind[1:])
    modulus = 1 << width
    minimum = -(modulus // 2) if kind.startswith("I") else 0
    maximum = minimum + modulus - 1
    if minimum <= value <= maximum:
        return value % modulus, False
    if not saturating:
        raise ArithmeticError("integer result outside destination range")
    return min(maximum, max(minimum, value)) % modulus, True


def transcendental(value, kind, reciprocal_root):
    if reciprocal_root and value <= 0:
        raise ArithmeticError("nonpositive inverse square root")
    if not reciprocal_root and value < -1000:
        return 0
    if not reciprocal_root and value > 1000:
        raise ArithmeticError("nonfinite exponential result")
    encodings = []
    for precision in (120, 180):
        with localcontext() as context:
            context.prec = precision
            x = Decimal(value.numerator) / Decimal(value.denominator)
            result = 1 / x.sqrt() if reciprocal_root else x.exp()
        encodings.append(encode_float(Fraction(result), kind))
    if encodings[0] != encodings[1]:
        raise RuntimeError("transcendental oracle failed to converge")
    return encodings[0]


def numeric_result(family, signature, operation, types, raw, alu, choice):
    d_kind, *input_kinds = types
    a, b, c = [
        decode(value, kind) if kind.startswith(("F", "I", "U")) else 0
        for value, kind in zip(raw, input_kinds, strict=True)
    ]
    remainder = None
    if family == 1:
        width = int(input_kinds[0][1:])
        if operation == "SELECT":
            return raw[0 if choice else 1] % (1 << width), None, False
        if operation == "RSHIFT_RNE":
            value = round(a * power_of_two(-b)) if b < width else 0
        else:
            value = alu(operation, a, b, width)
        if operation in ("EQ", "LT"):
            return value, None, False
        if operation in ("AND", "XOR", "SHL", "SHR"):
            return value % (1 << width), None, False
    elif family == 2:
        if signature < 5:
            value = a * b + c
        elif signature < 7:
            if not 0 <= c <= 63:
                raise ArithmeticError("product shift outside domain")
            value = round(a * b * power_of_two(-c))
        else:
            value = a * b
    elif family == 4:
        if not -255 <= b <= 255 or (
            input_kinds[0] in FLOAT_FORMATS and d_kind in FLOAT_FORMATS and b
        ):
            raise ArithmeticError("conversion exponent outside domain")
        value = a * power_of_two(b)
        if d_kind not in FLOAT_FORMATS:
            value = round(value)
    elif signature < 2:
        value = a / b
    elif signature < 4:
        value = 1 / a
    elif signature < 8:
        value = math.trunc(Fraction(a, b))
        remainder = encode_integer(a - value * b, d_kind, False)[0]
    elif signature < 12:
        value = round(Fraction(a, b))
    elif signature < 14:
        value = math.isqrt(a)
    else:
        return transcendental(a, d_kind, signature >= 16), None, False

    if d_kind in FLOAT_FORMATS:
        return encode_float(value, d_kind), remainder, False
    result, saturated = encode_integer(value, d_kind, operation in SAT_STAGES)
    return result, remainder, saturated


def reduction_result(sig, types, pattern, active):
    d_kind, a_kind = types[:2]
    raw = [operands[0] for operands in pattern]
    values = [decode(cell, a_kind) if enabled else 0 for cell, enabled in zip(raw, active)]
    if sig >= 6:
        chosen = [lane for lane, enabled in enumerate(active) if enabled]
        if not chosen:
            return 0
        select = max if sig < 12 else min
        lane = select(chosen, key=values.__getitem__)
        return raw[lane] % (1 << int(a_kind[1:]))

    while len(values) > 1:
        pairs = zip(values[::2], values[1::2], strict=True)
        if d_kind in FLOAT_FORMATS:
            values = [decode(encode_float(x + y, d_kind), d_kind) for x, y in pairs]
        else:
            values = [decode(encode_integer(x + y, d_kind, False)[0], d_kind) for x, y in pairs]
    if d_kind in FLOAT_FORMATS:
        return encode_float(values[0], d_kind)
    return encode_integer(values[0], d_kind, False)[0]


def sample_cell(randomizer, kind, regime, override=None):
    """Mix small magnitudes with boundary patterns and full-width raw inputs."""
    if not kind.startswith(("F", "I", "U")):
        return 0
    width = int(kind[1:])
    if override is not None:
        raw = override
    elif kind in FLOAT_FORMATS:
        exponent_bits, fraction_bits = FLOAT_FORMATS[kind]
        max_exponent = (1 << exponent_bits) - 1
        exponent = (
            randomizer.randint(max_exponent // 2 - 8, max_exponent // 2 + 8)
            if regime == 0
            else randomizer.choice((0, 1, max_exponent - 1, max_exponent // 2))
            if regime == 1
            else randomizer.randint(0, max_exponent)
        )
        fraction = randomizer.getrandbits(fraction_bits) or 1
        raw = (randomizer.getrandbits(1) << (width - 1)) | (exponent << fraction_bits) | fraction
    elif regime == 0:
        raw = randomizer.randint(-255 if kind.startswith("I") else 0, 255)
    elif regime == 1:
        sign = 1 << (width - 1)
        raw = randomizer.choice((0, 1, 2, sign - 1, sign, sign + 1, 2 * sign - 1))
    else:
        raw = randomizer.getrandbits(width)
    return (raw % (1 << width)) | (randomizer.getrandbits(64 - width) << width)


def operands(randomizer, family, sig, operation, types, regime):
    a_kind, b_kind, c_kind = types[1:]
    shift = None
    exponent = None
    if operation in ("SHL", "SHR", "RSHIFT_RNE"):
        width = int(a_kind[1:])
        shift = randomizer.choice((0, 1, width - 1, width, width + 1, 2**32 - 1))
    if family == 4:
        if a_kind in FLOAT_FORMATS and types[0] in FLOAT_FORMATS:
            shift = 0 if regime != 2 else randomizer.choice((0, 0, 1, -1))
        else:
            shift = randomizer.randint(-8, 8) if regime == 0 else randomizer.randint(-257, 257)
    if operation == "MULSHIFT":
        exponent = (
            randomizer.randint(0, 63) if regime == 0 else randomizer.choice((0, 1, 31, 63, 64))
        )
    a = sample_cell(randomizer, a_kind, regime)
    b = sample_cell(randomizer, b_kind, regime, shift)
    c = sample_cell(randomizer, c_kind, regime, exponent)
    if family == 5 and sig < 12 and regime == 2 and randomizer.randrange(8) == 0:
        # Alternate between legal operands and explicit divide-by-zero tests.
        if sig in (2, 3):
            a = 0
        else:
            b = 0
    return a, b, c


def numeric_cases(signatures, word, sentinel, lanes, seed, alu):
    rng = random.Random(seed)
    for family, sig, name, roles in signatures:
        if family not in (1, 2, 3, 4, 5):
            continue
        operation = name.split(".")[1].split("_")[0] if family == 2 else name.split(".")[1]
        operation = "CAST" if family == 4 else operation
        types = [role.split()[0].strip("`") for role in roles]
        predicate_result = operation in ("EQ", "LT")
        c_ref = 5 if family == 5 and 4 <= sig < 8 else 3 if roles[3].endswith("(read)") else 0
        if operation == "SELECT":
            c_ref = 1
        for index in range(18):
            regime = index % 3
            pm = index % 2
            mask = rng.getrandbits(lanes) if pm or operation == "SELECT" else 0
            start_vl = rng.choice((2, 4, lanes)) if pm else lanes
            strict = int(index % 4 in (1, 2))
            pattern = [operands(rng, family, sig, operation, types, regime) for _ in range(lanes)]
            d = [sentinel] * lanes
            second = [sentinel] * lanes
            pred = mask
            fault = False
            sat_count = 0
            active = [lane < start_vl and (not pm or mask & (1 << lane)) for lane in range(lanes)]
            if family == 3:
                try:
                    d[0] = reduction_result(sig, types, pattern, active)
                except ArithmeticError:
                    fault = True
            else:
                for lane, enabled in enumerate(active):
                    if not enabled:
                        continue
                    try:
                        result, remainder, saturated = numeric_result(
                            family, sig, operation, types, pattern[lane], alu, mask & (1 << lane)
                        )
                    except ArithmeticError:
                        fault = True
                        continue
                    sat_count += int(saturated)
                    if predicate_result:
                        pred = (pred & ~(1 << lane)) | (result << lane)
                    else:
                        d[lane] = result
                    if remainder is not None:
                        second[lane] = remainder
            fault |= strict and sat_count != 0
            if fault:
                d = [sentinel] * lanes
                second = [sentinel] * lanes
                pred = mask
            encoded = word(
                family,
                sig,
                d=1 if predicate_result else 12 if family == 3 else 4,
                b=0 if types[2] == "0" else 2,
                c=c_ref,
                pm=pm,
            )
            a, b, c = (list(cells) for cells in zip(*pattern, strict=True))
            stage = SAT_STAGES.get(operation, 0)
            yield (
                f"seed{seed}_{name}_{index}",
                encoded,
                strict,
                int(fault),
                sat_count << (lanes.bit_length() * stage),
                start_vl,
                pred,
                a,
                b,
                c,
                d,
                second,
                mask,
                start_vl,
            )
