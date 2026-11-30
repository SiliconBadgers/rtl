// Raw-byte TRANSFER engine. All ports use clk_i and coordinated, synchronous reset release.
module memory_unit #(
  parameter int unsigned HbmAddressWidth = 34,
  parameter int unsigned SramAddressWidth = 32,
  parameter int unsigned TransferLengthWidth = 32,
  parameter int unsigned CounterWidth = 8,
  // Integration sets this to the system-wide record width, including other command kinds.
  parameter int unsigned CommandWidth =
      32 * ((2 + 2 * CounterWidth + 1 + HbmAddressWidth + SramAddressWidth +
             TransferLengthWidth + 31) / 32),
  parameter int unsigned HbmDataWidth = 512,
  parameter logic [HbmAddressWidth:0] HbmCapacityBytes = {1'b1, {HbmAddressWidth{1'b0}}},
  localparam int unsigned HBM_WORD_BYTES = HbmDataWidth / 8,
  localparam int unsigned HBM_OFFSET_BITS = $clog2(HBM_WORD_BYTES),
  localparam int unsigned HBM_WORD_ADDR_WIDTH = HbmAddressWidth - HBM_OFFSET_BITS
) (
  input logic clk_i,
  input logic rst_ni,
  input logic cmd_valid_i,
  output logic cmd_ready_o,
  // Complete little-endian record; TLC resolves its wait targets before dispatch.
  input logic [CommandWidth-1:0] cmd_i,
  output logic [1:0] scoreboard_increment_o,
  output logic busy_o,
  output logic fault_o,
  output logic mu_wvalid_o,
  output logic [HBM_WORD_ADDR_WIDTH-1:0] mu_waddr_o,
  output logic [HbmDataWidth-1:0] mu_wdata_o,
  input logic mu_wready_i,
  input logic mu_bvalid_i,
  input logic mu_berror_i,
  output logic mu_bready_o,
  output logic mu_arvalid_o,
  output logic [HBM_WORD_ADDR_WIDTH-1:0] mu_araddr_o,
  input logic mu_arready_i,
  input logic mu_rvalid_i,
  input logic [HbmDataWidth-1:0] mu_rdata_i,
  input logic mu_rerror_i,
  output logic mu_rready_o,
  output logic mm_req_valid_o,
  input logic mm_req_ready_i,
  output logic mm_req_is_write_o,
  output logic [31:0] mm_req_addr_o,
  output logic [4095:0] mm_req_wdata_o,
  input logic [4095:0] mm_rsp_rdata_i
);
  localparam int unsigned SRAM_ROW_BYTES = 512;
  localparam int unsigned SRAM_OFFSET_BITS = $clog2(SRAM_ROW_BYTES);
  localparam int unsigned SRAM_CAPACITY_BYTES = 8 * 1024 * 1024;
  localparam int unsigned ROW_BITS = 8 * SRAM_ROW_BYTES;
  localparam int unsigned RANGE_WIDTH =
      ((HbmAddressWidth > SramAddressWidth ? HbmAddressWidth : SramAddressWidth) >
       TransferLengthWidth ?
       (HbmAddressWidth > SramAddressWidth ? HbmAddressWidth : SramAddressWidth) :
       TransferLengthWidth) + 1;
  localparam int unsigned REMAINING_WIDTH = TransferLengthWidth + 1;
  localparam int unsigned COMMAND_HEADER_BITS = 2 + 2 * CounterWidth;
  localparam int unsigned DIRECTION_LSB = COMMAND_HEADER_BITS;
  localparam int unsigned HBM_ADDRESS_LSB = DIRECTION_LSB + 1;
  localparam int unsigned SRAM_ADDRESS_LSB = HBM_ADDRESS_LSB + HbmAddressWidth;
  localparam int unsigned LENGTH_LSB = SRAM_ADDRESS_LSB + SramAddressWidth;
  localparam int unsigned TRANSFER_COMMAND_BITS = LENGTH_LSB + TransferLengthWidth;
  localparam logic [1:0] KIND_TRANSFER = 2'b00;

  typedef enum logic [4:0] {
    Idle,
    LoadPrepare,
    LoadPreserveWait,
    LoadSource,
    LoadSourceWait,
    LoadCopy,
    LoadWrite,
    LoadWriteWait,
    StorePrepare,
    StorePreserveWait,
    StoreSource,
    StoreSourceWait,
    StoreCopy,
    StoreWrite,
    StoreWriteWait,
    FaultDrain
  } transfer_state_e;

  transfer_state_e state_q;
  logic fault_q;
  logic first_published_q;
  logic short_transfer_q;
  logic [HbmAddressWidth-1:0] hbm_cursor_q;
  logic [SramAddressWidth-1:0] sram_cursor_q;
  logic [REMAINING_WIDTH-1:0] remaining_q;
  logic [9:0] destination_remaining_q;
  logic [SramAddressWidth-1:0] destination_row_q;
  logic [HBM_WORD_ADDR_WIDTH-1:0] destination_word_q;

  // A source granule can span destination granules. Its tag prevents rereading it.
  logic source_valid_q;
  logic [HBM_WORD_ADDR_WIDTH-1:0] source_word_q;
  logic [SramAddressWidth-1:0] source_row_q;
  logic [ROW_BITS-1:0] source_buffer_q;
  logic [ROW_BITS-1:0] merge_buffer_q;

  // Requests have independent ownership so a fault cannot withdraw stalled valid.
  logic hbm_arvalid_q;
  logic [HBM_WORD_ADDR_WIDTH-1:0] hbm_araddr_q;
  logic hbm_wvalid_q;
  logic [HBM_WORD_ADDR_WIDTH-1:0] hbm_waddr_q;
  logic [HbmDataWidth-1:0] hbm_wdata_q;
  logic hbm_read_pending_q;
  logic hbm_write_pending_q;
  logic hbm_read_source_q;
  logic sram_valid_q;
  logic sram_write_q;
  logic [31:0] sram_address_q;
  logic [ROW_BITS-1:0] sram_wdata_q;
  logic sram_pending_q;
  logic sram_pending_write_q;
  logic sram_read_source_q;

  logic hbm_read_accept;
  logic hbm_write_accept;
  logic hbm_read_expected;
  logic hbm_write_expected;
  logic hbm_read_complete;
  logic hbm_write_complete;
  logic sram_accept;
  logic protocol_fault;
  logic transaction_fault;
  logic fault_now;
  logic drain_empty;
  logic command_encoding_valid;
  logic command_in_range;
  logic cmd_direction;
  logic [HbmAddressWidth-1:0] cmd_hbm_address;
  logic [SramAddressWidth-1:0] cmd_sram_address;
  logic [TransferLengthWidth-1:0] cmd_length_bytes;
  logic [RANGE_WIDTH-1:0] command_hbm_end;
  logic [RANGE_WIDTH-1:0] command_sram_end;
  logic [SramAddressWidth-1:0] sram_row_address;
  logic [HBM_WORD_ADDR_WIDTH-1:0] hbm_word_address;
  int unsigned hbm_offset;
  int unsigned sram_offset;
  int unsigned destination_bytes;
  int unsigned copy_bytes;

  // The header occupies the low bits; unused payload and word-rounding bits are zero.
  assign cmd_direction = cmd_i[DIRECTION_LSB];
  assign cmd_hbm_address = cmd_i[HBM_ADDRESS_LSB+:HbmAddressWidth];
  assign cmd_sram_address = cmd_i[SRAM_ADDRESS_LSB+:SramAddressWidth];
  assign cmd_length_bytes = cmd_i[LENGTH_LSB+:TransferLengthWidth];
  assign command_encoding_valid = (cmd_i[1:0] == KIND_TRANSFER) &&
      ((cmd_i >> TRANSFER_COMMAND_BITS) == '0);
  assign command_hbm_end = RANGE_WIDTH'(cmd_hbm_address) + RANGE_WIDTH'(cmd_length_bytes);
  assign command_sram_end = RANGE_WIDTH'(cmd_sram_address) + RANGE_WIDTH'(cmd_length_bytes);
  assign command_in_range = (cmd_length_bytes != '0) &&
      (command_hbm_end <= RANGE_WIDTH'(HbmCapacityBytes)) &&
      (command_sram_end <= RANGE_WIDTH'(SRAM_CAPACITY_BYTES));
  assign hbm_word_address = hbm_cursor_q[HbmAddressWidth-1:HBM_OFFSET_BITS];
  assign sram_row_address = (sram_cursor_q >> SRAM_OFFSET_BITS) << SRAM_OFFSET_BITS;
  assign hbm_offset = int'(hbm_cursor_q[HBM_OFFSET_BITS-1:0]);
  assign sram_offset = int'(sram_cursor_q[SRAM_OFFSET_BITS-1:0]);

  always_comb begin
    if (state_q == LoadPrepare) begin
      destination_bytes = SRAM_ROW_BYTES - sram_offset;
    end else begin
      destination_bytes = HBM_WORD_BYTES - hbm_offset;
    end
    if (RANGE_WIDTH'(remaining_q) < RANGE_WIDTH'(destination_bytes)) begin
      destination_bytes = int'(remaining_q);
    end
    if (state_q == LoadCopy) begin
      copy_bytes = HBM_WORD_BYTES - hbm_offset;
    end else begin
      copy_bytes = SRAM_ROW_BYTES - sram_offset;
    end
    if (copy_bytes > int'(destination_remaining_q)) begin
      copy_bytes = int'(destination_remaining_q);
    end
  end

  assign cmd_ready_o = rst_ni && (state_q == Idle) && !fault_q && !fault_now;
  assign busy_o = rst_ni && (state_q != Idle);
  assign fault_o = fault_q;
  assign mu_arvalid_o = rst_ni && hbm_arvalid_q;
  assign mu_araddr_o = hbm_araddr_q;
  assign mu_wvalid_o = rst_ni && hbm_wvalid_q;
  assign mu_waddr_o = hbm_waddr_q;
  assign mu_wdata_o = hbm_wdata_q;
  assign mm_req_valid_o = rst_ni && sram_valid_q;
  assign mm_req_is_write_o = sram_write_q;
  assign mm_req_addr_o = sram_address_q;
  assign mm_req_wdata_o = sram_wdata_q;

  assign hbm_read_accept = mu_arvalid_o && mu_arready_i;
  assign hbm_write_accept = mu_wvalid_o && mu_wready_i;
  assign sram_accept = mm_req_valid_o && mm_req_ready_i;
  // Response-ready includes a combinational request-ready path for same-edge replies.
  assign hbm_read_expected = hbm_read_pending_q || hbm_read_accept;
  assign hbm_write_expected = hbm_write_pending_q || hbm_write_accept;
  assign mu_rready_o = rst_ni && hbm_read_expected;
  assign mu_bready_o = rst_ni && hbm_write_expected;
  assign hbm_read_complete = mu_rvalid_i && mu_rready_o;
  assign hbm_write_complete = mu_bvalid_i && mu_bready_o;
  assign protocol_fault = (mu_rvalid_i && !hbm_read_expected) ||
      (mu_bvalid_i && !hbm_write_expected);
  assign transaction_fault = (hbm_read_complete && mu_rerror_i) ||
      (hbm_write_complete && mu_berror_i);
  assign fault_now = protocol_fault || transaction_fault;
  assign drain_empty = !(hbm_arvalid_q || hbm_wvalid_q || hbm_read_pending_q ||
                         hbm_write_pending_q || sram_valid_q || sram_pending_q);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= Idle;
      fault_q <= 1'b0;
      first_published_q <= 1'b0;
      short_transfer_q <= 1'b0;
      scoreboard_increment_o <= 2'b00;
      hbm_cursor_q <= '0;
      sram_cursor_q <= '0;
      remaining_q <= '0;
      destination_remaining_q <= '0;
      destination_row_q <= '0;
      destination_word_q <= '0;
      source_valid_q <= 1'b0;
      source_word_q <= '0;
      source_row_q <= '0;
      hbm_arvalid_q <= 1'b0;
      hbm_araddr_q <= '0;
      hbm_wvalid_q <= 1'b0;
      hbm_waddr_q <= '0;
      hbm_wdata_q <= '0;
      hbm_read_pending_q <= 1'b0;
      hbm_write_pending_q <= 1'b0;
      hbm_read_source_q <= 1'b0;
      sram_valid_q <= 1'b0;
      sram_write_q <= 1'b0;
      sram_address_q <= '0;
      sram_wdata_q <= '0;
      sram_pending_q <= 1'b0;
      sram_pending_write_q <= 1'b0;
      sram_read_source_q <= 1'b0;
    end else begin
      scoreboard_increment_o <= 2'b00;
      hbm_read_pending_q <= hbm_read_expected && !hbm_read_complete;
      hbm_write_pending_q <= hbm_write_expected && !hbm_write_complete;
      sram_pending_q <= sram_accept;
      if (hbm_read_accept) begin
        hbm_arvalid_q <= 1'b0;
      end
      if (hbm_write_accept) begin
        hbm_wvalid_q <= 1'b0;
      end
      if (sram_accept) begin
        sram_valid_q <= 1'b0;
        sram_pending_write_q <= sram_write_q;
      end

      // Scheduled SRAM returns are captured even while a fault drains other work.
      if (sram_pending_q && !sram_pending_write_q) begin
        if (sram_read_source_q) begin
          source_buffer_q <= mm_rsp_rdata_i;
        end else begin
          merge_buffer_q <= mm_rsp_rdata_i;
        end
      end
      if (hbm_read_complete && !mu_rerror_i) begin
        if (hbm_read_source_q) begin
          source_buffer_q <= ROW_BITS'(mu_rdata_i);
        end else begin
          merge_buffer_q <= ROW_BITS'(mu_rdata_i);
        end
      end

      if (fault_q || fault_now) begin
        fault_q <= 1'b1;
        if (drain_empty) begin
          state_q <= Idle;
        end else begin
          state_q <= FaultDrain;
        end
      end else begin
        case (state_q)
          Idle: begin
            if (cmd_valid_i && cmd_ready_o) begin
              if (!command_encoding_valid || !command_in_range) begin
                fault_q <= 1'b1;
              end else begin
                hbm_cursor_q <= cmd_hbm_address;
                sram_cursor_q <= cmd_sram_address;
                remaining_q <= REMAINING_WIDTH'(cmd_length_bytes);
                short_transfer_q <= RANGE_WIDTH'(cmd_length_bytes) < RANGE_WIDTH'(SRAM_ROW_BYTES);
                first_published_q <= 1'b0;
                source_valid_q <= 1'b0;
                if (cmd_direction) begin
                  state_q <= StorePrepare;
                end else begin
                  state_q <= LoadPrepare;
                end
              end
            end
          end
          LoadPrepare: begin
            destination_remaining_q <= 10'(destination_bytes);
            destination_row_q <= sram_row_address;
            if (destination_bytes == SRAM_ROW_BYTES) begin
              merge_buffer_q <= '0;
              state_q <= LoadSource;
            end else begin
              sram_valid_q <= 1'b1;
              sram_write_q <= 1'b0;
              sram_address_q <= 32'(sram_row_address);
              sram_read_source_q <= 1'b0;
              state_q <= LoadPreserveWait;
            end
          end
          LoadPreserveWait: begin
            if (sram_pending_q) begin
              state_q <= LoadSource;
            end
          end
          LoadSource: begin
            if (source_valid_q && (source_word_q == hbm_word_address)) begin
              state_q <= LoadCopy;
            end else begin
              hbm_arvalid_q <= 1'b1;
              hbm_araddr_q <= hbm_word_address;
              hbm_read_source_q <= 1'b1;
              source_word_q <= hbm_word_address;
              state_q <= LoadSourceWait;
            end
          end
          LoadSourceWait: begin
            if (hbm_read_complete) begin
              source_valid_q <= 1'b1;
              state_q <= LoadCopy;
            end
          end
          LoadCopy: begin
            for (int unsigned i = 0; i < SRAM_ROW_BYTES; i++) begin
              if ((i >= sram_offset) && (i < sram_offset + copy_bytes)) begin
                merge_buffer_q[8*i+:8] <= source_buffer_q[8*(hbm_offset+i-sram_offset)+:8];
              end
            end
            hbm_cursor_q <= hbm_cursor_q + HbmAddressWidth'(copy_bytes);
            sram_cursor_q <= sram_cursor_q + SramAddressWidth'(copy_bytes);
            remaining_q <= remaining_q - REMAINING_WIDTH'(copy_bytes);
            destination_remaining_q <= destination_remaining_q - 10'(copy_bytes);
            if (int'(destination_remaining_q) == copy_bytes) begin
              state_q <= LoadWrite;
            end else begin
              state_q <= LoadSource;
            end
          end
          LoadWrite: begin
            sram_valid_q <= 1'b1;
            sram_write_q <= 1'b1;
            sram_address_q <= 32'(destination_row_q);
            sram_wdata_q <= merge_buffer_q;
            state_q <= LoadWriteWait;
          end
          LoadWriteWait: begin
            if (sram_pending_q) begin
              if (remaining_q == '0) begin
                scoreboard_increment_o <= first_published_q ? 2'b01 : 2'b10;
                first_published_q <= 1'b1;
                state_q <= Idle;
              end else begin
                if (!first_published_q && !short_transfer_q) begin
                  scoreboard_increment_o <= 2'b01;
                  first_published_q <= 1'b1;
                end
                state_q <= LoadPrepare;
              end
            end
          end
          StorePrepare: begin
            destination_remaining_q <= 10'(destination_bytes);
            destination_word_q <= hbm_word_address;
            if (destination_bytes == HBM_WORD_BYTES) begin
              merge_buffer_q <= '0;
              state_q <= StoreSource;
            end else begin
              hbm_arvalid_q <= 1'b1;
              hbm_araddr_q <= hbm_word_address;
              hbm_read_source_q <= 1'b0;
              state_q <= StorePreserveWait;
            end
          end
          StorePreserveWait: begin
            if (hbm_read_complete) begin
              state_q <= StoreSource;
            end
          end
          StoreSource: begin
            if (source_valid_q && (source_row_q == sram_row_address)) begin
              state_q <= StoreCopy;
            end else begin
              sram_valid_q <= 1'b1;
              sram_write_q <= 1'b0;
              sram_address_q <= 32'(sram_row_address);
              sram_read_source_q <= 1'b1;
              source_row_q <= sram_row_address;
              state_q <= StoreSourceWait;
            end
          end
          StoreSourceWait: begin
            if (sram_pending_q) begin
              source_valid_q <= 1'b1;
              if (!first_published_q &&
                  (!short_transfer_q ||
                   (RANGE_WIDTH'(remaining_q) <= RANGE_WIDTH'(SRAM_ROW_BYTES-sram_offset)))) begin
                scoreboard_increment_o <= 2'b01;
                first_published_q <= 1'b1;
              end
              state_q <= StoreCopy;
            end
          end
          StoreCopy: begin
            for (int unsigned i = 0; i < HBM_WORD_BYTES; i++) begin
              if ((i >= hbm_offset) && (i < hbm_offset + copy_bytes)) begin
                merge_buffer_q[8*i+:8] <= source_buffer_q[8*(sram_offset+i-hbm_offset)+:8];
              end
            end
            hbm_cursor_q <= hbm_cursor_q + HbmAddressWidth'(copy_bytes);
            sram_cursor_q <= sram_cursor_q + SramAddressWidth'(copy_bytes);
            remaining_q <= remaining_q - REMAINING_WIDTH'(copy_bytes);
            destination_remaining_q <= destination_remaining_q - 10'(copy_bytes);
            if (int'(destination_remaining_q) == copy_bytes) begin
              state_q <= StoreWrite;
            end else begin
              state_q <= StoreSource;
            end
          end
          StoreWrite: begin
            hbm_wvalid_q <= 1'b1;
            hbm_waddr_q <= destination_word_q;
            hbm_wdata_q <= merge_buffer_q[HbmDataWidth-1:0];
            state_q <= StoreWriteWait;
          end
          StoreWriteWait: begin
            if (hbm_write_complete) begin
              if (remaining_q == '0) begin
                scoreboard_increment_o <= first_published_q ? 2'b01 : 2'b10;
                first_published_q <= 1'b1;
                state_q <= Idle;
              end else begin
                state_q <= StorePrepare;
              end
            end
          end
          default: begin
            fault_q <= 1'b1;
            state_q <= FaultDrain;
          end
        endcase
      end
    end
  end

  initial begin : check_parameters
    if ((CommandWidth < TRANSFER_COMMAND_BITS) || (CommandWidth % 32 != 0)) begin
      $fatal(1, "CommandWidth must fit the TRANSFER record and contain whole 32-bit words");
    end
    if (!((HbmDataWidth == 256) || (HbmDataWidth == 512) || (HbmDataWidth == 1024))) begin
      $fatal(1, "HbmDataWidth must be 256, 512, or 1024 bits");
    end
    if ((HbmAddressWidth <= HBM_OFFSET_BITS) || (SramAddressWidth < 23) ||
        (SramAddressWidth > 32) || (TransferLengthWidth < 1) || (CounterWidth < 2)) begin
      $fatal(1, "Unsupported memory-unit address, length, or counter width");
    end
    // Whole accessible words guarantee preservation reads stay within ordinary memory.
    if ((HbmCapacityBytes == '0) ||
        (HbmCapacityBytes > {1'b1, {HbmAddressWidth{1'b0}}}) ||
        ((HbmCapacityBytes & (HbmAddressWidth+1)'(HBM_WORD_BYTES - 1)) != '0)) begin
      $fatal(1, "HbmCapacityBytes must contain whole words within the HBM address space");
    end
  end

  HbmReadStable_A :
  assert property (
    @(posedge clk_i) disable iff (!rst_ni)
    mu_arvalid_o && !mu_arready_i |=> mu_arvalid_o && $stable(
    mu_araddr_o
  ))
  else begin
    $fatal(1, "HBM read request changed while stalled");
  end
  HbmWriteStable_A :
  assert property (
    @(posedge clk_i) disable iff (!rst_ni)
    mu_wvalid_o && !mu_wready_i |=> mu_wvalid_o && $stable(
    {mu_waddr_o, mu_wdata_o}
  ))
  else begin
    $fatal(1, "HBM write request changed while stalled");
  end
  SramRequestStable_A :
  assert property (
    @(posedge clk_i) disable iff (!rst_ni)
    mm_req_valid_o && !mm_req_ready_i
    |=> mm_req_valid_o && $stable(
    {mm_req_addr_o, mm_req_is_write_o, mm_req_wdata_o}
  ))
  else begin
    $fatal(1, "SRAM request changed while stalled");
  end
  HbmSingleOutstanding_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) $onehot0(
    {hbm_arvalid_q, hbm_wvalid_q, hbm_read_pending_q, hbm_write_pending_q}
  ))
  else begin
    $fatal(1, "More than one HBM request is owned");
  end
  SramSingleOutstanding_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) !(sram_valid_q && sram_pending_q))
  else begin
    $fatal(1, "More than one SRAM request is owned");
  end
  IncrementEncoding_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) scoreboard_increment_o != 2'b11)
  else begin
    $fatal(1, "Reserved scoreboard increment");
  end
  FaultSticky_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) fault_o |=> fault_o)
  else begin
    $fatal(1, "Fault cleared without reset");
  end
endmodule
