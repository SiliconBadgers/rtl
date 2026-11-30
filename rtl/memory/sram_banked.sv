// Logical rows use 32 independently addressed, byte-write-enabled 1R1W banks.
// A request transfers on a rising edge with req_ready_o high. Row accesses
// complete on the next rising edge, and transpose reads complete a cycle later.
// An illegal request latches fault_o and stops acceptance until reset.
module sram_banked
  import sram_arbiter_pkg::*;
(
  input logic clk_i,
  input logic rst_ni,
  input logic rd_req_i,
  input logic wr_req_i,
  output logic req_ready_o,
  input logic [ADDR_WIDTH-1:0] addr_i,
  input logic [DATA_WIDTH-1:0] wdata_i,
  input logic [WR_BE_WIDTH-1:0] wr_be_i,
  input req_tag_e tag_i,
  // Transpose reads select a 16 B panel of a 32-row tile using the row's byte offset.
  // Element-width codes 1, 2 and 3 select 8-, 16- and 32-bit elements.
  input logic transpose_i,
  input logic [1:0] element_width_i,
  output logic rsp_valid_o,
  output req_tag_e rsp_tag_o,
  output logic rsp_is_write_o,
  output logic [DATA_WIDTH-1:0] rdata_o,
  output logic fault_o
);
  localparam int unsigned BANK_WORD_WIDTH = 8 * BANK_WORD_BYTES;
  localparam int unsigned BANK_DEPTH = 1 << BANK_ROW_BITS;
  localparam int unsigned TILE_OFFSET_BITS = ROW_OFFSET_BITS + BANK_ID_BITS;

  typedef enum logic [1:0] {
    Element8  = 2'd1,
    Element16 = 2'd2,
    Element32 = 2'd3
  } elem_width_e;

  logic [BANK_ROW_BITS-1:0] row_addr;
  logic [BANK_ID_BITS-1:0] row_rotation;
  logic [BANK_ID_BITS-1:0] transpose_panel;

  logic request_invalid;
  logic request_error;
  logic read_issue;
  logic write_issue;
  logic write_commit;
  logic ordinary_pending_q;
  logic write_pending_q;
  logic transpose_pending_q;
  logic transpose_done_q;
  logic fault_q;
  req_tag_e response_tag_q;
  elem_width_e element_width_q;
  logic [BANK_ID_BITS-1:0] read_rotation_q;
  logic [BANK_ROW_BITS-1:0] write_addr_q;
  logic [NUM_BANKS-1:0][BANK_ROW_BITS-1:0] read_addr;
  logic [NUM_BANKS-1:0][BANK_WORD_WIDTH-1:0] write_data;
  logic [NUM_BANKS-1:0][BANK_WORD_BYTES-1:0] write_be;
  logic [NUM_BANKS-1:0][BANK_WORD_WIDTH-1:0] write_data_q;
  logic [NUM_BANKS-1:0][BANK_WORD_BYTES-1:0] write_be_q;
  logic [NUM_BANKS-1:0][BANK_WORD_WIDTH-1:0] bank_read_q;
  logic [NUM_BANKS-1:0][BANK_WORD_WIDTH-1:0] read_forward_data_q;
  logic [NUM_BANKS-1:0][BANK_WORD_BYTES-1:0] read_forward_be_q;
  logic [NUM_BANKS-1:0][BANK_WORD_WIDTH-1:0] bank_read_forwarded;
  logic [DATA_WIDTH-1:0] logical_read_data;
  logic [DATA_WIDTH-1:0] transpose_data;
  logic [DATA_WIDTH-1:0] transpose_data_q;

  assign row_addr = addr_i[ROW_OFFSET_BITS+:BANK_ROW_BITS];
  assign row_rotation = row_addr[BANK_ID_BITS-1:0];
  assign transpose_panel = addr_i[BANK_WORD_BITS+:BANK_ID_BITS];

  always_comb begin
    request_invalid = (addr_i >= ADDR_WIDTH'(SRAM_BYTES));
    case (tag_i)
      TagMm, TagMatrix, TagVec0, TagVec1, TagVec2, TagVec3: begin
      end
      default: begin
        request_invalid = 1'b1;
      end
    endcase
    if (transpose_i) begin
      request_invalid |= wr_req_i || (row_rotation != '0) || (addr_i[BANK_WORD_BITS-1:0] != '0);
      case (element_width_i)
        Element8, Element16, Element32: begin
        end
        default: begin
          request_invalid = 1'b1;
        end
      endcase
    end else if (tag_i inside {[TagVec0 : TagVec3]}) begin
      // Vector addresses select a lane, while bank addressing still uses the row.
      request_invalid |= addr_i[ROW_OFFSET_BITS-1:0] !=
                         ROW_OFFSET_BITS'((int'(tag_i) - int'(TagVec0)) * LANE_BYTES);
    end else begin
      request_invalid |= (addr_i[ROW_OFFSET_BITS-1:0] != '0);
    end
    request_invalid |= rd_req_i && wr_req_i;
  end

  assign req_ready_o = rst_ni && !fault_q && !transpose_pending_q;
  assign request_error = req_ready_o && (rd_req_i || wr_req_i) && request_invalid;
  assign read_issue = req_ready_o && rd_req_i && !request_invalid;
  assign write_issue = req_ready_o && wr_req_i && !request_invalid;
  assign write_commit = rst_ni && write_pending_q;
  assign fault_o = fault_q;

  always_comb begin
    read_addr  = '0;
    write_data = '0;
    write_be   = '0;
    for (int bank = 0; bank < NUM_BANKS; bank++) begin
      // Ordinary cell c occupies bank (q+c) mod 32 at bank word q.
      write_data[bank] = wdata_i[BANK_WORD_WIDTH*((bank - int'(row_rotation) +
                                NUM_BANKS) % NUM_BANKS)+:BANK_WORD_WIDTH];
      write_be[bank] = wr_be_i[BANK_WORD_BYTES*((bank - int'(row_rotation) +
                              NUM_BANKS) % NUM_BANKS)+:BANK_WORD_BYTES];
      if (transpose_i) begin
        // Tile row r occupies bank (r+c) mod 32; the tile base row is a multiple of 32.
        read_addr[bank] = {
          addr_i[SRAM_ADDR_BITS-1:TILE_OFFSET_BITS],
          BANK_ID_BITS'((bank - int'(transpose_panel) + NUM_BANKS) % NUM_BANKS)
        };
      end else begin
        read_addr[bank] = row_addr;
      end
    end
  end

  for (genvar bank = 0; bank < NUM_BANKS; bank++) begin : gen_bank
    logic [BANK_WORD_WIDTH-1:0] storage[BANK_DEPTH];

    // Separate synchronous read and write ports permit a retiring write and the next read.
    // Reset cancels the pending write without clearing committed SRAM contents.
    always_ff @(posedge clk_i) begin
      if (write_commit) begin
        for (int byte_index = 0; byte_index < BANK_WORD_BYTES; byte_index++) begin
          if (write_be_q[bank][byte_index]) begin
            storage[write_addr_q][8*byte_index+:8] <= write_data_q[bank][8*byte_index+:8];
          end
        end
      end
      if (read_issue) begin
        bank_read_q[bank] <= storage[read_addr[bank]];
        read_forward_data_q[bank] <= write_data_q[bank];
        read_forward_be_q[bank] <=
            (write_pending_q && (write_addr_q == read_addr[bank])) ? write_be_q[bank] : '0;
      end
    end
  end

  always_comb begin
    bank_read_forwarded = bank_read_q;
    for (int bank = 0; bank < NUM_BANKS; bank++) begin
      for (int byte_index = 0; byte_index < BANK_WORD_BYTES; byte_index++) begin
        if (read_forward_be_q[bank][byte_index]) begin
          bank_read_forwarded[bank][8*byte_index+:8] = read_forward_data_q[bank][8*byte_index+:8];
        end
      end
    end
    logical_read_data = '0;
    for (int cell_index = 0; cell_index < NUM_BANKS; cell_index++) begin
      logical_read_data[BANK_WORD_WIDTH*cell_index+:BANK_WORD_WIDTH] =
          bank_read_forwarded[(cell_index + int'(read_rotation_q)) % NUM_BANKS];
    end
  end

  always_comb begin
    transpose_data = '0;
    case (element_width_q)
      Element8: begin
        for (int row = 0; row < NUM_BANKS; row++) begin
          for (int column = 0; column < BANK_WORD_WIDTH / 8; column++) begin
            transpose_data[8*(NUM_BANKS*column+row)+:8] =
                logical_read_data[BANK_WORD_WIDTH*row+8*column+:8];
          end
        end
      end
      Element16: begin
        for (int row = 0; row < NUM_BANKS; row++) begin
          for (int column = 0; column < BANK_WORD_WIDTH / 16; column++) begin
            transpose_data[16*(NUM_BANKS*column+row)+:16] =
                logical_read_data[BANK_WORD_WIDTH*row+16*column+:16];
          end
        end
      end
      Element32: begin
        for (int row = 0; row < NUM_BANKS; row++) begin
          for (int column = 0; column < BANK_WORD_WIDTH / 32; column++) begin
            transpose_data[32*(NUM_BANKS*column+row)+:32] =
                logical_read_data[BANK_WORD_WIDTH*row+32*column+:32];
          end
        end
      end
      default: begin
      end
    endcase
  end

  // Unreset datapath registers are exposed only while their resettable valid bit is set.
  always_ff @(posedge clk_i) begin
    if (write_issue) begin
      write_addr_q <= row_addr;
      write_data_q <= write_data;
      write_be_q   <= write_be;
    end
    if (read_issue) begin
      read_rotation_q <= transpose_i ? transpose_panel : row_rotation;
      element_width_q <= elem_width_e'(element_width_i);
    end
    if (transpose_pending_q) begin
      transpose_data_q <= transpose_data;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ordinary_pending_q <= 1'b0;
      write_pending_q <= 1'b0;
      transpose_pending_q <= 1'b0;
      transpose_done_q <= 1'b0;
      response_tag_q <= TagMm;
      fault_q <= 1'b0;
    end else begin
      ordinary_pending_q <= write_issue || (read_issue && !transpose_i);
      write_pending_q <= write_issue;
      transpose_pending_q <= read_issue && transpose_i;
      transpose_done_q <= transpose_pending_q;
      if (read_issue || write_issue) begin
        response_tag_q <= tag_i;
      end
      if (request_error) begin
        fault_q <= 1'b1;
      end
    end
  end

  always_comb begin
    rsp_valid_o = rst_ni && !fault_q && (ordinary_pending_q || transpose_done_q);
    rsp_tag_o = response_tag_q;
    rsp_is_write_o = rsp_valid_o && write_pending_q;
    rdata_o = '0;
    if (rsp_valid_o && !write_pending_q) begin
      rdata_o = transpose_done_q ? transpose_data_q : logical_read_data;
    end
  end
endmodule
