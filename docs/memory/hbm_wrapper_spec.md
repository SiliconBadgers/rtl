# HBM wrapper specification

`platform_hbm_wrapper` is the F2 HBM subsystem boundary. It accepts
MU and TLC word requests and returns their responses. It contains the
[HBM controller](hbm_controller_spec.md), AWS-configured `cl_hbm`, clock and reset
logic, and shell monitor wiring. The implementation is
[`platform_hbm_wrapper.sv`](../../rtl/memory/platform_hbm_wrapper.sv).

## Boundary and wiring

```mermaid
flowchart TB
    clients[MU and TLC]

    subgraph subsystem[platform_hbm_wrapper]
        direction TB
        controller[HBM controller]
        ip[cl_hbm]
        controller <-->|AXI3| ip
    end

    clients <-->|Word requests / responses| controller
    platform[Platform] -.->|Clocks, reset, configuration| subsystem
    shell[AWS shell] <-->|Reference clock / monitoring| ip
```

The controller's AXI ports and the HBM initialization signals stay inside the
wrapper. The external ports are the two client interfaces, source clocks and
reset, client-interface clock and reset outputs, configuration, and shell
monitor connections. The wrapper adds no client queues or response reordering;
the controller owns those behaviors.

This specification defines the F2 platform contract. SoC composition owns the
platform address decoder and connections to MU, TLC, and the AWS shell.

### Parameters

