module hbm_controller_tb #(
  parameter int unsigned NumHbmPorts = 3,
  parameter int unsigned WidthInterface = 512,
  parameter int unsigned MaxReadsInFlight = 8
);
  timeunit 1ns; timeprecision 1ps;
  localparam int unsigned WORD_BYTES = WidthInterface / 8;
  localparam int unsigned ADDR_WIDTH = 34 - $clog2(WORD_BYTES);
  localparam int unsigned BEATS = WidthInterface / 256;
  localparam int unsigned SECOND_PORT = NumHbmPorts > 1 ? 1 : 0;
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic fatal_error;
  logic [1:0] wvalid;
  logic [1:0] wready;
  logic [1:0][ADDR_WIDTH-1:0] waddr;
  logic [1:0][WidthInterface-1:0] wdata;
  logic [1:0] bvalid;
  logic [1:0] bready;
  logic [1:0] berror;
  logic [1:0] arvalid;
  logic [1:0] arready;
  logic [1:0][ADDR_WIDTH-1:0] araddr;
  logic [1:0] rvalid;
  logic [1:0] rready;
  logic [1:0][WidthInterface-1:0] rdata;
  logic [1:0] rerror;
  logic [NumHbmPorts-1:0][34-1:0] hbm_awaddr;
  logic [NumHbmPorts-1:0][2-1:0] hbm_awburst;
  logic [NumHbmPorts-1:0][6-1:0] hbm_awid;
  logic [NumHbmPorts-1:0][4-1:0] hbm_awlen;
  logic [NumHbmPorts-1:0][3-1:0] hbm_awsize;
  logic [NumHbmPorts-1:0] hbm_awvalid;
  logic [NumHbmPorts-1:0] hbm_awready;
  logic [NumHbmPorts-1:0][256-1:0] hbm_wdata;
  logic [NumHbmPorts-1:0][32-1:0] hbm_wstrb;
  logic [NumHbmPorts-1:0] hbm_wlast;
  logic [NumHbmPorts-1:0] hbm_wvalid;
  logic [NumHbmPorts-1:0] hbm_wready;
  logic [NumHbmPorts-1:0][6-1:0] hbm_bid;
  logic [NumHbmPorts-1:0][2-1:0] hbm_bresp;
  logic [NumHbmPorts-1:0] hbm_bvalid;
  logic [NumHbmPorts-1:0] hbm_bready;
  logic [NumHbmPorts-1:0][34-1:0] hbm_araddr;
  logic [NumHbmPorts-1:0][2-1:0] hbm_arburst;
  logic [NumHbmPorts-1:0][6-1:0] hbm_arid;
  logic [NumHbmPorts-1:0][4-1:0] hbm_arlen;
  logic [NumHbmPorts-1:0][3-1:0] hbm_arsize;
  logic [NumHbmPorts-1:0] hbm_arvalid;
  logic [NumHbmPorts-1:0] hbm_arready;
  logic [NumHbmPorts-1:0][256-1:0] hbm_rdata;
  logic [NumHbmPorts-1:0][6-1:0] hbm_rid;
  logic [NumHbmPorts-1:0][2-1:0] hbm_rresp;
  logic [NumHbmPorts-1:0] hbm_rlast;
  logic [NumHbmPorts-1:0] hbm_rvalid;
  logic [NumHbmPorts-1:0] hbm_rready;
  byte unsigned memory[65536];
  bit read_pending[NumHbmPorts];
  int unsigned read_address[NumHbmPorts];
  int unsigned read_beat[NumHbmPorts];
  bit address_pending[NumHbmPorts];
  int unsigned write_address[NumHbmPorts];
  int unsigned write_beats[NumHbmPorts];
  logic [WidthInterface-1:0] write_buffer[NumHbmPorts];
  bit write_committed[NumHbmPorts];
  bit hold_axi;
  bit hold_b;
  bit partial_write;
  bit [NumHbmPorts-1:0] hold_read_response;
  int unsigned read_completions[NumHbmPorts];
  int unsigned tlc_grants;
  int unsigned retained_responses;
  int unsigned reordered_responses;
  int unsigned fault_drains;
  int unsigned partial_write_resets;
  int unsigned pending_b_resets;
  bit inject_unsolicited;
  bit inject_last;
  bit error_read;
  bit error_write;
  bit skip_reset;
  bit skip_backpressure;
  bit corrupt_expected;
  int unsigned seed = 1;
  int unsigned cycle_count;
  int unsigned checked_reads;
  int unsigned checked_writes;
  int unsigned checked_write_beats;
  int unsigned error_responses;
  int unsigned observed_stalls;
  int unsigned observed_resets;
  int unsigned observed_faults;
  int unsigned axi_reads;
  int unsigned axi_writes;

  always #1.111 clk = ~clk;

  hbm_controller #(
    .NumHbmPorts(NumHbmPorts),
    .WidthInterface(WidthInterface),
    .MaxReadsInFlight(MaxReadsInFlight)
  ) u_controller (
    .clk_i(clk),
    .rst_ni(rst_n),
    .fatal_error_o(fatal_error),
    .mu_wvalid_i(wvalid[0]),
    .mu_wready_o(wready[0]),
    .mu_waddr_i(waddr[0]),
    .mu_wdata_i(wdata[0]),
    .mu_bvalid_o(bvalid[0]),
    .mu_bready_i(bready[0]),
    .mu_berror_o(berror[0]),
    .mu_arvalid_i(arvalid[0]),
    .mu_arready_o(arready[0]),
    .mu_araddr_i(araddr[0]),
    .mu_rvalid_o(rvalid[0]),
    .mu_rready_i(rready[0]),
    .mu_rdata_o(rdata[0]),
    .mu_rerror_o(rerror[0]),
    .tlc_wvalid_i(wvalid[1]),
    .tlc_wready_o(wready[1]),
    .tlc_waddr_i(waddr[1]),
    .tlc_wdata_i(wdata[1]),
    .tlc_bvalid_o(bvalid[1]),
    .tlc_bready_i(bready[1]),
    .tlc_berror_o(berror[1]),
    .tlc_arvalid_i(arvalid[1]),
    .tlc_arready_o(arready[1]),
    .tlc_araddr_i(araddr[1]),
    .tlc_rvalid_o(rvalid[1]),
    .tlc_rready_i(rready[1]),
    .tlc_rdata_o(rdata[1]),
    .tlc_rerror_o(rerror[1]),
    .hbm_awaddr_o(hbm_awaddr),
    .hbm_awburst_o(hbm_awburst),
    .hbm_awid_o(hbm_awid),
    .hbm_awlen_o(hbm_awlen),
    .hbm_awsize_o(hbm_awsize),
    .hbm_awvalid_o(hbm_awvalid),
    .hbm_awready_i(hbm_awready),
    .hbm_wdata_o(hbm_wdata),
    .hbm_wstrb_o(hbm_wstrb),
    .hbm_wlast_o(hbm_wlast),
    .hbm_wvalid_o(hbm_wvalid),
    .hbm_wready_i(hbm_wready),
    .hbm_bid_i(hbm_bid),
    .hbm_bresp_i(hbm_bresp),
    .hbm_bvalid_i(hbm_bvalid),
    .hbm_bready_o(hbm_bready),
    .hbm_araddr_o(hbm_araddr),
    .hbm_arburst_o(hbm_arburst),
    .hbm_arid_o(hbm_arid),
    .hbm_arlen_o(hbm_arlen),
    .hbm_arsize_o(hbm_arsize),
    .hbm_arvalid_o(hbm_arvalid),
    .hbm_arready_i(hbm_arready),
    .hbm_rdata_i(hbm_rdata),
    .hbm_rid_i(hbm_rid),
    .hbm_rresp_i(hbm_rresp),
    .hbm_rlast_i(hbm_rlast),
    .hbm_rvalid_i(hbm_rvalid),
    .hbm_rready_o(hbm_rready)
  );

  // The fixture accepts AW and W independently and stores bytes in a separate memory.
  always @(negedge clk) begin
    hbm_arready = '0;
    hbm_awready = '0;
    hbm_wready = '0;
    hbm_rvalid = '0;
    hbm_rdata = '0;
    hbm_rid = '0;
    hbm_rresp = '0;
    hbm_rlast = '0;
    hbm_bvalid = '0;
    hbm_bid = '0;
    hbm_bresp = '0;
    if (rst_n) begin
      for (int p = 0; p < NumHbmPorts; p++) begin
        hbm_arready[p] = !hold_axi && !read_pending[p] &&
            (skip_backpressure || ((cycle_count + p + seed) % 4 != 0));
        hbm_awready[p] = !hold_axi && !address_pending[p] &&
            (skip_backpressure || ((cycle_count + p + seed) % 5 == 0));
        hbm_wready[p] = !hold_axi && write_beats[p] < BEATS &&
            (!partial_write || write_beats[p] == 0) &&
            (skip_backpressure || ((cycle_count + p + seed) % 3 != 0));
        if (read_pending[p] && !hold_read_response[p]) begin
          hbm_rvalid[p] = 1'b1;
          hbm_rlast[p]  = (read_beat[p] == BEATS - 1) ^ inject_last;
          hbm_rresp[p]  = error_read ? 2'b10 : 2'b00;
          for (int b = 0; b < 32; b++) begin
            hbm_rdata[p][8*b+:8] = memory[read_address[p]+32*read_beat[p]+b];
          end
        end
        if (write_committed[p] && !hold_b) begin
          hbm_bvalid[p] = 1'b1;
          hbm_bresp[p]  = error_write ? 2'b10 : 2'b00;
        end
      end
      if (inject_unsolicited) begin
        hbm_rvalid[0] = 1'b1;
        hbm_rid[0] = 6'd63;
        hbm_rlast[0] = 1'b1;
      end
    end
  end

  typedef struct packed {
    logic rst_n;
    logic [1:0] arvalid;
    logic [1:0] arready;
    logic [1:0] wvalid;
    logic [1:0] wready;
    logic [1:0] rvalid;
    logic [1:0] rready;
    logic [1:0] bvalid;
    logic [1:0] bready;
    logic inject_unsolicited;
    logic [NumHbmPorts-1:0] hbm_arvalid;
    logic [NumHbmPorts-1:0] hbm_arready;
    logic [NumHbmPorts-1:0] hbm_awvalid;
    logic [NumHbmPorts-1:0] hbm_awready;
    logic [NumHbmPorts-1:0] hbm_wvalid;
    logic [NumHbmPorts-1:0] hbm_wready;
    logic [NumHbmPorts-1:0][6-1:0] hbm_arid;
    logic [NumHbmPorts-1:0][4-1:0] hbm_arlen;
    logic [NumHbmPorts-1:0][3-1:0] hbm_arsize;
    logic [NumHbmPorts-1:0][2-1:0] hbm_arburst;
    logic [NumHbmPorts-1:0][34-1:0] hbm_araddr;
    logic [NumHbmPorts-1:0] hbm_rvalid;
    logic [NumHbmPorts-1:0] hbm_rready;
    logic [NumHbmPorts-1:0][6-1:0] hbm_awid;
    logic [NumHbmPorts-1:0][4-1:0] hbm_awlen;
    logic [NumHbmPorts-1:0][3-1:0] hbm_awsize;
    logic [NumHbmPorts-1:0][2-1:0] hbm_awburst;
    logic [NumHbmPorts-1:0][34-1:0] hbm_awaddr;
    logic [NumHbmPorts-1:0] hbm_wlast;
    logic [NumHbmPorts-1:0][32-1:0] hbm_wstrb;
    logic [NumHbmPorts-1:0][256-1:0] hbm_wdata;
    logic [NumHbmPorts-1:0] hbm_bvalid;
    logic [NumHbmPorts-1:0] hbm_bready;
  } model_sample_t;
  // Sample the complete transfer at the edge before changing fixture state.
  // Delayed updates also keep scenario waiters out of the DUT's sampling region.
  always @(posedge clk) begin : update_model
    model_sample_t bus;
    bus.rst_n = rst_n;
    bus.arvalid = arvalid;
    bus.arready = arready;
    bus.wvalid = wvalid;
    bus.wready = wready;
    bus.rvalid = rvalid;
    bus.rready = rready;
    bus.bvalid = bvalid;
    bus.bready = bready;
    bus.inject_unsolicited = inject_unsolicited;
    bus.hbm_arvalid = hbm_arvalid;
    bus.hbm_arready = hbm_arready;
    bus.hbm_awvalid = hbm_awvalid;
    bus.hbm_awready = hbm_awready;
    bus.hbm_wvalid = hbm_wvalid;
    bus.hbm_wready = hbm_wready;
    bus.hbm_arid = hbm_arid;
    bus.hbm_arlen = hbm_arlen;
    bus.hbm_arsize = hbm_arsize;
    bus.hbm_arburst = hbm_arburst;
    bus.hbm_araddr = hbm_araddr;
    bus.hbm_rvalid = hbm_rvalid;
    bus.hbm_rready = hbm_rready;
    bus.hbm_awid = hbm_awid;
    bus.hbm_awlen = hbm_awlen;
    bus.hbm_awsize = hbm_awsize;
    bus.hbm_awburst = hbm_awburst;
    bus.hbm_awaddr = hbm_awaddr;
    bus.hbm_wlast = hbm_wlast;
    bus.hbm_wstrb = hbm_wstrb;
    bus.hbm_wdata = hbm_wdata;
    bus.hbm_bvalid = hbm_bvalid;
    bus.hbm_bready = hbm_bready;
    #1ps;
    cycle_count = cycle_count + 1;
    if (!bus.rst_n) begin
      for (int p = 0; p < NumHbmPorts; p++) begin
        read_pending[p] = 1'b0;
        read_address[p] = 0;
        read_beat[p] = 0;
        address_pending[p] = 1'b0;
        write_address[p] = 0;
        write_beats[p] = 0;
        write_buffer[p] = '0;
        write_committed[p] = 1'b0;
      end
    end else begin
      if ((bus.arvalid == 2'b11 && bus.arready[1]) || (bus.wvalid == 2'b11 && bus.wready[1])) begin
        if ((bus.arvalid == 2'b11 && bus.arready[0]) ||
            (bus.wvalid == 2'b11 && bus.wready[0])) begin
          $fatal(1, "HBM_CONTROLLER_TLC_PRIORITY");
        end
        tlc_grants = tlc_grants + 1;
      end
      if ((|(bus.rvalid & ~bus.rready)) || (|(bus.bvalid & ~bus.bready))) begin
        retained_responses = retained_responses + 1;
      end
      for (int p = 0; p < NumHbmPorts; p++) begin
        if ((bus.hbm_arvalid[p] && !bus.hbm_arready[p]) ||
            (bus.hbm_awvalid[p] && !bus.hbm_awready[p]) ||
            (bus.hbm_wvalid[p] && !bus.hbm_wready[p])) begin
          observed_stalls = observed_stalls + 1;
        end
        if (bus.hbm_arvalid[p] && bus.hbm_arready[p]) begin
          if (bus.hbm_arid[p] != 0 || bus.hbm_arlen[p] != 4'(BEATS - 1) ||
              bus.hbm_arsize[p] != 3'd5 || bus.hbm_arburst[p] != 2'b01 ||
              bus.hbm_araddr[p] % 34'(WORD_BYTES) != 0 ||
              (bus.hbm_araddr[p] / 34'(WORD_BYTES)) % 34'(NumHbmPorts) != 34'(p)) begin
            $fatal(1, "HBM_CONTROLLER_READ_PROTOCOL");
          end
          read_pending[p] = 1'b1;
          read_address[p] = int'(bus.hbm_araddr[p]);
          read_beat[p] = 0;
          axi_reads = axi_reads + 1;
        end
        if (bus.hbm_rvalid[p] && bus.hbm_rready[p] && !bus.inject_unsolicited) begin
          if (read_beat[p] == BEATS - 1) begin
            read_pending[p] = 1'b0;
            read_completions[p] = read_completions[p] + 1;
          end else begin
            read_beat[p] = read_beat[p] + 1;
          end
        end
        if (bus.hbm_awvalid[p] && bus.hbm_awready[p]) begin
          if (bus.hbm_awid[p] != 0 || bus.hbm_awlen[p] != 4'(BEATS - 1) ||
              bus.hbm_awsize[p] != 3'd5 || bus.hbm_awburst[p] != 2'b01 ||
              bus.hbm_awaddr[p] % 34'(WORD_BYTES) != 0 ||
              (bus.hbm_awaddr[p] / 34'(WORD_BYTES)) % 34'(NumHbmPorts) != 34'(p)) begin
            $fatal(1, "HBM_CONTROLLER_WRITE_PROTOCOL");
          end
          address_pending[p] = 1'b1;
          write_address[p] = int'(bus.hbm_awaddr[p]);
          axi_writes = axi_writes + 1;
        end
        if (bus.hbm_wvalid[p] && bus.hbm_wready[p]) begin
          if (bus.hbm_wlast[p] != (write_beats[p] == BEATS - 1) || bus.hbm_wstrb[p] != '1) begin
            $fatal(1, "HBM_CONTROLLER_WRITE_BEAT");
          end
          write_buffer[p][256*write_beats[p]+:256] = bus.hbm_wdata[p];
          write_beats[p] = write_beats[p] + 1;
          checked_write_beats = checked_write_beats + 1;
        end
        if (address_pending[p] && write_beats[p] == BEATS && !write_committed[p]) begin
          if (write_buffer[p] !== pattern(int'(write_address[p] / WORD_BYTES))) begin
            $fatal(1, "HBM_CONTROLLER_WRITE_DATA_MISMATCH");
          end
          for (int b = 0; b < WORD_BYTES; b++) begin
            memory[write_address[p]+b] = write_buffer[p][8*b+:8];
          end
          write_committed[p] = 1'b1;
        end
        if (bus.hbm_bvalid[p] && bus.hbm_bready[p]) begin
          address_pending[p] = 1'b0;
          write_beats[p] = 0;
          write_committed[p] = 1'b0;
        end
      end
    end
  end

  for (genvar c = 0; c < 2; c++) begin : gen_response_assertions
    ReadStable_A :
    assert property (@(posedge clk) disable iff (!rst_n)
      rvalid[c] && !rready[c] |=> rvalid[c] && $stable(
      {rdata[c], rerror[c]}
    ))
    else $fatal(1, "HBM_CONTROLLER_READ_UNSTABLE");
    WriteStable_A :
    assert property (@(posedge clk) disable iff (!rst_n)
      bvalid[c] && !bready[c] |=> bvalid[c] && $stable(
      berror[c]
    ))
    else $fatal(1, "HBM_CONTROLLER_WRITE_UNSTABLE");
  end

  function automatic logic [WidthInterface-1:0] pattern(input int address);
    logic [WidthInterface-1:0] value;
    for (int b = 0; b < WORD_BYTES; b++) begin
      value[8*b+:8] = 8'((address * 37 + b * 13 + seed) ^ (b >> 2));
    end
    return value;
  endfunction

  task automatic reset_dut;
    @(negedge clk);
    rst_n = 1'b0;
    wvalid = '0;
    arvalid = '0;
    rready = '0;
    bready = '0;
    inject_unsolicited = 1'b0;
    inject_last = 1'b0;
    error_read = 1'b0;
    error_write = 1'b0;
    repeat (5) @(negedge clk);
    rst_n = 1'b1;
    repeat (3) @(negedge clk);
    if (fatal_error || rvalid != 0 || bvalid != 0) begin
      $fatal(1, "HBM_CONTROLLER_RESET_STATE");
    end
  endtask

  task automatic write_word(input int client, input int address, input bit expect_error);
    @(negedge clk);
    waddr[client]  = ADDR_WIDTH'(address);
    wdata[client]  = pattern(address);
    wvalid[client] = 1'b1;
    do @(posedge clk); while (!wready[client]);
    @(negedge clk);
    wvalid[client] = 1'b0;
    wait (bvalid[client]);
    repeat (skip_backpressure ? 0 : 5) @(negedge clk);
    bready[client] = 1'b1;
    @(posedge clk);
    if (!bvalid[client] || berror[client] !== expect_error) begin
      $fatal(1, "HBM_CONTROLLER_WRITE_RESPONSE");
    end
    checked_writes = checked_writes + 1;
    if (expect_error) begin
      error_responses = error_responses + 1;
    end
    @(negedge clk);
    bready[client] = 1'b0;
  endtask

  task automatic read_word(input int client, input int address, input bit expect_error);
    logic [WidthInterface-1:0] expected;
    expected = pattern(address);
    if (corrupt_expected) begin
      expected[0] = ~expected[0];
    end
    @(negedge clk);
    araddr[client]  = ADDR_WIDTH'(address);
    arvalid[client] = 1'b1;
    do @(posedge clk); while (!arready[client]);
    @(negedge clk);
    arvalid[client] = 1'b0;
    wait (rvalid[client]);
    repeat (skip_backpressure ? 0 : 7) @(negedge clk);
    rready[client] = 1'b1;
    @(posedge clk);
    if (!rvalid[client] || rerror[client] !== expect_error) begin
      $fatal(1, "HBM_CONTROLLER_READ_RESPONSE");
    end
    if (!expect_error && rdata[client] !== expected) begin
      $fatal(1, "HBM_CONTROLLER_DATA_MISMATCH client=%0d address=%0d", client, address);
    end
    checked_reads = checked_reads + 1;
    if (expect_error) begin
      error_responses = error_responses + 1;
    end
    @(negedge clk);
    rready[client] = 1'b0;
  endtask

  task automatic queued_reads;
    for (int n = 0; n < MaxReadsInFlight; n++) begin
      @(negedge clk);
      araddr[0]  = ADDR_WIDTH'(128 + n);
      arvalid[0] = 1'b1;
      do @(posedge clk); while (!arready[0]);
      @(negedge clk);
      arvalid[0] = 1'b0;
    end
    repeat (3) @(negedge clk);
    if (arready != 0) begin
      $fatal(1, "HBM_CONTROLLER_READ_CAPACITY");
    end
    for (int n = 0; n < MaxReadsInFlight; n++) begin
      wait (rvalid[0]);
      @(negedge clk);
      rready[0] = 1'b1;
      @(posedge clk);
      if (!rvalid[0] || rerror[0] || rdata[0] !== pattern(128 + n)) begin
        $fatal(1, "HBM_CONTROLLER_ORDERING");
      end
      checked_reads = checked_reads + 1;
      @(negedge clk);
      rready[0] = 1'b0;
    end
  endtask

  task automatic submit_read(input int address);
    @(negedge clk);
    araddr[0]  = ADDR_WIDTH'(address);
    arvalid[0] = 1'b1;
    do @(posedge clk); while (!arready[0]);
    @(negedge clk);
    arvalid[0] = 1'b0;
  endtask

  task automatic submit_write(input int address);
    @(negedge clk);
    waddr[0]  = ADDR_WIDTH'(address);
    wdata[0]  = pattern(address);
    wvalid[0] = 1'b1;
    do @(posedge clk); while (!wready[0]);
    @(negedge clk);
    wvalid[0] = 1'b0;
  endtask

  task automatic consume_read(input int address);
    wait (rvalid[0]);
    @(negedge clk);
    rready[0] = 1'b1;
    @(posedge clk);
    if (!rvalid[0] || rerror[0] || rdata[0] !== pattern(address)) begin
      $fatal(1, "HBM_CONTROLLER_REORDER_DATA");
    end
    checked_reads = checked_reads + 1;
    @(negedge clk);
    rready[0] = 1'b0;
  endtask

  task automatic reorder_reads;
    int unsigned before_completion;
    if (NumHbmPorts > 1 && MaxReadsInFlight > 1) begin
      @(negedge clk);
      hold_read_response[0] = 1'b1;
      before_completion = read_completions[SECOND_PORT];
      submit_read(NumHbmPorts * 8);
      submit_read(NumHbmPorts * 8 + 1);
      wait (read_completions[SECOND_PORT] > before_completion);
      repeat (4) @(negedge clk);
      if (!read_pending[0] || rvalid[0]) begin
        $fatal(1, "HBM_CONTROLLER_REORDER_REQUIRED");
      end
      reordered_responses   = reordered_responses + 1;
      hold_read_response[0] = 1'b0;
      consume_read(NumHbmPorts * 8);
      consume_read(NumHbmPorts * 8 + 1);
    end
  endtask

  task automatic fault_with_stalled_requests;
    logic [33:0] saved_araddr;
    logic [33:0] saved_awaddr;
    logic [255:0] saved_wdata;
    int unsigned before_reads;
    int unsigned before_writes;
    bit read_done;
    bit write_done;
    @(negedge clk);
    hold_axi = 1'b1;
    before_reads = axi_reads;
    before_writes = axi_writes;
    fork
      submit_read(NumHbmPorts * 9);
      submit_write(NumHbmPorts * 10);
    join
    wait (hbm_arvalid[0] && hbm_awvalid[0] && hbm_wvalid[0]);
    @(negedge clk);
    saved_araddr = hbm_araddr[0];
    saved_awaddr = hbm_awaddr[0];
    saved_wdata = hbm_wdata[0];
    inject_unsolicited = 1'b1;
    wait (fatal_error);
    repeat (4) begin
      @(negedge clk);
      if (!hbm_arvalid[0] || !hbm_awvalid[0] || !hbm_wvalid[0] ||
          hbm_araddr[0] !== saved_araddr || hbm_awaddr[0] !== saved_awaddr ||
          hbm_wdata[0] !== saved_wdata || arready != 0 || wready != 0) begin
        $fatal(1, "HBM_CONTROLLER_FAULT_STABILITY");
      end
    end
    observed_faults = observed_faults + 1;
    inject_unsolicited = 1'b0;
    hold_axi = 1'b0;
    read_done = 1'b0;
    write_done = 1'b0;
    @(negedge clk);
    rready[0] = 1'b1;
    bready[0] = 1'b1;
    while (!read_done || !write_done) begin
      @(posedge clk);
      if (rvalid[0]) begin
        if (rerror[0] || rdata[0] !== pattern(NumHbmPorts * 9)) begin
          $fatal(1, "HBM_CONTROLLER_FAULT_READ_DRAIN");
        end
        read_done = 1'b1;
      end
      if (bvalid[0]) begin
        if (berror[0]) begin
          $fatal(1, "HBM_CONTROLLER_FAULT_WRITE_DRAIN");
        end
        write_done = 1'b1;
      end
    end
    @(negedge clk);
    rready[0] = 1'b0;
    bready[0] = 1'b0;
    if (axi_reads != before_reads + 1 || axi_writes != before_writes + 1 || !fatal_error) begin
      $fatal(1, "HBM_CONTROLLER_FAULT_DRAIN_REQUIRED");
    end
    fault_drains = fault_drains + 1;
    reset_dut();
  endtask

  task automatic reset_write_phases;
    if (BEATS > 1) begin
      @(negedge clk);
      partial_write = 1'b1;
      submit_write(NumHbmPorts * 11);
      wait (write_beats[0] == 1 && address_pending[0]);
      @(negedge clk);
      if (!hbm_wvalid[0] || write_committed[0]) begin
        $fatal(1, "HBM_CONTROLLER_PARTIAL_RESET_REQUIRED");
      end
      partial_write_resets = partial_write_resets + 1;
      observed_resets = observed_resets + 1;
      reset_dut();
      partial_write = 1'b0;
    end
    @(negedge clk);
    hold_b = 1'b1;
    submit_write(NumHbmPorts * 12);
    wait (write_committed[0]);
    repeat (3) @(negedge clk);
    if (bvalid != 0 || !address_pending[0] || write_beats[0] != BEATS) begin
      $fatal(1, "HBM_CONTROLLER_PENDING_B_RESET_REQUIRED");
    end
    pending_b_resets = pending_b_resets + 1;
    observed_resets  = observed_resets + 1;
    reset_dut();
    hold_b = 1'b0;
    write_word(0, NumHbmPorts * 12, 1'b0);
    read_word(0, NumHbmPorts * 12, 1'b0);
  endtask

  initial begin : run_test
    wvalid = '0;
    arvalid = '0;
    waddr = '0;
    wdata = '0;
    araddr = '0;
    rready = '0;
    bready = '0;
    hold_axi = 1'b0;
    hold_b = 1'b0;
    partial_write = 1'b0;
    hold_read_response = '0;
    tlc_grants = 0;
    retained_responses = 0;
    reordered_responses = 0;
    fault_drains = 0;
    partial_write_resets = 0;
    pending_b_resets = 0;
    for (int p = 0; p < NumHbmPorts; p++) begin
      read_completions[p] = 0;
    end
    cycle_count = 0;
    checked_reads = 0;
    checked_writes = 0;
    checked_write_beats = 0;
    error_responses = 0;
    observed_stalls = 0;
    observed_resets = 0;
    observed_faults = 0;
    axi_reads = 0;
    axi_writes = 0;
    skip_reset = 1'b0;
    if ($value$plusargs("SKIP_RESET=%d", skip_reset)) begin
    end
    skip_backpressure = 1'b0;
    if ($value$plusargs("SKIP_BACKPRESSURE=%d", skip_backpressure)) begin
    end
    corrupt_expected = 1'b0;
    if ($value$plusargs("CORRUPT_EXPECTED=%d", corrupt_expected)) begin
    end
    if ($value$plusargs("SEED=%d", seed)) begin
    end
    for (int a = 0; a < 65536 / WORD_BYTES; a++) begin
      for (int b = 0; b < WORD_BYTES; b++) begin
        memory[a*WORD_BYTES+b] = 8'((a * 37 + b * 13 + seed) ^ (b >> 2));
        if ((a >= 1 && a <= 8) || (a >= 17 && a <= 24) || a == 48 || a == 50) begin
          memory[a*WORD_BYTES+b] = ~memory[a*WORD_BYTES+b];
        end
      end
    end
    reset_dut();
    for (int a = 1; a < 9; a++) begin
      fork
        write_word(0, a, 1'b0);
        write_word(1, a + 16, 1'b0);
      join
      fork
        read_word(0, a + 16, 1'b0);
        read_word(1, a, 1'b0);
      join
    end
    fork
      write_word(0, 48, 1'b0);
      read_word(1, 1, 1'b0);
    join
    queued_reads();
    reorder_reads();
    error_read = 1'b1;
    read_word(0, 1, 1'b1);
    error_read  = 1'b0;
    error_write = 1'b1;
    write_word(1, 50, 1'b1);
    error_write = 1'b0;
    if (!skip_reset) begin
      @(negedge clk);
      hold_axi   = 1'b1;
      araddr[0]  = ADDR_WIDTH'(60);
      arvalid[0] = 1'b1;
      do @(posedge clk); while (!arready[0]);
      @(negedge clk);
      arvalid[0] = 1'b0;
      wait (|hbm_arvalid);
      repeat (3) @(negedge clk);
      if (!(|(hbm_arvalid & ~hbm_arready))) begin
        $fatal(1, "HBM_CONTROLLER_RESET_REQUIRED");
      end
      observed_resets = observed_resets + 1;
      reset_dut();
      hold_axi = 1'b0;
      read_word(0, 1, 1'b0);
      reset_write_phases();
    end
    fault_with_stalled_requests();
    @(negedge clk);
    inject_unsolicited = 1'b1;
    wait (fatal_error);
    @(negedge clk);
    if (arready != 0 || wready != 0) begin
      $fatal(1, "HBM_CONTROLLER_FATAL_ACCEPTANCE");
    end
    observed_faults = observed_faults + 1;
    reset_dut();
    inject_last = 1'b1;
    @(negedge clk);
    araddr[1]  = ADDR_WIDTH'(2);
    arvalid[1] = 1'b1;
    do @(posedge clk); while (!arready[1]);
    @(negedge clk);
    arvalid[1] = 1'b0;
    wait (fatal_error);
    observed_faults = observed_faults + 1;
    reset_dut();
    read_word(1, 2, 1'b0);
    if (observed_resets == 0) begin
      $fatal(1, "HBM_CONTROLLER_RESET_REQUIRED");
    end
    if (skip_backpressure || observed_stalls == 0) begin
      $fatal(1, "HBM_CONTROLLER_BACKPRESSURE_REQUIRED");
    end
    if (tlc_grants == 0 || retained_responses == 0 || fault_drains == 0 ||
        (!skip_reset && pending_b_resets == 0) ||
        (NumHbmPorts > 1 && MaxReadsInFlight > 1 && reordered_responses == 0)) begin
      $fatal(1, "HBM_CONTROLLER_SCENARIO_REQUIRED");
    end
    $display(
      {"HBM_CONTROLLER_PASS reads=%0d writes=%0d errors=%0d stalls=%0d ",
       "resets=%0d faults=%0d axi_reads=%0d axi_writes=%0d ",
       "tlc_grants=%0d retained_responses=%0d reordered_responses=%0d ",
       "fault_drains=%0d partial_write_resets=%0d pending_b_resets=%0d checked_write_beats=%0d"},
        checked_reads, checked_writes, error_responses, observed_stalls, observed_resets,
        observed_faults, axi_reads, axi_writes, tlc_grants, retained_responses, reordered_responses,
        fault_drains, partial_write_resets, pending_b_resets, checked_write_beats);
    $finish;
  end

  initial begin : watchdog
    #1000000;
    $fatal(1, "HBM_CONTROLLER_WATCHDOG");
  end
endmodule
