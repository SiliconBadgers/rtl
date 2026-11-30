module hbm_controller #(
  parameter int unsigned NumHbmPorts = 32,
  parameter int unsigned WidthInterface = 512,
  parameter int unsigned MaxReadsInFlight = 32
) (
  input logic clk_i,
  input logic rst_ni,
  input logic mu_wvalid_i,
  output logic mu_wready_o,
  input logic [34-$clog2(WidthInterface/8)-1:0] mu_waddr_i,
  input logic [WidthInterface-1:0] mu_wdata_i,
  output logic mu_bvalid_o,
  input logic mu_bready_i,
  output logic mu_berror_o,
  input logic mu_arvalid_i,
  output logic mu_arready_o,
  input logic [34-$clog2(WidthInterface/8)-1:0] mu_araddr_i,
  output logic mu_rvalid_o,
  input logic mu_rready_i,
  output logic [WidthInterface-1:0] mu_rdata_o,
  output logic mu_rerror_o,
  input logic tlc_wvalid_i,
  output logic tlc_wready_o,
  input logic [34-$clog2(WidthInterface/8)-1:0] tlc_waddr_i,
  input logic [WidthInterface-1:0] tlc_wdata_i,
  output logic tlc_bvalid_o,
  input logic tlc_bready_i,
  output logic tlc_berror_o,
  input logic tlc_arvalid_i,
  output logic tlc_arready_o,
  input logic [34-$clog2(WidthInterface/8)-1:0] tlc_araddr_i,
  output logic tlc_rvalid_o,
  input logic tlc_rready_i,
  output logic [WidthInterface-1:0] tlc_rdata_o,
  output logic tlc_rerror_o,
  output logic [NumHbmPorts-1:0][33:0] hbm_awaddr_o,
  output logic [NumHbmPorts-1:0][1:0] hbm_awburst_o,
  output logic [NumHbmPorts-1:0][5:0] hbm_awid_o,
  output logic [NumHbmPorts-1:0][3:0] hbm_awlen_o,
  output logic [NumHbmPorts-1:0][2:0] hbm_awsize_o,
  output logic [NumHbmPorts-1:0] hbm_awvalid_o,
  input logic [NumHbmPorts-1:0] hbm_awready_i,
  output logic [NumHbmPorts-1:0][255:0] hbm_wdata_o,
  output logic [NumHbmPorts-1:0][31:0] hbm_wstrb_o,
  output logic [NumHbmPorts-1:0] hbm_wlast_o,
  output logic [NumHbmPorts-1:0] hbm_wvalid_o,
  input logic [NumHbmPorts-1:0] hbm_wready_i,
  input logic [NumHbmPorts-1:0][5:0] hbm_bid_i,
  input logic [NumHbmPorts-1:0][1:0] hbm_bresp_i,
  input logic [NumHbmPorts-1:0] hbm_bvalid_i,
  output logic [NumHbmPorts-1:0] hbm_bready_o,
  output logic [NumHbmPorts-1:0][33:0] hbm_araddr_o,
  output logic [NumHbmPorts-1:0][1:0] hbm_arburst_o,
  output logic [NumHbmPorts-1:0][5:0] hbm_arid_o,
  output logic [NumHbmPorts-1:0][3:0] hbm_arlen_o,
  output logic [NumHbmPorts-1:0][2:0] hbm_arsize_o,
  output logic [NumHbmPorts-1:0] hbm_arvalid_o,
  input logic [NumHbmPorts-1:0] hbm_arready_i,
  input logic [NumHbmPorts-1:0][255:0] hbm_rdata_i,
  input logic [NumHbmPorts-1:0][5:0] hbm_rid_i,
  input logic [NumHbmPorts-1:0][1:0] hbm_rresp_i,
  input logic [NumHbmPorts-1:0] hbm_rlast_i,
  input logic [NumHbmPorts-1:0] hbm_rvalid_i,
  output logic [NumHbmPorts-1:0] hbm_rready_o,
  output logic fatal_error_o
);
  localparam int unsigned ADDR_OFFSET_BITS = $clog2(WidthInterface / 8);
  localparam int unsigned BEATS_PER_WORD = WidthInterface / 256;
  localparam int unsigned WRITE_SLOTS = NumHbmPorts;

  typedef struct packed {
    logic valid;
    logic issued;
    logic complete;
    logic client;
    logic error;
    logic [33:0] address;
    logic [WidthInterface-1:0] data;
  } request_t;

  typedef struct packed {
    logic active;
    logic address_sent;
    logic data_sent;
    int unsigned slot;
    int unsigned beat;
  } port_state_t;

  request_t read_q[MaxReadsInFlight];
  request_t read_d[MaxReadsInFlight];
  request_t write_q[WRITE_SLOTS];
  request_t write_d[WRITE_SLOTS];
  port_state_t read_port_q[NumHbmPorts];
  port_state_t read_port_d[NumHbmPorts];
  port_state_t write_port_q[NumHbmPorts];
  port_state_t write_port_d[NumHbmPorts];
  int unsigned read_head_q, read_head_d;
  int unsigned read_tail_q, read_tail_d;
  int unsigned read_count_q, read_count_d;
  int unsigned write_head_q, write_head_d;
  int unsigned write_tail_q, write_tail_d;
  int unsigned write_count_q, write_count_d;
  logic fatal_q, fatal_d;

  // A port uses ID zero until its current AXI transaction completes. Client
  // storage survives port reuse, so response backpressure cannot overwrite data.
  always_comb begin
    for (int i = 0; i < MaxReadsInFlight; i++) begin
      read_d[i] = read_q[i];
    end
    for (int i = 0; i < WRITE_SLOTS; i++) begin
      write_d[i] = write_q[i];
    end
    for (int p = 0; p < NumHbmPorts; p++) begin
      read_port_d[p]  = read_port_q[p];
      write_port_d[p] = write_port_q[p];
    end
    read_head_d = read_head_q;
    read_tail_d = read_tail_q;
    read_count_d = read_count_q;
    write_head_d = write_head_q;
    write_tail_d = write_tail_q;
    write_count_d = write_count_q;
    fatal_d = fatal_q;
    fatal_error_o = fatal_q;

    mu_wready_o = rst_ni && !fatal_q && write_count_q < WRITE_SLOTS && !tlc_wvalid_i;
    tlc_wready_o = rst_ni && !fatal_q && write_count_q < WRITE_SLOTS;
    mu_arready_o = rst_ni && !fatal_q && read_count_q < MaxReadsInFlight && !tlc_arvalid_i;
    tlc_arready_o = rst_ni && !fatal_q && read_count_q < MaxReadsInFlight;
    mu_bvalid_o = rst_ni && write_count_q != 0 && write_q[write_head_q].complete &&
                  !write_q[write_head_q].client;
    tlc_bvalid_o = rst_ni && write_count_q != 0 && write_q[write_head_q].complete &&
                   write_q[write_head_q].client;
    mu_berror_o = mu_bvalid_o && write_q[write_head_q].error;
    tlc_berror_o = tlc_bvalid_o && write_q[write_head_q].error;
    mu_rvalid_o = rst_ni && read_count_q != 0 && read_q[read_head_q].complete &&
                  !read_q[read_head_q].client;
    tlc_rvalid_o = rst_ni && read_count_q != 0 && read_q[read_head_q].complete &&
                   read_q[read_head_q].client;
    mu_rdata_o = mu_rvalid_o ? read_q[read_head_q].data : '0;
    tlc_rdata_o = tlc_rvalid_o ? read_q[read_head_q].data : '0;
    mu_rerror_o = mu_rvalid_o && read_q[read_head_q].error;
    tlc_rerror_o = tlc_rvalid_o && read_q[read_head_q].error;

    hbm_awaddr_o = '0;
    hbm_awburst_o = '0;
    hbm_awid_o = '0;
    hbm_awlen_o = '0;
    hbm_awsize_o = '0;
    hbm_awvalid_o = '0;
    hbm_wdata_o = '0;
    hbm_wstrb_o = '1;
    hbm_wlast_o = '0;
    hbm_wvalid_o = '0;
    hbm_bready_o = '0;
    hbm_araddr_o = '0;
    hbm_arburst_o = '0;
    hbm_arid_o = '0;
    hbm_arlen_o = '0;
    hbm_arsize_o = '0;
    hbm_arvalid_o = '0;
    hbm_rready_o = '0;

    if ((mu_rvalid_o && mu_rready_i) || (tlc_rvalid_o && tlc_rready_i)) begin
      read_d[read_head_q] = '0;
      read_head_d = (read_head_q + 1) % MaxReadsInFlight;
      read_count_d = read_count_d - 1;
    end
    if ((mu_bvalid_o && mu_bready_i) || (tlc_bvalid_o && tlc_bready_i)) begin
      write_d[write_head_q] = '0;
      write_head_d = (write_head_q + 1) % WRITE_SLOTS;
      write_count_d = write_count_d - 1;
    end
    if ((mu_arvalid_i && mu_arready_o) || (tlc_arvalid_i && tlc_arready_o)) begin
      read_d[read_tail_q] = '0;
      read_d[read_tail_q].valid = 1'b1;
      read_d[read_tail_q].client = tlc_arvalid_i;
      read_d[read_tail_q].address = {
        (tlc_arvalid_i ? tlc_araddr_i : mu_araddr_i), {ADDR_OFFSET_BITS{1'b0}}
      };
      read_tail_d = (read_tail_q + 1) % MaxReadsInFlight;
      read_count_d = read_count_d + 1;
    end
    if ((mu_wvalid_i && mu_wready_o) || (tlc_wvalid_i && tlc_wready_o)) begin
      write_d[write_tail_q] = '0;
      write_d[write_tail_q].valid = 1'b1;
      write_d[write_tail_q].client = tlc_wvalid_i;
      write_d[write_tail_q].address = {
        (tlc_wvalid_i ? tlc_waddr_i : mu_waddr_i), {ADDR_OFFSET_BITS{1'b0}}
      };
      write_d[write_tail_q].data = tlc_wvalid_i ? tlc_wdata_i : mu_wdata_i;
      write_tail_d = (write_tail_q + 1) % WRITE_SLOTS;
      write_count_d = write_count_d + 1;
    end

    for (int p = 0; p < NumHbmPorts; p++) begin
      hbm_awburst_o[p] = 2'b01;
      hbm_awsize_o[p]  = 3'd5;
      hbm_arburst_o[p] = 2'b01;
      hbm_arsize_o[p]  = 3'd5;
      // Keep response channels receptive even when idle to detect unsolicited
      // responses. All active transactions have already reserved full storage.
      hbm_rready_o[p]  = rst_ni;
      hbm_bready_o[p]  = rst_ni;
      if (read_port_q[p].active) begin
        hbm_araddr_o[p]  = read_q[read_port_q[p].slot].address;
        hbm_arlen_o[p]   = 4'(BEATS_PER_WORD - 1);
        hbm_arvalid_o[p] = rst_ni && !read_port_q[p].address_sent;
        if (hbm_arvalid_o[p] && hbm_arready_i[p]) begin
          read_port_d[p].address_sent = 1'b1;
        end
      end
      if (write_port_q[p].active) begin
        hbm_awaddr_o[p]  = write_q[write_port_q[p].slot].address;
        hbm_awlen_o[p]   = 4'(BEATS_PER_WORD - 1);
        hbm_awvalid_o[p] = rst_ni && !write_port_q[p].address_sent;
        hbm_wvalid_o[p]  = rst_ni && !write_port_q[p].data_sent;
        hbm_wdata_o[p]   = write_q[write_port_q[p].slot].data[write_port_q[p].beat*256+:256];
        hbm_wlast_o[p]   = write_port_q[p].beat == BEATS_PER_WORD - 1;
        if (hbm_awvalid_o[p] && hbm_awready_i[p]) begin
          write_port_d[p].address_sent = 1'b1;
        end
        if (hbm_wvalid_o[p] && hbm_wready_i[p]) begin
          if (hbm_wlast_o[p]) begin
            write_port_d[p].data_sent = 1'b1;
          end else begin
            write_port_d[p].beat = write_port_q[p].beat + 1;
          end
        end
      end
      if (hbm_rvalid_i[p] && hbm_rready_o[p]) begin
        if (!read_port_q[p].active || !read_port_d[p].address_sent || hbm_rid_i[p] != 6'd0) begin
          fatal_d = 1'b1;
        end else begin
          read_d[read_port_q[p].slot].data[read_port_q[p].beat*256+:256] = hbm_rdata_i[p];
          read_d[read_port_q[p].slot].error = read_q[read_port_q[p].slot].error ||
                                             hbm_rresp_i[p] != 2'b00;
          if (hbm_rlast_i[p] != (read_port_q[p].beat == BEATS_PER_WORD - 1)) begin
            fatal_d = 1'b1;
            read_d[read_port_q[p].slot].error = 1'b1;
          end
          if (read_port_q[p].beat == BEATS_PER_WORD - 1) begin
            read_d[read_port_q[p].slot].complete = 1'b1;
            read_port_d[p].active = 1'b0;
          end else begin
            read_port_d[p].beat = read_port_q[p].beat + 1;
          end
        end
      end
      if (hbm_bvalid_i[p] && hbm_bready_o[p]) begin
        if (!write_port_q[p].active || !write_port_d[p].address_sent ||
            !write_port_d[p].data_sent || hbm_bid_i[p] != 6'd0) begin
          fatal_d = 1'b1;
        end else begin
          write_d[write_port_q[p].slot].error = hbm_bresp_i[p] != 2'b00;
          write_d[write_port_q[p].slot].complete = 1'b1;
          write_port_d[p].active = 1'b0;
        end
      end
    end

    // Select the oldest TLC request first, then the oldest MU request. A port
    // releases on AXI completion; FIFO heads enforce client response ordering.
    for (int p = 0; p < NumHbmPorts; p++) begin
      for (int priority_index = 0; priority_index < 2; priority_index++) begin
        if (rst_ni && !fatal_d && !read_port_q[p].active) begin
          for (int offset = 0; offset < MaxReadsInFlight; offset++) begin
            if (!read_port_d[p].active &&
                read_q[(read_head_q + offset) % MaxReadsInFlight].valid &&
                !read_q[(read_head_q + offset) % MaxReadsInFlight].issued &&
                read_q[(read_head_q + offset) % MaxReadsInFlight].client ==
                    (priority_index == 0) &&
                ((read_q[(read_head_q + offset) % MaxReadsInFlight].address >>
                  ADDR_OFFSET_BITS) % 34'(NumHbmPorts)) == 34'(p)) begin
              read_port_d[p] = '0;
              read_port_d[p].active = 1'b1;
              read_port_d[p].slot = (read_head_q + offset) % MaxReadsInFlight;
              read_d[(read_head_q+offset)%MaxReadsInFlight].issued = 1'b1;
            end
          end
        end
        if (rst_ni && !fatal_d && !write_port_q[p].active) begin
          for (int offset = 0; offset < WRITE_SLOTS; offset++) begin
            if (!write_port_d[p].active &&
                write_q[(write_head_q + offset) % WRITE_SLOTS].valid &&
                !write_q[(write_head_q + offset) % WRITE_SLOTS].issued &&
                write_q[(write_head_q + offset) % WRITE_SLOTS].client ==
                    (priority_index == 0) &&
                ((write_q[(write_head_q + offset) % WRITE_SLOTS].address >>
                  ADDR_OFFSET_BITS) % 34'(NumHbmPorts)) == 34'(p)) begin
              write_port_d[p] = '0;
              write_port_d[p].active = 1'b1;
              write_port_d[p].slot = (write_head_q + offset) % WRITE_SLOTS;
              write_d[(write_head_q+offset)%WRITE_SLOTS].issued = 1'b1;
            end
          end
        end
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      read_head_q <= 0;
      read_tail_q <= 0;
      read_count_q <= 0;
      write_head_q <= 0;
      write_tail_q <= 0;
      write_count_q <= 0;
      fatal_q <= 1'b0;
      for (int i = 0; i < MaxReadsInFlight; i++) begin
        read_q[i] <= '0;
      end
      for (int i = 0; i < WRITE_SLOTS; i++) begin
        write_q[i] <= '0;
      end
      for (int p = 0; p < NumHbmPorts; p++) begin
        read_port_q[p]  <= '0;
        write_port_q[p] <= '0;
      end
    end else begin
      read_head_q <= read_head_d;
      read_tail_q <= read_tail_d;
      read_count_q <= read_count_d;
      write_head_q <= write_head_d;
      write_tail_q <= write_tail_d;
      write_count_q <= write_count_d;
      fatal_q <= fatal_d;
      for (int i = 0; i < MaxReadsInFlight; i++) begin
        read_q[i] <= read_d[i];
      end
      for (int i = 0; i < WRITE_SLOTS; i++) begin
        write_q[i] <= write_d[i];
      end
      for (int p = 0; p < NumHbmPorts; p++) begin
        read_port_q[p]  <= read_port_d[p];
        write_port_q[p] <= write_port_d[p];
      end
    end
  end

  initial begin
    if (NumHbmPorts < 1 || NumHbmPorts > 32 || MaxReadsInFlight < 1 ||
        MaxReadsInFlight > 128 ||
        !(WidthInterface == 256 || WidthInterface == 512 || WidthInterface == 1024)) begin
      $fatal(1, "Unsupported HBM controller parameters");
    end
  end

  for (genvar p = 0; p < NumHbmPorts; p++) begin : gen_axi_assertions
    ArStable_A :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        hbm_arvalid_o[p] && !hbm_arready_i[p] |=> hbm_arvalid_o[p] &&
        $stable(
      {hbm_araddr_o[p], hbm_arlen_o[p], hbm_arid_o[p]}
    ));
    AwStable_A :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        hbm_awvalid_o[p] && !hbm_awready_i[p] |=> hbm_awvalid_o[p] &&
        $stable(
      {hbm_awaddr_o[p], hbm_awlen_o[p], hbm_awid_o[p]}
    ));
    WStable_A :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        hbm_wvalid_o[p] && !hbm_wready_i[p] |=> hbm_wvalid_o[p] &&
        $stable(
      {hbm_wdata_o[p], hbm_wstrb_o[p], hbm_wlast_o[p]}
    ));
  end
  MuReadStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      mu_rvalid_o && !mu_rready_i |=> mu_rvalid_o && $stable(
    {mu_rdata_o, mu_rerror_o}
  ));
  TlcReadStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      tlc_rvalid_o && !tlc_rready_i |=> tlc_rvalid_o && $stable(
    {tlc_rdata_o, tlc_rerror_o}
  ));
  MuWriteStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      mu_bvalid_o && !mu_bready_i |=> mu_bvalid_o && $stable(
    mu_berror_o
  ));
  TlcWriteStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      tlc_bvalid_o && !tlc_bready_i |=> tlc_bvalid_o && $stable(
    tlc_berror_o
  ));
  ReadCapacity_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) read_count_q <= MaxReadsInFlight);
  WriteCapacity_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) write_count_q <= WRITE_SLOTS);
endmodule
