module hbm_path_tb #(
  parameter int unsigned WidthInterface = 512,
  parameter int unsigned NumHbmPorts = 4
);
  timeunit 1ns; timeprecision 1ps;
  import sram_arbiter_pkg::*;
  localparam int unsigned MODEL_BYTES = 4096;
  localparam int unsigned WORD_BYTES = WidthInterface / 8;
  localparam int unsigned ADDR_WIDTH_HBM = 34 - $clog2(WORD_BYTES);
  wire clk_i;
  wire rst_ni;
  logic cmd_valid_i = 1'b0;
  logic cmd_ready_o;
  logic [127:0] cmd_i = '0;
  logic [1:0] scoreboard_increment_o;
  logic busy_o;
  logic mu_fault;
  logic mu_wvalid_o;
  logic [ADDR_WIDTH_HBM-1:0] mu_waddr_o;
  logic [WidthInterface-1:0] mu_wdata_o;
  logic mu_wready_i;
  logic mu_bvalid_i;
  logic mu_bready_o;
  logic mu_arvalid_o;
  logic [ADDR_WIDTH_HBM-1:0] mu_araddr_o;
  logic mu_arready_i;
  logic mu_rvalid_i;
  logic [WidthInterface-1:0] mu_rdata_i;
  logic mu_rready_o;
  logic mm_req_valid;
  logic mm_req_ready;
  logic mm_req_is_write;
  logic [ADDR_WIDTH-1:0] mm_req_addr;
  logic [DATA_WIDTH-1:0] mm_req_wdata;
  logic mm_rsp_valid;
  logic [DATA_WIDTH-1:0] mm_rsp_rdata;
  logic sram_rd_req;
  logic sram_wr_req;
  logic sram_req_ready;
  logic endpoint_ready;
  logic endpoint_fault;
  logic sram_permit = 1'b1;
  bit fixture_mode = 1;
  logic fixture_valid = 1'b0;
  logic fixture_write = 1'b0;
  logic [ADDR_WIDTH-1:0] fixture_address = '0;
  logic [DATA_WIDTH-1:0] fixture_data = '0;
  logic arb_mm_valid;
  logic arb_mm_ready;
  logic arb_mm_write;
  logic [ADDR_WIDTH-1:0] arb_mm_address;
  logic [DATA_WIDTH-1:0] arb_mm_data;
  logic [ADDR_WIDTH-1:0] sram_addr;
  logic [DATA_WIDTH-1:0] sram_wdata;
  logic [WR_BE_WIDTH-1:0] sram_wr_be;
  req_tag_e sram_tag;
  logic sram_transpose;
  logic [1:0] sram_element_width;
  logic sram_rsp_valid;
  req_tag_e sram_rsp_tag;
  logic sram_rsp_is_write;
  logic [DATA_WIDTH-1:0] sram_rdata;


  logic i_clk_250m = 1'b0;
  logic i_clk_hbm_ref = 1'b0;
  logic i_rst_250m_n = 1'b0;
  logic monitor_reset_n = 1'b0;
  logic mu_berror, mu_rerror;
  logic tlc_wvalid = 1'b0, tlc_wready, tlc_bvalid, tlc_berror;
  logic tlc_bready = 1'b0;
  logic [ADDR_WIDTH_HBM-1:0] tlc_waddr = '0, tlc_araddr = '0;
  logic [WidthInterface-1:0] tlc_wdata = '0, tlc_rdata;
  logic tlc_arvalid = 1'b0, tlc_arready, tlc_rvalid, tlc_rerror;
  logic tlc_rready = 1'b0;
  cfg_bus_t hbm_stat_bus ();
  byte unsigned expected_hbm[MODEL_BYTES];
  byte unsigned low_hbm_expected[MODEL_BYTES];
  bit checking_low_region = 0;
  byte unsigned expected_sram[MODEL_BYTES];
  int unsigned transfers = 0, milestones = 0, byte_checks = 0;
  int unsigned tlc_reads = 0, tlc_writes = 0, response_stalls = 0;
  int unsigned mu_sram_reads = 0, mu_sram_writes = 0, sram_stalls = 0;
  int unsigned mu_hbm_reads = 0, mu_hbm_writes = 0;
  int unsigned reset_pending = 0, csr_checks = 0, sram_rows = 0;
  int unsigned afi_reloads = 0, reload_block_cycles = 0, regions = 0;
  logic [33:0] hbm_base = '0;
  int unsigned seed = 1;
  bit observe_read_stall = 0;
  bit corrupt_expected = 0, skip_reset = 0, skip_backpressure = 0;
  logic [31:0] status;

  memory_unit #(
    .CounterWidth(8),
    .CommandWidth(128),
    .HbmDataWidth(WidthInterface)
  ) u_memory_unit (
    .clk_i,
    .rst_ni,
    .cmd_valid_i,
    .cmd_ready_o,
    .cmd_i,
    .scoreboard_increment_o,
    .busy_o,
    .fault_o(mu_fault),
    .mu_wvalid_o,
    .mu_waddr_o,
    .mu_wdata_o,
    .mu_wready_i,
    .mu_bvalid_i,
    .mu_berror_i(mu_berror),
    .mu_bready_o,
    .mu_arvalid_o,
    .mu_araddr_o,
    .mu_arready_i,
    .mu_rvalid_i,
    .mu_rdata_i,
    .mu_rerror_i(mu_rerror),
    .mu_rready_o,
    .mm_req_valid_o(mm_req_valid),
    .mm_req_ready_i(mm_req_ready),
    .mm_req_is_write_o(mm_req_is_write),
    .mm_req_addr_o(mm_req_addr),
    .mm_req_wdata_o(mm_req_wdata),
    .mm_rsp_rdata_i(mm_rsp_rdata)
  );

  sram_arbiter u_sram_arbiter (
    .clk_i,
    .rst_ni,
    .matrix_req_valid_i(1'b0),
    .matrix_req_ready_o(),
    .matrix_req_is_write_i(1'b0),
    .matrix_req_size_bytes_i('0),
    .matrix_req_addr_i('0),
    .matrix_req_wdata_i('0),
    .matrix_rsp_valid_o(),
    .matrix_rsp_rdata_o(),
    .vec_req_valid_i('0),
    .vec_req_ready_o(),
    .vec_req_is_write_i('0),
    .vec_req_transpose_i(1'b0),
    .vec_req_element_width_i('0),
    .vec_req_addr_i('0),
    .vec_req_wdata_i('0),
    .vec_rsp_valid_o(),
    .vec_rsp_rdata_o(),
    .mm_req_valid_i(arb_mm_valid),
    .mm_req_ready_o(arb_mm_ready),
    .mm_req_is_write_i(arb_mm_write),
    .mm_req_addr_i(arb_mm_address),
    .mm_req_wdata_i(arb_mm_data),
    .mm_rsp_valid_o(mm_rsp_valid),
    .mm_rsp_rdata_o(mm_rsp_rdata),
    .sram_rd_req_o(sram_rd_req),
    .sram_wr_req_o(sram_wr_req),
    .sram_req_ready_i(sram_req_ready),
    .sram_addr_o(sram_addr),
    .sram_wdata_o(sram_wdata),
    .sram_wr_be_o(sram_wr_be),
    .sram_tag_o(sram_tag),
    .sram_transpose_o(sram_transpose),
    .sram_element_width_o(sram_element_width),
    .sram_rsp_valid_i(sram_rsp_valid),
    .sram_rsp_tag_i(sram_rsp_tag),
    .sram_rsp_is_write_i(sram_rsp_is_write),
    .sram_rdata_i(sram_rdata),
    .sb_rd_done_o(),
    .sb_rd_tag_o(),
    .sb_wr_done_o(),
    .sb_wr_tag_o()
  );


  assign arb_mm_valid = fixture_mode ? fixture_valid : mm_req_valid;
  assign arb_mm_write = fixture_mode ? fixture_write : mm_req_is_write;
  assign arb_mm_address = fixture_mode ? fixture_address : mm_req_addr;
  assign arb_mm_data = fixture_mode ? fixture_data : mm_req_wdata;
  assign mm_req_ready = !fixture_mode && arb_mm_ready;
  // The arbiter emits an endpoint strobe only when this ready signal is high.
  assign sram_req_ready = endpoint_ready && sram_permit;

  sram_banked u_sram_banked (
    .clk_i,
    .rst_ni,
    .rd_req_i(sram_rd_req),
    .wr_req_i(sram_wr_req),
    .req_ready_o(endpoint_ready),
    .addr_i(sram_addr),
    .wdata_i(sram_wdata),
    .wr_be_i(sram_wr_be),
    .tag_i(sram_tag),
    .transpose_i(sram_transpose),
    .element_width_i(sram_element_width),
    .rsp_valid_o(sram_rsp_valid),
    .rsp_tag_o(sram_rsp_tag),
    .rsp_is_write_o(sram_rsp_is_write),
    .rdata_o(sram_rdata),
    .fault_o(endpoint_fault)
  );

  always #2 i_clk_250m = ~i_clk_250m;
  always #5 i_clk_hbm_ref = ~i_clk_hbm_ref;

  platform_hbm_wrapper #(
    .WidthInterface(WidthInterface),
    .NumHbmPorts(NumHbmPorts),
    .MaxReadsInFlight(8)
  ) u_wrapper (
    .i_clk_250m,
    .i_clk_hbm_ref,
    .i_rst_250m_n,
    .o_clk_450m(clk_i),
    .o_rst_450m_n(rst_ni),
    .hbm_stat_bus,
    .mu_wvalid_i(mu_wvalid_o),
    .mu_wready_o(mu_wready_i),
    .mu_waddr_i(mu_waddr_o),
    .mu_wdata_i(mu_wdata_o),
    .mu_bvalid_o(mu_bvalid_i),
    .mu_bready_i(mu_bready_o),
    .mu_berror_o(mu_berror),
    .mu_arvalid_i(mu_arvalid_o),
    .mu_arready_o(mu_arready_i),
    .mu_araddr_i(mu_araddr_o),
    .mu_rvalid_o(mu_rvalid_i),
    .mu_rready_i(mu_rready_o),
    .mu_rdata_o(mu_rdata_i),
    .mu_rerror_o(mu_rerror),
    .tlc_wvalid_i(tlc_wvalid),
    .tlc_wready_o(tlc_wready),
    .tlc_waddr_i(tlc_waddr),
    .tlc_wdata_i(tlc_wdata),
    .tlc_bvalid_o(tlc_bvalid),
    .tlc_bready_i(tlc_bready),
    .tlc_berror_o(tlc_berror),
    .tlc_arvalid_i(tlc_arvalid),
    .tlc_arready_o(tlc_arready),
    .tlc_araddr_i(tlc_araddr),
    .tlc_rvalid_o(tlc_rvalid),
    .tlc_rready_i(tlc_rready),
    .tlc_rdata_o(tlc_rdata),
    .tlc_rerror_o(tlc_rerror),
    .o_cl_sh_hbm_stat_int(),
    .i_hbm_apb_preset_n_0(monitor_reset_n),
    .o_hbm_apb_paddr_0(),
    .o_hbm_apb_pprot_0(),
    .o_hbm_apb_psel_0(),
    .o_hbm_apb_penable_0(),
    .o_hbm_apb_pwrite_0(),
    .o_hbm_apb_pwdata_0(),
    .o_hbm_apb_pstrb_0(),
    .o_hbm_apb_pready_0(),
    .o_hbm_apb_prdata_0(),
    .o_hbm_apb_pslverr_0(),
    .i_hbm_apb_preset_n_1(monitor_reset_n),
    .o_hbm_apb_paddr_1(),
    .o_hbm_apb_pprot_1(),
    .o_hbm_apb_psel_1(),
    .o_hbm_apb_penable_1(),
    .o_hbm_apb_pwrite_1(),
    .o_hbm_apb_pwdata_1(),
    .o_hbm_apb_pstrb_1(),
    .o_hbm_apb_pready_1(),
    .o_hbm_apb_prdata_1(),
    .o_hbm_apb_pslverr_1()
  );

  always @(posedge clk_i) begin
    if (rst_ni) begin
      if (mu_fault || endpoint_fault) begin
        $fatal(1, "HBM_PATH_FAULT");
      end
      milestones += int'(scoreboard_increment_o);
      if (!fixture_mode && mm_req_valid && !mm_req_ready) begin
        sram_stalls++;
      end
      if (!fixture_mode && sram_rd_req) begin
        mu_sram_reads++;
      end
      if (!fixture_mode && sram_wr_req) begin
        mu_sram_writes++;
      end
      if (mu_arvalid_o && mu_arready_i) begin
        mu_hbm_reads++;
      end
      if (mu_wvalid_o && mu_wready_i) begin
        mu_hbm_writes++;
      end
      if (observe_read_stall && tlc_rvalid && !tlc_rready) begin
        response_stalls++;
      end
    end
  end

  task automatic await_startup(input string phase);
    int unsigned cycles;
    cycles = 0;
    while (rst_ni !== 1'b1 && cycles < 25000) begin
      @(negedge i_clk_250m);
      cycles++;
      if (cycles == 100 || cycles % 5000 == 0) begin
        $display({"HBM_PATH_STARTUP phase=%s cycles=%0d lock=%b native_axi=%b native_apb=%b ",
                  "complete=%b low_seen=%b initialized=%b health=%b ready=%b reset_count=%0d"},
                   phase, cycles, u_wrapper.mmcm_locked, u_wrapper.native_axi_rst_n,
                   u_wrapper.native_apb_rst_n, u_wrapper.apb_complete, u_wrapper.low_seen_q,
                   u_wrapper.initialized_sync_q, u_wrapper.health_good_q,
                   u_wrapper.startup_ready_q, u_wrapper.reset_count_q);
      end
    end
    if (rst_ni !== 1'b1) begin
      $fatal(1, "HBM_PATH_STARTUP_TIMEOUT phase=%s", phase);
    end
    $display("HBM_PATH_STAGE initialized phase=%s time=%t", phase, $realtime);
  endtask

  task automatic csr(input bit write_access, input logic [31:0] address, input logic [31:0] data,
                     output logic [31:0] result);
    @(negedge i_clk_250m);
    hbm_stat_bus.addr = address;
    hbm_stat_bus.wdata = data;
    hbm_stat_bus.wr = write_access;
    hbm_stat_bus.rd = !write_access;
    do @(posedge i_clk_250m); while (!hbm_stat_bus.ack);
    result = hbm_stat_bus.rdata;
    repeat (3) begin
      @(posedge i_clk_250m);
      if (hbm_stat_bus.ack) begin
        $fatal(1, "CSR_HELD_ACK");
      end
    end
    @(negedge i_clk_250m);
    hbm_stat_bus.wr = 1'b0;
    hbm_stat_bus.rd = 1'b0;
    repeat (2) @(negedge i_clk_250m);
    csr_checks++;
  endtask

  task automatic hbm_write(input int unsigned address);
    @(negedge clk_i);
    tlc_waddr = ADDR_WIDTH_HBM'((hbm_base + 34'(address)) >> $clog2(WORD_BYTES));
    for (int i = 0; i < WORD_BYTES; i++) begin
      tlc_wdata[i*8+:8] = expected_hbm[address+i];
    end
    tlc_wvalid = 1'b1;
    do @(posedge clk_i); while (!tlc_wready);
    @(negedge clk_i);
    tlc_wvalid = 1'b0;
    tlc_bready = 1'b1;
    do @(posedge clk_i); while (!tlc_bvalid);
    if (tlc_berror) begin
      $fatal(1, "HBM_PATH_WRITE_ERROR");
    end
    @(negedge clk_i);
    tlc_bready = 1'b0;
    tlc_writes++;
  endtask

  task automatic hbm_read(input int unsigned address);
    byte unsigned expected_byte;
    @(negedge clk_i);
    tlc_araddr  = ADDR_WIDTH_HBM'((hbm_base + 34'(address)) >> $clog2(WORD_BYTES));
    tlc_arvalid = 1'b1;
    do @(posedge clk_i); while (!tlc_arready);
    @(negedge clk_i);
    tlc_arvalid = 1'b0;
    wait (tlc_rvalid);
    if (!skip_backpressure) begin
      observe_read_stall = 1;
      repeat (5) @(negedge clk_i);
      observe_read_stall = 0;
    end
    tlc_rready = 1'b1;
    @(posedge clk_i);
    if (tlc_rerror) begin
      $fatal(1, "HBM_PATH_READ_ERROR");
    end
    for (int i = 0; i < WORD_BYTES; i++) begin
      expected_byte = checking_low_region ? low_hbm_expected[address+i] : expected_hbm[address+i];
      if (tlc_rdata[i*8+:8] !== (expected_byte ^
          ((corrupt_expected && address == 0 && i == 0) ? 8'h01 : 8'h00))) begin
        $fatal(1, "HBM_PATH_DATA_MISMATCH address=%0d", address + i);
      end
      byte_checks++;
    end
    @(negedge clk_i);
    tlc_rready = 1'b0;
    tlc_reads++;
  endtask

  task automatic fixture_row(input bit write_request, input int unsigned address);
    @(negedge clk_i);
    fixture_mode = 1;
    fixture_valid = 1'b1;
    fixture_write = write_request;
    fixture_address = address;
    for (int i = 0; i < ROW_BYTES; i++) begin
      fixture_data[i*8+:8] = expected_sram[address+i];
    end
    do @(posedge clk_i); while (!arb_mm_ready);
    @(negedge clk_i);
    fixture_valid = 1'b0;
    @(posedge clk_i);
    if (!write_request) begin
      if (!mm_rsp_valid) begin
        $fatal(1, "SRAM_READ_RESPONSE_MISSING");
      end
      for (int i = 0; i < ROW_BYTES; i++) begin
        if (mm_rsp_rdata[i*8+:8] !== expected_sram[address+i]) begin
          $fatal(1, "SRAM_PATH_DATA_MISMATCH address=%0d", address + i);
        end
        byte_checks++;
      end
    end
    @(negedge clk_i);
    sram_rows++;
  endtask

  task automatic transfer(input bit store, input int unsigned hbm_address,
                          input int unsigned sram_address, input int unsigned length_bytes);
    int unsigned before_milestones;
    int unsigned before_source_reads;
    int unsigned before_destination_writes;
    before_milestones = milestones;
    before_source_reads = store ? mu_sram_reads : mu_hbm_reads;
    before_destination_writes = store ? mu_hbm_writes : mu_sram_writes;
    for (int i = 0; i < length_bytes; i++) begin
      if (store) begin
        expected_hbm[hbm_address+i] = expected_sram[sram_address+i];
      end else begin
        expected_sram[sram_address+i] = expected_hbm[hbm_address+i];
      end
    end
    @(negedge clk_i);
    fixture_mode = 0;
    sram_permit = skip_backpressure;
    cmd_i = '0;
    cmd_i[18] = store;
    cmd_i[19+:34] = hbm_base + 34'(hbm_address);
    cmd_i[53+:32] = 32'(sram_address);
    cmd_i[85+:32] = 32'(length_bytes);
    cmd_valid_i = 1'b1;
    do @(posedge clk_i); while (!cmd_ready_o);
    @(negedge clk_i);
    cmd_valid_i = 1'b0;
    if (!skip_backpressure) begin
      while (!mm_req_valid) begin
        @(negedge clk_i);
      end
      repeat (3) @(negedge clk_i);
      sram_permit = 1'b1;
    end
    do @(negedge clk_i); while (busy_o);
    repeat (2) @(negedge clk_i);
    if (milestones - before_milestones != 2) begin
      $fatal(1, "HBM_PATH_MILESTONES");
    end
    if ((store ? mu_sram_reads : mu_hbm_reads) == before_source_reads ||
        (store ? mu_hbm_writes : mu_sram_writes) == before_destination_writes) begin
      $fatal(1, "HBM_PATH_TRAFFIC_MISSING store=%0b", store);
    end
    transfers++;
  endtask

  initial begin
    hbm_stat_bus.addr = '0;
    hbm_stat_bus.wdata = '0;
    hbm_stat_bus.wr = 1'b0;
    hbm_stat_bus.rd = 1'b0;
    hbm_stat_bus.user = '0;
    void'($value$plusargs("SEED=%d", seed));
    void'($value$plusargs("CORRUPT_EXPECTED=%d", corrupt_expected));
    void'($value$plusargs("SKIP_RESET=%d", skip_reset));
    void'($value$plusargs("SKIP_BACKPRESSURE=%d", skip_backpressure));
    repeat (100) @(negedge i_clk_250m);
    monitor_reset_n = 1'b1;
    repeat (2) @(negedge i_clk_250m);
    i_rst_250m_n = 1'b1;
    await_startup("platform");
    csr(0, 0, 0, status);
    if (status[3:1] !== 3'b111) begin
      $fatal(1, "HBM_STARTUP_STATUS");
    end
    csr(0, 8, 0, status);
    if (status !== 32'hdead_dead) begin
      $fatal(1, "HBM_UNMAPPED_STATUS");
    end
    for (int region = 0; region < 2; region++) begin
      hbm_base = region == 0 ? 34'b0 : 34'h3fffff000;
      $display("HBM_PATH_STAGE region=%0d base=%h time=%t", region, hbm_base, $realtime);
      for (int i = 0; i < MODEL_BYTES; i++) begin
        expected_hbm[i]  = 8'(i * 37 + seed + region * 61);
        expected_sram[i] = 8'(i * 19 + 83 + region * 47);
      end
      $display("HBM_PATH_STAGE initializing_hbm time=%t", $realtime);
      for (int i = 0; i < MODEL_BYTES; i += WORD_BYTES) begin
        hbm_write(i);
      end
      $display("HBM_PATH_STAGE initializing_sram time=%t", $realtime);
      for (int i = 0; i < MODEL_BYTES; i += ROW_BYTES) begin
        fixture_row(1, i);
      end
      $display("HBM_PATH_STAGE transfers time=%t", $realtime);
      transfer(0, 0, 0, 512);
      transfer(0, 513, 1021, 779);
      transfer(1, 2048, 0, 512);
      transfer(1, 3071, 1023, 777);
      $display("HBM_PATH_STAGE readback time=%t", $realtime);
      for (int i = 0; i < MODEL_BYTES; i += ROW_BYTES) begin
        fixture_row(0, i);
      end
      for (int i = 0; i < MODEL_BYTES; i += WORD_BYTES) begin
        hbm_read(i);
      end
      if (region == 0) begin
        for (int i = 0; i < MODEL_BYTES; i++) begin
          low_hbm_expected[i] = expected_hbm[i];
        end
      end
      regions++;
    end
    // Distinct data in both regions detects truncation or aliasing of upper address bits.
    checking_low_region = 1;
    hbm_base = '0;
    for (int i = 0; i < MODEL_BYTES; i += WORD_BYTES) begin
      hbm_read(i);
    end
    checking_low_region = 0;
    hbm_base = 34'h3fffff000;
    if (!skip_reset) begin
      @(negedge clk_i);
      tlc_arvalid = 1'b1;
      tlc_araddr  = ADDR_WIDTH_HBM'(hbm_base >> $clog2(WORD_BYTES));
      do @(posedge clk_i); while (!tlc_arready);
      @(negedge clk_i);
      tlc_arvalid = 1'b0;
      wait (tlc_rvalid);
      reset_pending++;
      $display("HBM_PATH_STAGE software_reset time=%t", $realtime);
      csr(1, 0, 1, status);
      if (rst_ni !== 1'b0) begin
        $fatal(1, "SOFTWARE_RESET_NOT_ASSERTED");
      end
      csr(0, 4, 0, status);
      if (status[2:1] !== 2'b10) begin
        $fatal(1, "RESET_RELOAD_STATUS status=%h", status);
      end
      csr(1, 0, 0, status);
      repeat (128) begin
        @(negedge i_clk_250m);
        if (rst_ni !== 1'b0 || tlc_rvalid !== 1'b0 || tlc_arready !== 1'b0) begin
          $fatal(1, "RELOAD_REQUIRED_TRAFFIC");
        end
        reload_block_cycles++;
      end
      csr(0, 4, 0, status);
      if (status[2:1] !== 2'b10) begin
        $fatal(1, "RELOAD_INTERLOCK_CLEARED status=%h", status);
      end
      // AFI reload resets both the platform logic and shell-owned monitor boundary.
      // Software reset cannot reset the pinned IP's monitor-owned initialization state.
      $display("HBM_PATH_STAGE afi_reload time=%t", $realtime);
      @(negedge i_clk_250m);
      i_rst_250m_n = 1'b0;
      monitor_reset_n = 1'b0;
      repeat (100) @(negedge i_clk_250m);
      monitor_reset_n = 1'b1;
      repeat (2) @(negedge i_clk_250m);
      i_rst_250m_n = 1'b1;
      afi_reloads++;
      await_startup("afi_reload");
      // Run status crosses back to the configuration domain after client reset releases.
      for (int attempt = 0; attempt < 8; attempt++) begin
        csr(0, 4, 0, status);
        if (status[2:0] === 3'b010) begin
          break;
        end
      end
      if (status[2:0] !== 3'b010) begin
        $fatal(1, "AFI_RELOAD_STATUS status=%h", status);
      end
      repeat (8) @(negedge clk_i);
      if (tlc_rvalid) begin
        $fatal(1, "STALE_RESPONSE_AFTER_RESET");
      end
      hbm_write(0);
      hbm_read(0);
    end
    if (!reset_pending) begin
      $fatal(1, "HBM_PATH_RESET_REQUIRED");
    end
    if (!response_stalls || !sram_stalls) begin
      $fatal(1, "HBM_PATH_BACKPRESSURE_REQUIRED");
    end
    if (transfers != 8 || milestones != 16 || regions != 2 || !byte_checks ||
        !mu_sram_reads || !mu_sram_writes || !mu_hbm_reads || !mu_hbm_writes ||
        afi_reloads != 1 || reload_block_cycles != 128) begin
      $fatal(1, "HBM_PATH_COUNTS");
    end
    $display({"HBM_PATH_PASS transfers=%0d milestones=%0d bytes=%0d tlc_reads=%0d ",
              "tlc_writes=%0d stalls=%0d resets=%0d csr=%0d sram_rows=%0d ",
              "afi_reloads=%0d reload_block_cycles=%0d regions=%0d mu_sram_reads=%0d ",
              "mu_sram_writes=%0d mu_hbm_reads=%0d mu_hbm_writes=%0d sram_stalls=%0d"}, transfers,
               milestones, byte_checks, tlc_reads, tlc_writes, response_stalls, reset_pending,
               csr_checks, sram_rows, afi_reloads, reload_block_cycles, regions, mu_sram_reads,
               mu_sram_writes, mu_hbm_reads, mu_hbm_writes, sram_stalls);
    $finish;
  end
  initial begin
    #500000;
    $fatal(1, "HBM_PATH_WATCHDOG");
  end
endmodule