The wrapper exposes and passes through the controller's `NumHbmPorts`,
`WidthInterface`, and `MaxReadsInFlight` parameters, with the defaults,
constraints, and derived widths in the
[controller parameter table](hbm_controller_spec.md#parameters).

`ResetHoldCycles` controls the minimum reset stretch in 250 MHz cycles and
must be at least 32; the default is 32 (128 ns). This exceeds the one-APB-cycle
minimum for `APB_y_PRESET_N` in the
[AMD port specification](https://docs.amd.com/r/en-US/pg276-axi-hbm/Port-Descriptions).
Reset release then passes
through two stages in each destination domain. Each stack's initialization
status must be observed low through a separate two-stage synchronizer at the
end of the stretch before its next high status can authorize startup. A status
that remains high through reset blocks startup instead of reusing a stale epoch.

The wrapper connects controller port `n` to native `cl_hbm` port `AXI_nn`, for
zero through `NumHbmPorts - 1`. The remaining native ports have request-valid,
`RREADY`, and `BREADY` tied low, with unused request payloads tied to zero.
Reducing the port count changes available ingress bandwidth; it does not reduce
the configured HBM capacity. The controller uses the
[ingress-selection policy](hbm_controller_spec.md#queue-and-ingress-implementation)
defined in its specification.

The IP uses the configuration pinned in
[dependencies.json](../../tb/memory/f2_hbm/dependencies.json): two stacks, 16 GiB,
32 native 256-bit AXI3 ports, 34-bit byte addresses, six-bit IDs, and global
addressing. The wrapper uses AXI3 directly, without a protocol converter.
User parity is disabled; write parity is tied to zero and read parity is unused.
`USER_MON_APB_EN` is enabled for both stacks.

Use AWS's
[`cl_mem_hbm_wrapper`](https://github.com/aws/aws-fpga/blob/c34f88e97eaf8a9b6ea7a3516ab65ee64690ab82/hdk/cl/examples/cl_mem_perf/design/cl_mem_hbm_wrapper.sv)
as the reference for native IP and monitor connections.

### MU and TLC

The wrapper exposes the `mu_*` and `tlc_*` ports listed in the
[client port table](hbm_controller_spec.md#client-ports), with the
same names, widths, directions, and reset values. It connects each port to the
corresponding controller port. The
[controller specification](hbm_controller_spec.md) defines the client protocol,
request handling, ordering, errors, and backpressure.

Both clients use `o_clk_450m` and `o_rst_450m_n` for these interfaces. If the rest
of a client uses another clock, its integration supplies a clock-domain bridge.
The wrapper contains no asynchronous MU/TLC bridge. Clients reset their interface
tracking with the controller, following its
[reset contract](hbm_controller_spec.md#errors-and-reset).

### Platform clocks, reset, and configuration

Directions are relative to `platform_hbm_wrapper`.

| Port | Direction | Width | Behavior |
| --- | --- | --- | --- |
| `i_clk_250m` | Input | 1 | Source for AXI clock generation and configuration logic. |
| `i_rst_250m_n` | Input | 1 | Platform active-low reset, synchronized to `i_clk_250m`. |
| `i_clk_hbm_ref` | Input | 1 | Shell 100 MHz reference; drives both HBM reference inputs and APB clocks. |
| `o_clk_450m` | Output | 1 | Generated AXI clock for native HBM ports, controller, and client interfaces. |
| `o_rst_450m_n` | Output | 1 | Active-low run reset for the controller and client interfaces; held low throughout initialization. |
| `hbm_stat_bus` | Slave interface | `cfg_bus_t` | Local reset/status access in the 250 MHz domain. |
| `o_cl_sh_hbm_stat_int` | Output | 8 | Shell status-interrupt path; tied to zero. Controller fatal status is read through configuration. |

The 100 MHz clock and its functional reset remain internal. Readiness is
available through configuration status; it is not a separate external port.

The configuration interface uses the default widths of AWS
[`cfg_bus_t`](https://github.com/aws/aws-fpga/blob/c34f88e97eaf8a9b6ea7a3516ab65ee64690ab82/hdk/common/lib/interfaces.sv).

| Member | Direction | Width | Behavior |
| --- | --- | --- | --- |
| `addr` | Input | 32 | Local byte address from the platform decoder. |
| `wdata` | Input | 32 | Register write data. |
| `wr` | Input | 1 | Write request; mutually exclusive with `rd`. |
| `rd` | Input | 1 | Read request; mutually exclusive with `wr`. |
| `user` | Input | 3 | Tie to zero. |
| `ack` | Output | 1 | One-cycle acknowledgment for each request. |
| `rdata` | Output | 32 | Read result, valid with acknowledgment. |

The master holds its request, address, and write data until `ack`, then drives
`wr` and `rd` low for at least one cycle before another request. The wrapper
acknowledges a held request once and waits for both request signals to go low
before accepting another. Configuration remains operational during software
HBM reset; platform reset clears its request state and drives `ack` low.

### Shell HBM monitor ports

Both configured stacks require monitor connections to the shell. In the table,
`s` is replaced by `0` or `1` in each wrapper, shell, and IP port name.
Directions are relative to `platform_hbm_wrapper`.

| Wrapper port | Direction | Width | Connection and behavior |
| --- | --- | --- | --- |
| `i_hbm_apb_preset_n_s` | Input | 1 | Shell `hbm_apb_preset_n_s`, connected directly to `cl_hbm.MON_APB_s_PRESET_N`. |
| `o_hbm_apb_paddr_s` | Output | 22 | `cl_hbm.APB_s_PADDR_MON` to shell `hbm_apb_paddr_s`. |
| `o_hbm_apb_pprot_s` | Output | 3 | Tie to zero for shell `hbm_apb_pprot_s`. |
| `o_hbm_apb_psel_s` | Output | 1 | `cl_hbm.APB_s_PSEL_MON` to shell `hbm_apb_psel_s`. |
| `o_hbm_apb_penable_s` | Output | 1 | `cl_hbm.APB_s_PENABLE_MON` to shell `hbm_apb_penable_s`. |
| `o_hbm_apb_pwrite_s` | Output | 1 | `cl_hbm.APB_s_PWRITE_MON` to shell `hbm_apb_pwrite_s`. |
| `o_hbm_apb_pwdata_s` | Output | 32 | `cl_hbm.APB_s_PWDATA_MON` to shell `hbm_apb_pwdata_s`. |
| `o_hbm_apb_pstrb_s` | Output | 4 | Tie high for shell `hbm_apb_pstrb_s`; monitor writes use full words. |
| `o_hbm_apb_pready_s` | Output | 1 | `cl_hbm.APB_s_PREADY_MON` to shell `hbm_apb_pready_s`. |
| `o_hbm_apb_prdata_s` | Output | 32 | `cl_hbm.APB_s_PRDATA_MON` to shell `hbm_apb_prdata_s`. |
| `o_hbm_apb_pslverr_s` | Output | 1 | `cl_hbm.APB_s_PSLVERR_MON` to shell `hbm_apb_pslverr_s`. |

Monitor signals use the shell's 100 MHz reference domain. The monitor reset inputs
must reach the IP directly, without synchronization or register slices. Other
monitor signals can use APB register slices for timing closure as permitted by the
[AWS shell interface specification](https://github.com/aws/aws-fpga/blob/c34f88e97eaf8a9b6ea7a3516ab65ee64690ab82/hdk/docs/AWS_Shell_Interface_Specification.md#hbm-monitor-interface).
A shell monitor violation blocks the affected stack until the AFI is reloaded;
the software HBM reset does not recover that condition.

The functional APB configuration inputs on `cl_hbm` are held inactive, as in the
AWS reference. `hbm_stat_bus` accesses the wrapper's local reset/status register;
it does not provide direct access to HBM APB registers. The status-interrupt
output does not replace either stack's monitor connections.

## Clocks, startup, and reset

### Clock and reset ownership

The wrapper generates 450 MHz from `i_clk_250m` and distributes it to every
native AXI port and the controller.
[`platform_hbm_clock.sv`](../../rtl/memory/platform_hbm_clock.sv) instantiates
UltraScale+ `MMCME4_ADV` with a 4.5 feedback multiplier and 2.5 output divider,
a 1125 MHz VCO, and `BUFG` feedback/output buffers. Compile this helper with
the target device's primitive library. The pinned AWS `cl_hbm_mmcm` instead
expects a 100 MHz input and is not used for this 250 MHz source contract.
The platform implementation must constrain both source clocks, review the
generated 450 MHz clock, and check the synchronizer and asynchronous-reset paths;
the RTL attributes do not establish CDC correctness or timing closure.
`i_clk_hbm_ref` supplies both stacks' 100 MHz reference and APB clocks. These
source clocks must remain available throughout initialization and normal
operation.

The wrapper generates native AXI reset at 450 MHz, the `cl_hbm` functional
APB reset input at 100 MHz, and controller/client run reset at 450 MHz. Each
asserts without its destination clock and releases through two destination-clock
stages. Run reset remains asserted until initialization completes.

The pinned monitor-enabled IP connects its internal APB reset to
`MON_APB_0_PRESET_N` and `MON_APB_1_PRESET_N`, not its functional
`APB_*_PRESET_N` inputs. See the two-stack wiring in
[`hbm_v1_0_16.sv`](https://github.com/aws/aws-fpga-resources/blob/ce27e8888f7a07c34316ebcbc786505d7e5440a7/cl_ip/cl_ip.gen/sources_1/ip/cl_hbm/hdl/rtl/hbm_v1_0_16.sv).
Consequently, a local software reset cannot establish a fresh HBM epoch.
The wrapper preserves the direct shell monitor-reset connections and blocks
resumption after local cancellation; it does not modify the vendor core or
accept initialization status left high from the previous epoch.

AFI initialization must coordinate platform reset with the shell's native HBM
reset. The local `i_rst_250m_n` signal alone is not a replacement for reloading
the AFI. The configuration clock must run during platform reset so its edge can
clear the monitor interlock. Configuration remains accessible while software
reset or the reload-required interlock holds the clients in reset.

### Startup sequence

1. During AFI initialization, hold platform and shell monitor resets asserted.
   Release the shell monitor resets before platform reset, with both source
   clocks running. The wrapper holds its native and run resets asserted and keeps
   controller request-valid, response-ready, and client request-ready outputs low.
2. After reset release and clock validity, release native APB and AXI resets
   synchronously in their respective domains. AXI reset release requires the
   AXI clock generator to be locked. Keep run reset asserted.
3. Synchronize each stack's `apb_complete` into the 250 MHz control domain.
   Accept only initialization status from the current reset epoch. Do not
   condition native reset release on `apb_complete`.
4. When both stacks have initialized and clocks remain valid, transfer the run
   permission safely into 450 MHz and release `o_rst_450m_n` synchronously.
   The controller then accepts client requests as its resources permit.

The wrapper passes AXI ready signals directly between HBM and the controller.
Run reset blocks startup traffic; masking ready alone would let the two ends
disagree about accepted transfers.

Once the native-reset release sequence begins, software reset or clock-lock
loss latches `reload_required`. Loss of initialization after startup and either
shell monitor reset also latch this status. Run reset asserts immediately on
health loss, including when the AXI clock has stopped. Asynchronous-clear
synchronizers retain brief loss pulses for the configuration domain. The wrapper
then holds reset until AFI initialization clears the interlock; it cannot
restart the pinned HBM core locally. Software reset before the first native
release sequence can still restart the local reset stretch.

### Software reset and fatal faults

Software can write one to `0x00[0]` to cancel client work and hold local reset.
After native release has begun, this also sets `0x04[2]`, and writing zero does
not resume traffic. Software must reload the AFI, reestablish memory contents
needed by canceled writes, and wait for the startup status before resubmitting
work. This applies even if clients were quiescent when software reset began.

A controller protocol fault asserts its internal sticky `fatal_error_o`.
The wrapper synchronizes it into configuration status without automatically
resetting the controller. Ordinary HBM transaction errors return through the
client response channels. A software reset after a fatal fault clears local
fatal status but leaves `reload_required` asserted until AFI initialization.

## Control and status

The platform decoder supplies the register base address. The wrapper decodes
local address bits `[7:0]`; higher bits alias the same local registers.

| Offset | Bits | Access | Meaning |
| --- | --- | --- | --- |
| `0x00` | `0` | R/W | Local reset request; reset value zero. One holds reset. After native release, it also requires AFI reload. |
| `0x00` | `1` | R/O | Stack 0 initialized, synchronized to 250 MHz and cleared during functional reset. |
| `0x00` | `2` | R/O | Stack 1 initialized, synchronized to 250 MHz and cleared during functional reset. |
| `0x00` | `3` | R/O | AXI clock generator locked, synchronized to 250 MHz. |
| `0x00` | `31:4` | R/O | Zero. |
| `0x04` | `0` | R/O | Controller fatal fault, synchronized to 250 MHz; cleared by functional reset. |
| `0x04` | `1` | R/O | Run reset released, synchronized to 250 MHz. This does not guarantee queue capacity or absence of a fatal fault. |
| `0x04` | `2` | R/O | AFI reload required; sticky until platform/AFI initialization. |
| `0x04` | `31:3` | R/O | Zero. |

Writes affect only bit zero at offset `0x00`. Writes to other addresses are
acknowledged without effect. Unmapped reads return `32'hdead_dead`.
The reset/status layout at `0x00` follows AWS's
[common HBM wrapper](https://github.com/aws/aws-fpga/blob/c34f88e97eaf8a9b6ea7a3516ab65ee64690ab82/hdk/common/lib/hbm_wrapper.sv);
`0x04` is the project wrapper's controller-status extension.

Software polls `0x00[3:1]` for `3'b111`, then `0x04[1]` for one before submitting
work. During operation it polls `0x04[0]` for controller faults and `0x04[2]`
for required AFI reload. The status-interrupt output carries neither notification.

## Verification requirements

Wrapper verification must instantiate the wrapper and exercise its boundaries:

- Delay each stack's initialization independently, including a stack that never
  completes. Check that native resets release while run reset stays asserted,
  and that no client or AXI request is accepted before both stacks initialize.
- Exercise platform reset, short software-reset requests, reset with outstanding
  work, and stale initialization samples. Check reload-required interlocking,
  cancellation, synchronized run-reset release, and absence of responses from prior epochs.
  Include stalled address/data channels, partial writes, buffered responses,
  and independently phased 100, 250, and 450 MHz clocks.
- Check lock loss with a stopped 450 MHz clock, initialization loss, and
  controller fatal status. Confirm that run reset asserts without an AXI clock
  edge, fatal status is readable while traffic is halted, and health loss or
  software reset requires AFI reload once native release has begun.
- Check configuration acknowledgment, held requests, reset/status values,
  unmapped reads, and access during software reset.
- Check native port mapping and unused-port tie-offs for one, a partial set,
  and all 32 ingress ports. Exercise client read/write traffic and backpressure
  through the wrapper at each supported client data width.
- Check both monitor paths and direct monitor-reset wiring against the pinned
  IP and shell ports. Confirm that a monitor reset cannot cause automatic
  resumption of traffic without AFI reload.

The [HBM subsystem regression](../../tb/memory/hbm_path/README.md) exercises the
wrapper lifecycle and drives transfers through the vendor model. The [standalone
F2 HBM test](../../tb/memory/f2_hbm/README.md) drives `cl_hbm` directly. CDC/reset
analysis and an F2 implementation build are separate verification steps.
