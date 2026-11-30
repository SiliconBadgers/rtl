// Lifecycle fault injection targets the real wrapper; the vendor data path is tested separately.
module hbm_wrapper_tb;
  timeunit 1ns; timeprecision 1ps;
  parameter int unsigned NumHbmPorts = 3;
  parameter int unsigned WidthInterface = 512;
  localparam int unsigned ADDRESS_WIDTH = 34 - $clog2(WidthInterface / 8);
  logic clk_250m = 1'b0;
  logic clk_ref = 1'b0;
  logic platform_rst_n = 1'b0;
  logic clk_axi;
  logic run_rst_n;
  logic [1:0] monitor_rst_n = 2'b11;
  logic [7:0] interrupt_status;
  logic mu_arvalid = 1'b0;
  logic mu_arready;
  logic mu_rvalid;
  logic mu_rready = 1'b0;
  logic [WidthInterface-1:0] mu_rdata;
  logic mu_rerror;
  logic mu_wready;
  logic mu_bvalid;
  logic mu_berror;
  logic tlc_wready;
  logic tlc_bvalid;
  logic tlc_berror;
  logic tlc_arready;
  logic tlc_rvalid;
  logic [WidthInterface-1:0] tlc_rdata;
  logic tlc_rerror;
  int unsigned checks = 0;
  int unsigned epochs = 0;
  int unsigned ack_count = 0;
  int unsigned active_resets = 0;
  int unsigned startup_blocks = 0;
  int unsigned lock_losses = 0;
  int unsigned preinit_lock_losses = 0;
  bit require_run_blocked = 1'b0;
  int unsigned monitor_blocks = 0;
  int unsigned init_losses = 0;
  int unsigned fatal_checks = 0;
  int unsigned stale_blocks = 0;
  int unsigned reload_blocks = 0;
  logic [31:0] csr_value;
  realtime last_axi_edge = 0.0;
  int unsigned synchronous_releases = 0;
  cfg_bus_t stat_bus ();
  logic [21:0] monitor_paddr_0;
  logic [ 2:0] monitor_pprot_0;
  logic [ 0:0] monitor_psel_0;
  logic [ 0:0] monitor_penable_0;
  logic [ 0:0] monitor_pwrite_0;
  logic [31:0] monitor_pwdata_0;
  logic [ 3:0] monitor_pstrb_0;
  logic [ 0:0] monitor_pready_0;
  logic [31:0] monitor_prdata_0;
  logic [ 0:0] monitor_pslverr_0;
  logic [21:0] monitor_paddr_1;
  logic [ 2:0] monitor_pprot_1;
  logic [ 0:0] monitor_psel_1;
  logic [ 0:0] monitor_penable_1;
  logic [ 0:0] monitor_pwrite_1;
  logic [31:0] monitor_pwdata_1;
  logic [ 3:0] monitor_pstrb_1;
  logic [ 0:0] monitor_pready_1;
  logic [31:0] monitor_prdata_1;
  logic [ 0:0] monitor_pslverr_1;

  always #2ns clk_250m = ~clk_250m;
  initial begin
    #1ns;
    forever #5ns clk_ref = ~clk_ref;
  end

  platform_hbm_wrapper #(
    .NumHbmPorts(NumHbmPorts),
    .WidthInterface(WidthInterface),
    .MaxReadsInFlight(4)
  ) u_dut (
    .i_clk_250m(clk_250m),
    .i_rst_250m_n(platform_rst_n),
    .i_clk_hbm_ref(clk_ref),
    .o_clk_450m(clk_axi),
    .o_rst_450m_n(run_rst_n),
    .hbm_stat_bus(stat_bus),
    .o_cl_sh_hbm_stat_int(interrupt_status),
    .mu_wvalid_i(1'b0),
    .mu_wready_o(mu_wready),
    .mu_waddr_i('0),
    .mu_wdata_i('0),
    .mu_bvalid_o(mu_bvalid),
    .mu_bready_i(1'b0),
    .mu_berror_o(mu_berror),
    .mu_arvalid_i(mu_arvalid),
    .mu_arready_o(mu_arready),
    .mu_araddr_i('0),
    .mu_rvalid_o(mu_rvalid),
    .mu_rready_i(mu_rready),
    .mu_rdata_o(mu_rdata),
    .mu_rerror_o(mu_rerror),
    .tlc_wvalid_i(1'b0),
    .tlc_wready_o(tlc_wready),
    .tlc_waddr_i('0),
    .tlc_wdata_i('0),
    .tlc_bvalid_o(tlc_bvalid),
    .tlc_bready_i(1'b0),
    .tlc_berror_o(tlc_berror),
    .tlc_arvalid_i(1'b0),
    .tlc_arready_o(tlc_arready),
    .tlc_araddr_i('0),
    .tlc_rvalid_o(tlc_rvalid),
    .tlc_rready_i(1'b0),
    .tlc_rdata_o(tlc_rdata),
    .tlc_rerror_o(tlc_rerror),
    .i_hbm_apb_preset_n_0(monitor_rst_n[0]),
    .o_hbm_apb_paddr_0(monitor_paddr_0),
    .o_hbm_apb_pprot_0(monitor_pprot_0),
    .o_hbm_apb_psel_0(monitor_psel_0),
    .o_hbm_apb_penable_0(monitor_penable_0),
    .o_hbm_apb_pwrite_0(monitor_pwrite_0),
    .o_hbm_apb_pwdata_0(monitor_pwdata_0),
    .o_hbm_apb_pstrb_0(monitor_pstrb_0),
    .o_hbm_apb_pready_0(monitor_pready_0),
    .o_hbm_apb_prdata_0(monitor_prdata_0),
    .o_hbm_apb_pslverr_0(monitor_pslverr_0),
    .i_hbm_apb_preset_n_1(monitor_rst_n[1]),
    .o_hbm_apb_paddr_1(monitor_paddr_1),
    .o_hbm_apb_pprot_1(monitor_pprot_1),
    .o_hbm_apb_psel_1(monitor_psel_1),
    .o_hbm_apb_penable_1(monitor_penable_1),
    .o_hbm_apb_pwrite_1(monitor_pwrite_1),
    .o_hbm_apb_pwdata_1(monitor_pwdata_1),
    .o_hbm_apb_pstrb_1(monitor_pstrb_1),
    .o_hbm_apb_pready_1(monitor_pready_1),
    .o_hbm_apb_prdata_1(monitor_prdata_1),
    .o_hbm_apb_pslverr_1(monitor_pslverr_1)
  );

  always @(posedge clk_axi) last_axi_edge = $realtime;

  always @(posedge run_rst_n) begin
    check(!require_run_blocked, "transient run release during fault restart");
    #1ps;
    check(($realtime - last_axi_edge) < 0.002ns, "run reset release outside AXI edge");
    synchronous_releases++;
  end

  task automatic check(input bit condition, input string reason);
    if (!condition) begin
      $fatal(1, "HBM_WRAPPER_CHECK %s", reason);
    end
    checks++;
  endtask

  task automatic cfg_access(input bit write_access, input logic [31:0] address,
                            input logic [31:0] value, output logic [31:0] result);
    @(negedge clk_250m);
    stat_bus.addr = address;
    stat_bus.wdata = value;
    stat_bus.wr = write_access;
    stat_bus.rd = !write_access;
    for (int cycle = 0; cycle < 20; cycle++) begin
      @(negedge clk_250m);
      if (stat_bus.ack) begin
        result = stat_bus.rdata;
        ack_count++;
        repeat (4) begin
          @(negedge clk_250m);
          check(!stat_bus.ack, "held configuration request acknowledged twice");
        end
        stat_bus.wr = 1'b0;
        stat_bus.rd = 1'b0;
        repeat (2) @(negedge clk_250m);
        return;
      end
    end
    $fatal(1, "HBM_WRAPPER_CONFIG_TIMEOUT");
  endtask

  task automatic wait_native_release;
    for (int cycle = 0; cycle < 100000; cycle++) begin
      @(negedge clk_250m);
      if (u_dut.native_axi_rst_n && u_dut.native_apb_rst_n) begin
        return;
      end
    end
    $fatal(1, "HBM_WRAPPER_NATIVE_RESET_TIMEOUT");
  endtask

  task automatic wait_run;
    for (int cycle = 0; cycle < 100000; cycle++) begin
      @(negedge clk_250m);
      if (run_rst_n) begin
        epochs++;
        return;
      end
    end
    $fatal(1, "HBM_WRAPPER_RUN_TIMEOUT");
  endtask

  task automatic check_blocked(input int unsigned cycles);
    repeat (cycles) begin
      @(negedge clk_250m);
      check(!run_rst_n, "run reset released before initialization");
      check(!(mu_arready || mu_wready || tlc_arready || tlc_wready),
            "client accepted during run reset");
      check(
        !( |u_dut.hbm_arvalid || |u_dut.hbm_awvalid || |u_dut.hbm_wvalid ||
               |u_dut.hbm_rready || |u_dut.hbm_bready),
        "native traffic during reset");
      check(!(mu_rvalid || mu_bvalid || tlc_rvalid || tlc_bvalid), "completion escaped run reset");
    end
  endtask

  // Status forcing isolates wrapper sequencing; actual vendor reload is checked in hbm_path_tb.
  task automatic reset_boot;
    require_run_blocked = 1'b1;
    @(negedge clk_250m);
    platform_rst_n = 1'b0;
    monitor_rst_n  = '0;
    force u_dut.apb_complete = 2'b00;
    repeat (100) @(negedge clk_250m);
    monitor_rst_n = '1;
    repeat (4) @(negedge clk_250m);
    platform_rst_n = 1'b1;
    wait_native_release();
    repeat (32) @(negedge clk_250m);
    require_run_blocked = 1'b0;
    force u_dut.apb_complete = 2'b11;
    wait_run();
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value == 32'h2, "AFI reload did not clear status");
  endtask

  task automatic check_reload_blocked;
    repeat (8) @(negedge clk_250m);
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value[2] && !csr_value[1], "reload-required status missing");
    cfg_access(1'b1, 32'h00, '0, csr_value);
    check_blocked(128);
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value[2] && !csr_value[1], "software reset cleared reload interlock");
    reload_blocks++;
  endtask

  initial begin : lifecycle
    stat_bus.addr = '0;
    stat_bus.wdata = '0;
    stat_bus.wr = 1'b0;
    stat_bus.rd = 1'b0;
    stat_bus.user = '0;
    force u_dut.apb_complete = 2'b00;
    repeat (10) @(negedge clk_250m);
    check(!stat_bus.ack, "configuration ack during platform reset");
    platform_rst_n = 1'b1;
    // This loss precedes native reset release, so no vendor transaction epoch exists yet.
    wait (u_dut.mmcm_locked === 1'b1);
    repeat (4) @(negedge clk_250m);
    check(!u_dut.native_axi_rst_n && !u_dut.native_apb_rst_n,
          "pre-native lock-loss prerequisite absent");
    require_run_blocked = 1'b1;
    force u_dut.mmcm_locked = 1'b0;
    #1ps;
    check(!u_dut.native_axi_rst_n && !u_dut.native_apb_rst_n && !run_rst_n,
          "pre-native lock loss did not assert resets");
    #1ns;
    release u_dut.mmcm_locked;
    repeat (32) begin
      @(negedge clk_250m);
      check(!u_dut.native_axi_rst_n && !u_dut.native_apb_rst_n && !run_rst_n,
            "pre-native lock loss did not stretch reset");
    end
    wait_native_release();
    check_blocked(32);
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(!csr_value[2], "pre-native lock loss incorrectly requires reload");
    preinit_lock_losses++;
    startup_blocks++;
    require_run_blocked = 1'b0;
    force u_dut.apb_complete = 2'b01;
    check_blocked(64);
    startup_blocks++;
    force u_dut.apb_complete = 2'b00;
    repeat (16) @(negedge clk_250m);
    force u_dut.apb_complete = 2'b10;
    check_blocked(64);
    startup_blocks++;
    force u_dut.apb_complete = 2'b11;
    wait_run();
    cfg_access(1'b0, 32'h100, '0, csr_value);
    check(csr_value == 32'he, "initialized status or address alias");
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value == 32'h2, "run status");
    cfg_access(1'b0, 32'h08, '0, csr_value);
    check(csr_value == 32'hdead_dead, "unmapped read");
    cfg_access(1'b1, 32'h04, '1, csr_value);
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value == 32'h2, "read-only status changed by write");
    for (int port_index = NumHbmPorts; port_index < 32; port_index++) begin
      check(
        {u_dut.hbm_awvalid[port_index], u_dut.hbm_wvalid[port_index],
             u_dut.hbm_arvalid[port_index], u_dut.hbm_rready[port_index],
             u_dut.hbm_bready[port_index]} == '0,
        "unused ingress control tie-offs");
      check(
        {u_dut.hbm_awaddr[port_index], u_dut.hbm_wdata[port_index],
             u_dut.hbm_araddr[port_index], u_dut.hbm_wstrb[port_index],
             u_dut.hbm_awid[port_index], u_dut.hbm_arid[port_index]} == '0,
        "unused ingress payload tie-offs");
    end
    check(interrupt_status == '0, "interrupt tie-off");
    check(monitor_pprot_0 == '0 && monitor_pprot_1 == '0, "monitor protection tie-offs");
    check(monitor_pstrb_0 == '1 && monitor_pstrb_1 == '1, "monitor strobe tie-offs");

    // Software reset must block stale initialization until an AFI reload.
    cfg_access(1'b1, 32'h00, 32'h1, csr_value);
    check_blocked(4);
    cfg_access(1'b0, 32'h00, '0, csr_value);
    check(csr_value[0] && csr_value[2:1] == '0, "configuration during software reset");
    cfg_access(1'b1, 32'h00, '0, csr_value);
    check_reload_blocked();
    stale_blocks++;
    reset_boot();

    // A controller fault is software-visible and must not restart the HBM subsystem.
    force u_dut.fatal_error = 1'b1;
    repeat (16) @(negedge clk_250m);
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value[1:0] == 2'b11 && run_rst_n, "fatal status or automatic restart");
    fatal_checks++;
    cfg_access(1'b1, 32'h00, 32'h1, csr_value);
    release u_dut.fatal_error;
    cfg_access(1'b1, 32'h00, '0, csr_value);
    check_reload_blocked();
    reset_boot();
    cfg_access(1'b0, 32'h04, '0, csr_value);
    check(csr_value == 32'h2, "fatal status did not clear on reset");

    // Keep AXI from advancing and check that lock loss still asserts run reset.
    @(negedge clk_axi);
    force u_dut.o_clk_450m = 1'b0;
    force u_dut.mmcm_locked = 1'b0;
    #1ns;
    check(!run_rst_n, "lock loss needs an AXI clock edge to assert reset");
    lock_losses++;
    check_blocked(32);
    release u_dut.mmcm_locked;
    release u_dut.o_clk_450m;
    check_reload_blocked();
    reset_boot();

    force u_dut.apb_complete = 2'b01;
    #1ns;
    repeat (16) @(negedge clk_250m);
    check(!run_rst_n, "initialized-status loss did not restart");
    init_losses++;
    check_reload_blocked();
    reset_boot();

    @(negedge clk_250m);
    require_run_blocked = 1'b1;
    force u_dut.apb_complete = 2'b10;
    #1ps;
    check(!run_rst_n, "short initialization loss did not assert run reset");
    #1ns;
    force u_dut.apb_complete = 2'b11;
    repeat (4) @(negedge clk_250m);
    check(!u_dut.native_axi_rst_n && !run_rst_n,
          "short initialization loss escaped functional restart");
    init_losses++;
    check_reload_blocked();
    reset_boot();

    // The client request is accepted while the native address channel is stalled.
    force u_dut.hbm_arready = '0;
    @(negedge clk_axi);
    mu_arvalid = 1'b1;
    for (int cycle = 0; cycle < 100; cycle++) begin
      @(posedge clk_axi);
      if (mu_arready) begin
        @(negedge clk_axi);
        mu_arvalid = 1'b0;
        break;
      end
    end
    check(!mu_arvalid, "active-reset request was never accepted");
    repeat (8) @(negedge clk_axi);
    check(|u_dut.hbm_arvalid, "active reset prerequisite: stalled AXI address absent");
    active_resets++;
    cfg_access(1'b1, 32'h00, 32'h1, csr_value);
    check_blocked(8);
    release u_dut.hbm_arready;
    cfg_access(1'b1, 32'h00, '0, csr_value);
    check_reload_blocked();
    reset_boot();
    repeat (16) @(negedge clk_axi);
    check(!mu_rvalid, "canceled request returned after reset");

    // A shell monitor reset is an AFI-lifetime block, including after software reset.
    @(negedge clk_250m);
    monitor_rst_n[0] = 1'b0;
    #1ns;
    check(!run_rst_n, "monitor reset did not assert run reset asynchronously");
    check(u_dut.u_hbm.MON_APB_0_PRESET_N === 1'b0, "stack zero monitor reset wiring");
    monitor_rst_n[1] = 1'b0;
    #1ns;
    check(u_dut.u_hbm.MON_APB_1_PRESET_N === 1'b0, "stack one monitor reset wiring");
    repeat (4) @(negedge clk_250m);
    monitor_rst_n = 2'b11;
    cfg_access(1'b1, 32'h00, 32'h1, csr_value);
    cfg_access(1'b1, 32'h00, '0, csr_value);
    check_reload_blocked();
    monitor_blocks++;
    check(
      checks > 100 && epochs >= 5 && synchronous_releases >= 5 && active_resets == 1 &&
          startup_blocks == 3 &&
          stale_blocks == 1 && fatal_checks == 1 && lock_losses == 1 && init_losses == 2 &&
          monitor_blocks == 1 && preinit_lock_losses == 1 && reload_blocks == 7,
      "required lifecycle scenario missing");
    $display({"HBM_WRAPPER_PASS checks=%0d epochs=%0d csr_acks=%0d active_resets=%0d ",
              "startup_blocks=%0d stale_blocks=%0d fatal_checks=%0d lock_losses=%0d ",
              "init_losses=%0d monitor_blocks=%0d preinit_lock_losses=%0d reload_blocks=%0d"},
               checks, epochs, ack_count, active_resets, startup_blocks, stale_blocks, fatal_checks,
               lock_losses, init_losses, monitor_blocks, preinit_lock_losses, reload_blocks);
    $finish;
  end

  initial begin : watchdog
    #2ms;
    $fatal(1, "HBM_WRAPPER_WATCHDOG");
  end
endmodule
