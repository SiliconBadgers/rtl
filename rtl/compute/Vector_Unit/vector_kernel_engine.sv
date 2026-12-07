// Serial kernel actions share the SIMD datapath and Vector SRAM port with row commands.
module vector_kernel_engine
  import sram_arbiter_pkg::*;
(
  input logic clk_i,
  input logic rst_ni,

  // A transfer picks the same 32-bit or 64-bit slot in each lane's slice.
  // The row address is byte-addressed and must be aligned to ROW_BYTES.
  input logic action_valid_i,
  output logic action_ready_o,
  input logic [1:0] action_kind_i,
  input logic [ADDR_WIDTH-1:0] action_addr_i,
  input logic [2:0] action_reg_i,
  input logic [4:0] action_element_i,
  input logic action_wide_i,
  input logic [31:0] action_instruction_i,
  output logic action_done_o,  // one cycle after a successful action commits
  output logic fault_o,

  output logic simd_valid_o,
  output logic [31:0] simd_command_o,
  input logic simd_done_i,
  input logic simd_error_i,
  output logic [2:0] memory_reg_o,
  output logic memory_write_o,
  output logic [NUM_LANES-1:0][63:0] memory_wdata_o,
  input logic [NUM_LANES-1:0][63:0] memory_rdata_i,

  output logic [NUM_LANES-1:0] vec_req_valid_o,
  input logic [NUM_LANES-1:0] vec_req_ready_i,
  output logic [NUM_LANES-1:0] vec_req_is_write_o,
  output logic vec_req_transpose_o,
  output logic [1:0] vec_req_element_width_o,
  output logic [NUM_LANES-1:0][ADDR_WIDTH-1:0] vec_req_addr_o,
  output logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] vec_req_wdata_o,
  input logic [NUM_LANES-1:0] vec_rsp_valid_i,
  input logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] vec_rsp_rdata_i,
  input logic sram_wr_done_i,
  input req_tag_e sram_wr_tag_i
);
  localparam logic [1:0] ACTION_LOAD = 2'd0;
  localparam logic [1:0] ACTION_STORE = 2'd1;
  localparam logic [1:0] ACTION_SIMD = 2'd2;
  localparam int unsigned WORD_BITS = 32;
  localparam int unsigned REGISTER_BITS = 64;
  localparam int unsigned WIDE_INDEX_BITS = $clog2(LANE_DATA_WIDTH / REGISTER_BITS);

  typedef enum logic [2:0] {
    Idle,
    ReadMemory,
    LoadRegister,
    WriteMemory,
    Execute,
    Faulted
  } state_e;

  state_e state_q;
  logic [ADDR_WIDTH-1:0] addr_q;
  logic [2:0] reg_q;
  logic [4:0] element_q;
  logic [31:0] instruction_q;
  logic store_q, wide_q, transfer_valid;
  logic [NUM_LANES-1:0] sent_q, completed_q, accepted, completed;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] row_q;

  assign transfer_valid = (action_addr_i < ADDR_WIDTH'(SRAM_BYTES)) &&
                          (action_addr_i[ROW_OFFSET_BITS-1:0] == '0) &&
                          (!action_wide_i ||
                           (int'(action_element_i) < (LANE_DATA_WIDTH / REGISTER_BITS)));
  assign action_ready_o = rst_ni && (state_q == Idle);
  assign fault_o = state_q == Faulted;

  assign simd_valid_o = state_q == Execute;
  assign simd_command_o = instruction_q;
  assign memory_reg_o = (state_q == Idle) ? action_reg_i : reg_q;
  assign memory_write_o = state_q == LoadRegister;

  assign vec_req_valid_o = ((state_q == ReadMemory) || (state_q == WriteMemory)) ? ~sent_q : '0;
  assign vec_req_is_write_o = {NUM_LANES{state_q == WriteMemory}};
  assign vec_req_transpose_o = 1'b0;
  assign vec_req_element_width_o = '0;
  assign accepted = vec_req_valid_o & vec_req_ready_i;

  for (genvar lane = 0; lane < NUM_LANES; lane++) begin : gen_lane
    assign vec_req_addr_o[lane] = addr_q | ADDR_WIDTH'(lane * LANE_BYTES);
    assign memory_wdata_o[lane] = wide_q ?
        row_q[lane][REGISTER_BITS*element_q[WIDE_INDEX_BITS-1:0]+:REGISTER_BITS] :
        {32'b0, row_q[lane][WORD_BITS*element_q+:WORD_BITS]};

    // SRAM writes replace an entire lane slice. Merge the selected element into
    // the fetched slice. The issuer must order other writers to the same row.
    always_comb begin
      vec_req_wdata_o[lane] = row_q[lane];
      if (wide_q) begin
        vec_req_wdata_o[lane][REGISTER_BITS*element_q[WIDE_INDEX_BITS-1:0]+:REGISTER_BITS] =
            memory_rdata_i[lane];
      end else begin
        vec_req_wdata_o[lane][WORD_BITS*element_q+:WORD_BITS] = memory_rdata_i[lane][WORD_BITS-1:0];
      end
    end

    assign completed[lane] = (sent_q[lane] || accepted[lane]) &&
        ((state_q == ReadMemory && vec_rsp_valid_i[lane]) ||
         (state_q == WriteMemory && sram_wr_done_i &&
          sram_wr_tag_i == vec_lane_tag(
      LANE_IDX_BITS'(lane)
    )));

    // Every load or store waits for all slices before it consumes the fetched data.
    always_ff @(posedge clk_i) begin
      if (state_q == ReadMemory && completed[lane]) begin
        row_q[lane] <= vec_rsp_rdata_i[lane];
      end
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= Idle;
      action_done_o <= 1'b0;
      addr_q <= '0;
      reg_q <= '0;
      element_q <= '0;
      instruction_q <= '0;
      store_q <= 1'b0;
      wide_q <= 1'b0;
      sent_q <= '0;
      completed_q <= '0;
    end else begin
      action_done_o <= 1'b0;
      case (state_q)
        Idle: begin
          if (action_valid_i) begin
            case (action_kind_i)
              ACTION_LOAD, ACTION_STORE: begin
                if (transfer_valid) begin
                  addr_q <= action_addr_i;
                  reg_q <= action_reg_i;
                  element_q <= action_element_i;
                  store_q <= action_kind_i == ACTION_STORE;
                  wide_q <= action_wide_i;
                  sent_q <= '0;
                  completed_q <= '0;
                  state_q <= ReadMemory;
                end else begin
                  state_q <= Faulted;
                end
              end
              ACTION_SIMD: begin
                instruction_q <= action_instruction_i;
                state_q <= Execute;
              end
              default: begin
                state_q <= Faulted;
              end
            endcase
          end
        end
        ReadMemory: begin
          if (&(completed_q | completed)) begin
            sent_q <= '0;
            completed_q <= '0;
            state_q <= store_q ? WriteMemory : LoadRegister;
          end else begin
            sent_q <= sent_q | accepted;
            completed_q <= completed_q | completed;
          end
        end
        LoadRegister: begin
          action_done_o <= 1'b1;
          state_q <= Idle;
        end
        WriteMemory: begin
          if (&(completed_q | completed)) begin
            action_done_o <= 1'b1;
            state_q <= Idle;
          end else begin
            sent_q <= sent_q | accepted;
            completed_q <= completed_q | completed;
          end
        end
        Execute: begin
          if (simd_error_i) begin
            state_q <= Faulted;
          end else if (simd_done_i) begin
            action_done_o <= 1'b1;
            state_q <= Idle;
          end
        end
        Faulted: begin
        end
        default: begin
          state_q <= Faulted;
        end
      endcase
    end
  end
endmodule
