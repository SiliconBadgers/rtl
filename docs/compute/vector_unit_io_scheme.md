# Vector row and kernel interfaces

`vector_unit` accepts `VECTOR_RUN` records from the Vector queue and shares
banked SRAM through its four Vector request ports. For operations 1 and 2, a local RTL sequencer runs a single row operation
with the [32-bit SIMD unit](../simd-isa.md). When integrated with the SoC's local
Vector Ibex, firmware can also issue a sequence of memory and SIMD actions to
the same register file and SRAM ports. The SoC dispatch ROM defines the kernel
IDs and their arguments. The [command format](../command-format.md#vector-run-command)
defines how a Vector command enters the queue.

## Single-instruction row commands

The command uses the standard kind and Memory/Matrix dependency fields. For
`CounterWidth=32`, the operation fields are as follows. All higher bits are zero.
Addresses are unsigned logical SRAM byte addresses.

| Record bits | Field | Meaning |
|---|---|---|
| 73:66 | Operation ID | `1` adds two rows with `ADD.I32`. `2` applies the supplied SIMD instruction across the row. |
| 105:74 | Source A | Row address, or tile base plus panel offset when transpose is enabled |
| 137:106 | Source B | 512-byte-aligned row address |
| 169:138 | Destination | 512-byte-aligned row address |
| 170 | Transpose A | `1` reads a 32-bit transpose panel for source A |
| 202:171 | SIMD instruction | Operation `2` only. Use a 32-bit instruction that writes a vector destination and selects mask P0. |
| 234:203 | Source C | Operation `2` only. 512-byte-aligned row address when bit 235 is set. |
| 235 | Read source C | Operation `2` only. `1` loads C from SRAM. `0` initializes V2 to zero and requires the source C field to be zero. |

Set the instruction, source C and read source C fields to zero for operation `1`.
A transpose tile spans 32 rows (16 KiB). The tile base is 16-KiB-aligned. The
panel offset is 16 bytes times the panel number (0–31). Each of the four
32-bit columns in the panel becomes one Vector port's 128-byte slice. Without
transpose, source A is 512-byte-aligned and each Vector port reads its own
128-byte slice of the row.

The engine reads all source rows before issuing destination writes. Each SIMD
instruction sees four active lanes, with one little-endian 32-bit word per
128-byte slice in each input row. The sequencer loads source A into V0, B into
V1, and C into V2 for operation `2`. It zero-extends each word to register width
and writes the low 32 bits of the primary result to the matching destination
word. For example, a three-input `FMA_F32` can read V0, V1 and V2 and write V3.
Use V0–V2 or ISA constants as input operands. Additional results, such as
`DIVMOD`'s remainder, have no output row. Scalar and predicate results have no
output row. Use the block-level SIMD interface to exercise those results and
full-width 64-bit register operands.

The buffered result replaces the complete destination row, including when the
destination overlaps a source. An invalid command or SIMD fault latches the
engine fault until reset and publishes no write or progress for that command.
`ADD.I32` faults on signed overflow.

The engine increments Vector progress by one when SRAM accepts the last of the
four write requests. It increments by one again when the last tagged write
response reaches the engine. That second milestone makes the result available
for a dependent command. The engine accepts one command at a time.

## Firmware-issued kernel actions

Set `EnableKernel=1` to connect the firmware action interface. Dispatch selects
it with `kernel_active_i` for the duration of a kernel. Firmware transfers one
action on a valid/ready handshake and waits for `action_done_o` before issuing
the next. A fault latches `action_fault_o` until reset. The action engine and
row sequencer share one SIMD datapath. Firmware must initialize the registers,
predicates and VL its kernel reads.

| Action kind | Inputs | Effect |
| --- | --- | --- |
| 0, load | Row base, element index, cell width, V register | Read one cell from each of the four 128-byte lane slices into the selected register. A 32-bit load zero-extends each cell. |
| 1, store | Row base, element index, cell width, V register | Replace the selected cell in each slice, preserving neighboring cells. Completion waits for all four tagged write responses. |
| 2, execute | 32-bit SIMD instruction | Execute against the current register file. Vector, scalar, predicate and secondary results retain the ISA's normal destinations for subsequent instructions. |

A memory action requires a 512-byte-aligned SRAM row address. In lane `l`, it
accesses bytes starting at `row_base + 128*l + cell_bytes*element`.
For 32-bit cells the element index is 0–31. For 64-bit cells it is 0–15.
Stores read and merge whole lane slices. Schedule other writers to the same
slices through queue dependencies to preserve their updates. A later fault
leaves earlier completed stores visible.

Between actions, `action_reg_i` also selects S0–S7 on the 64-bit
`scalar_rdata_o` port. This lets firmware use a reduction result in a branch or
address calculation. The dispatcher publishes the queue milestones for the
whole kernel after firmware finishes its actions.
