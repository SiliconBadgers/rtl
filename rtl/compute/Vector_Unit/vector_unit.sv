// Serial VECTOR_RUN engine for the SIMD row operations defined by its operation IDs.
module vector_unit
  import sram_arbiter_pkg::*;
#(
  parameter int unsigned CommandWidth = 512,
  parameter int unsigned CounterWidth = 32,
  parameter bit EnableKernel = 1'b0
) (
  input logic clk_i,
  input logic rst_ni,
  input logic cmd_valid_i,
  output logic cmd_ready_o,
  input logic [CommandWidth-1:0] cmd_payload_i,
  output logic [1:0] milestone_inc_o,
  output logic idle_o,
  output logic fault_o,

  // Hold ownership through the last action's completion or fault.
  input logic kernel_active_i,
  input logic action_valid_i,
  output logic action_ready_o,
  input logic [1:0] action_kind_i,
  input logic [ADDR_WIDTH-1:0] action_addr_i,
  input logic [2:0] action_reg_i,
  input logic [4:0] action_element_i,
  input logic action_wide_i,
  input logic [31:0] action_instruction_i,
  output logic action_done_o,
  output logic action_fault_o,
  output logic [63:0] scalar_rdata_o,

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
  localparam int unsigned HEADER_BITS = 2 + 2 * CounterWidth;
  localparam int unsigned FLAGS_LSB = HEADER_BITS + 8 + 3 * ADDR_WIDTH;
  localparam int unsigned SIMD_WORD_LSB = FLAGS_LSB + 1;
  localparam int unsigned SRC_C_LSB = SIMD_WORD_LSB + 32;
  localparam int unsigned USE_C_BIT = SRC_C_LSB + ADDR_WIDTH;
  localparam int unsigned ELEMENT_BITS = 32;
  localparam int unsigned ELEMENTS_PER_LANE = LANE_DATA_WIDTH / ELEMENT_BITS;
  localparam int unsigned ELEMENT_INDEX_BITS = $clog2(ELEMENTS_PER_LANE);
  localparam logic [1:0] VECTOR_RUN = 2'b10;
  localparam logic [7:0] ADD_I32_ROW = 8'd1;
  localparam logic [7:0] SIMD_ROW = 8'd2;
  localparam logic [31:0] SET_VL_ONE = {3'd0, 7'd0, 4'd0, 5'd18, 13'd0};
  localparam logic [31:0] SET_SCALAR_TWO = {3'd1, 7'd3, 4'd8, 5'd18, 5'd18, 8'd0};
  localparam logic [31:0] SET_SCALAR_FOUR = {3'd1, 7'd3, 4'd8, 5'd8, 5'd8, 8'd0};
  localparam logic [31:0] SET_VL_FOUR = {3'd0, 7'd0, 4'd0, 5'd8, 13'd0};
  localparam logic [31:0] ADD_I32 = {3'd1, 7'd2, 4'd2, 5'd0, 5'd1, 8'd0};

  typedef enum logic [3:0] {
    Idle,
    ReadA,
    ReadB,
    ReadC,
    SetInitialVl,
    SetScalarTwo,
    SetScalarFour,
    SetVl,
    LoadA,
    LoadB,
    LoadC,
    Execute,
    Capture,
    WriteRow,
    Faulted
  } state_e;

  state_e state_q;
  logic [ADDR_WIDTH-1:0] src_a_addr, src_b_addr, src_c_addr, dst_addr;
  logic
    transpose_a, command_valid, use_c, source_a_valid, add_arguments_valid, simd_arguments_valid;
  logic [7:0] operation_id;
  logic [31:0] row_instruction, row_instruction_q;
  logic [ADDR_WIDTH-1:0] src_a_addr_q, src_b_addr_q, src_c_addr_q, dst_addr_q;
  logic transpose_a_q, generic_q, use_c_q;
  logic [NUM_LANES-1:0] sent_q, completed_q, accepted, completed;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] row_a_q, row_b_q, row_c_q, row_result_q;
  logic [ELEMENT_INDEX_BITS-1:0] element_q;
  logic simd_valid, simd_done, simd_error, simd_vector_result;
  logic [31:0] simd_command;
  logic [2:0] memory_reg;
  logic memory_write;
  logic [NUM_LANES-1:0][63:0] memory_wdata, memory_rdata;
  logic [63:0] scalar_rdata;
  logic kernel_selected, kernel_claimed, kernel_ready, kernel_done, kernel_fault;
  logic kernel_simd_valid, kernel_memory_write;
  logic [31:0] kernel_simd_command;
  logic [2:0] kernel_memory_reg;
  logic [NUM_LANES-1:0][63:0] kernel_memory_wdata;
  logic [NUM_LANES-1:0] row_req_valid, row_req_is_write;
  logic [NUM_LANES-1:0] kernel_req_valid, kernel_req_is_write;
  logic row_req_transpose, kernel_req_transpose;
  logic [1:0] row_req_width, kernel_req_width;
  logic [NUM_LANES-1:0][ADDR_WIDTH-1:0] row_req_addr, kernel_req_addr;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] row_req_wdata, kernel_req_wdata;

  if (CommandWidth <= USE_C_BIT + 1 || NUM_LANES != 4) begin : gen_configuration_check
    $error("vector_unit requires a command record with padding and four SRAM lanes");
  end

  assign src_a_addr = cmd_payload_i[HEADER_BITS+8+:ADDR_WIDTH];
  assign src_b_addr = cmd_payload_i[HEADER_BITS+8+ADDR_WIDTH+:ADDR_WIDTH];
  assign dst_addr = cmd_payload_i[HEADER_BITS+8+2*ADDR_WIDTH+:ADDR_WIDTH];
  assign transpose_a = cmd_payload_i[FLAGS_LSB];
  assign operation_id = cmd_payload_i[HEADER_BITS+:8];
  assign row_instruction = cmd_payload_i[SIMD_WORD_LSB+:32];
  assign src_c_addr = cmd_payload_i[SRC_C_LSB+:ADDR_WIDTH];
  assign use_c = cmd_payload_i[USE_C_BIT];
  assign source_a_valid = (src_a_addr < ADDR_WIDTH'(SRAM_BYTES)) && (transpose_a ?
      ((src_a_addr[TILE_OFFSET_BITS-1:ROW_OFFSET_BITS] == '0) &&
       (src_a_addr[BANK_WORD_BITS-1:0] == '0)) : (src_a_addr[ROW_OFFSET_BITS-1:0] == '0));
  assign add_arguments_valid = (operation_id == ADD_I32_ROW) &&
                               ({row_instruction, src_c_addr, use_c} == '0);
  // Only V0-V2 are loaded from memory. DIVMOD can name V3-V7 as its second destination.
  assign simd_arguments_valid = (operation_id == SIMD_ROW) && !row_instruction[21] &&
      (row_instruction[2:0] == '0) && !(row_instruction[17:13] inside {[5'd3:5'd7]}) &&
      !(row_instruction[12:8] inside {[5'd3:5'd7]}) &&
      (!(row_instruction[7:3] inside {[5'd3:5'd7]}) || (row_instruction[31:22] == {3'd5, 7'd4})) &&
      (use_c ? ((src_c_addr < ADDR_WIDTH'(SRAM_BYTES)) &&
                (src_c_addr[ROW_OFFSET_BITS-1:0] == '0)) : (src_c_addr == '0));
  assign command_valid = (cmd_payload_i[1:0] == VECTOR_RUN) &&
                         (cmd_payload_i[CommandWidth-1:USE_C_BIT+1] == '0) &&
                         (add_arguments_valid || simd_arguments_valid) && source_a_valid &&
                         (src_b_addr < ADDR_WIDTH'(SRAM_BYTES)) &&
                         (dst_addr < ADDR_WIDTH'(SRAM_BYTES)) &&
                         (src_b_addr[ROW_OFFSET_BITS-1:0] == '0) &&
                         (dst_addr[ROW_OFFSET_BITS-1:0] == '0);

  assign kernel_claimed = EnableKernel && kernel_active_i;
  assign kernel_selected = kernel_claimed && (state_q == Idle);
  assign idle_o = ((state_q == Idle) && !kernel_claimed) || (state_q == Faulted);
  assign cmd_ready_o = rst_ni && (state_q == Idle) && !kernel_claimed;
  assign action_ready_o = kernel_selected && kernel_ready;
  assign action_done_o = kernel_done;
  assign action_fault_o = kernel_fault;
  assign scalar_rdata_o = kernel_selected ? scalar_rdata : '0;
  assign fault_o = (state_q == Faulted);
  assign accepted = row_req_valid & vec_req_ready_i;

  assign vec_req_valid_o = kernel_selected ? kernel_req_valid : row_req_valid;
  assign vec_req_is_write_o = kernel_selected ? kernel_req_is_write : row_req_is_write;
  assign vec_req_transpose_o = kernel_selected ? kernel_req_transpose : row_req_transpose;
  assign vec_req_element_width_o = kernel_selected ? kernel_req_width : row_req_width;
  assign vec_req_addr_o = kernel_selected ? kernel_req_addr : row_req_addr;
  assign vec_req_wdata_o = kernel_selected ? kernel_req_wdata : row_req_wdata;

  always_comb begin
    row_req_valid = '0;
    row_req_is_write = '0;
    row_req_transpose = 1'b0;
    row_req_width = '0;
    row_req_addr = '0;
    row_req_wdata = '0;
    completed = '0;
    case (state_q)
      ReadA: begin
        row_req_valid = ~sent_q;
        row_req_transpose = transpose_a_q;
        row_req_width = transpose_a_q ? 2'd3 : 2'd0;
        for (int lane = 0; lane < NUM_LANES; lane++) begin
          row_req_addr[lane] = transpose_a_q ? src_a_addr_q :
              src_a_addr_q | ADDR_WIDTH'(LANE_BYTES * lane);
        end
        completed = vec_rsp_valid_i;
      end
      ReadB, ReadC: begin
        row_req_valid = ~sent_q;
        for (int lane = 0; lane < NUM_LANES; lane++) begin
          row_req_addr[lane] = (state_q == ReadB ? src_b_addr_q : src_c_addr_q) |
                                 ADDR_WIDTH'(LANE_BYTES * lane);
        end
        completed = vec_rsp_valid_i;
      end
      WriteRow: begin
        row_req_valid = ~sent_q;
        row_req_is_write = '1;
        row_req_wdata = row_result_q;
        for (int lane = 0; lane < NUM_LANES; lane++) begin
          row_req_addr[lane] = dst_addr_q | ADDR_WIDTH'(LANE_BYTES * lane);
          completed[lane] = sram_wr_done_i && (sram_wr_tag_i == vec_lane_tag(LANE_IDX_BITS'(lane)));
        end
      end
      default: begin
      end
    endcase
  end

  // The last write request marks issue complete. Its tagged response marks visibility.
  always_comb begin
    milestone_inc_o = '0;
    if (state_q == WriteRow) begin
      if (!(&sent_q) && (&(sent_q | accepted))) begin
        milestone_inc_o = milestone_inc_o + 2'd1;
      end
      if (&(completed_q | completed)) begin
        milestone_inc_o = milestone_inc_o + 2'd1;
      end
    end
  end

  always_comb begin
    simd_valid   = 1'b0;
    simd_command = '0;
    case (state_q)
      SetInitialVl: begin
        simd_valid   = 1'b1;
        simd_command = SET_VL_ONE;
      end
      SetScalarTwo: begin
        simd_valid   = 1'b1;
        simd_command = SET_SCALAR_TWO;
      end
      SetScalarFour: begin
        simd_valid   = 1'b1;
        simd_command = SET_SCALAR_FOUR;
      end
      SetVl: begin
        simd_valid   = 1'b1;
        simd_command = SET_VL_FOUR;
      end
      Execute: begin
        simd_valid   = 1'b1;
        simd_command = row_instruction_q;
      end
      default: begin
      end
    endcase
  end

  always_comb begin
    memory_reg   = row_instruction_q[20:18];
    memory_write = (state_q == LoadA) || (state_q == LoadB) || (state_q == LoadC);
    memory_wdata = '0;
    if (state_q == LoadA) begin
      memory_reg = 3'd0;
      for (int lane = 0; lane < NUM_LANES; lane++) begin
        memory_wdata[lane] = {32'b0, row_a_q[lane][ELEMENT_BITS*element_q+:ELEMENT_BITS]};
      end
    end else if (state_q == LoadB) begin
      memory_reg = 3'd1;
      for (int lane = 0; lane < NUM_LANES; lane++) begin
        memory_wdata[lane] = {32'b0, row_b_q[lane][ELEMENT_BITS*element_q+:ELEMENT_BITS]};
      end
    end else if (state_q == LoadC) begin
      memory_reg = 3'd2;
      for (int lane = 0; lane < NUM_LANES; lane++) begin
        memory_wdata[lane] = use_c_q ?
            {32'b0, row_c_q[lane][ELEMENT_BITS*element_q+:ELEMENT_BITS]} : '0;
      end
    end
  end

  if (EnableKernel) begin : gen_kernel
    vector_kernel_engine u_kernel (
      .clk_i,
      .rst_ni,
      .action_valid_i(action_valid_i && kernel_selected),
      .action_ready_o(kernel_ready),
      .action_kind_i,
      .action_addr_i,
      .action_reg_i,
      .action_element_i,
      .action_wide_i,
      .action_instruction_i,
      .action_done_o(kernel_done),
      .fault_o(kernel_fault),
      .simd_valid_o(kernel_simd_valid),
      .simd_command_o(kernel_simd_command),
      .simd_done_i(simd_done && kernel_selected),
      .simd_error_i(simd_error && kernel_selected),
      .memory_reg_o(kernel_memory_reg),
      .memory_write_o(kernel_memory_write),
      .memory_wdata_o(kernel_memory_wdata),
      .memory_rdata_i(memory_rdata),
      .vec_req_valid_o(kernel_req_valid),
      .vec_req_ready_i(kernel_selected ? vec_req_ready_i : '0),
      .vec_req_is_write_o(kernel_req_is_write),
      .vec_req_transpose_o(kernel_req_transpose),
      .vec_req_element_width_o(kernel_req_width),
      .vec_req_addr_o(kernel_req_addr),
      .vec_req_wdata_o(kernel_req_wdata),
      .vec_rsp_valid_i(kernel_selected ? vec_rsp_valid_i : '0),
      .vec_rsp_rdata_i,
      .sram_wr_done_i(sram_wr_done_i && kernel_selected),
      .sram_wr_tag_i
    );
  end else begin : gen_no_kernel
    assign kernel_ready = 1'b0;
    assign kernel_done = 1'b0;
    assign kernel_fault = 1'b0;
    assign kernel_simd_valid = 1'b0;
    assign kernel_simd_command = '0;
    assign kernel_memory_reg = '0;
    assign kernel_memory_write = 1'b0;
    assign kernel_memory_wdata = '0;
    assign kernel_req_valid = '0;
    assign kernel_req_is_write = '0;
    assign kernel_req_transpose = 1'b0;
    assign kernel_req_width = '0;
    assign kernel_req_addr = '0;
    assign kernel_req_wdata = '0;
  end

  vec_simd #(
    .NumLanes(NUM_LANES)
  ) u_simd (
    .clk_i,
    .rst_ni,
    .valid_i(kernel_selected ? kernel_simd_valid : simd_valid),
    .command_i(kernel_selected ? kernel_simd_command : simd_command),
    .strict_i(1'b0),
    .memory_reg_i(kernel_selected ? kernel_memory_reg : memory_reg),
    .memory_write_i(kernel_selected ? kernel_memory_write : memory_write),
    .memory_wdata_i(kernel_selected ? kernel_memory_wdata : memory_wdata),
    .memory_rdata_o(memory_rdata),
    .scalar_rdata_o(scalar_rdata),
    .done_o(simd_done),
    .vector_result_o(simd_vector_result),
    .error_o(simd_error),
    .faulted_o(),
    .busy_o(),
    .saturated_add_count_o(),
    .saturated_sub_count_o(),
    .saturated_product_count_o(),
    .saturated_convert_count_o()
  );

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= Idle;
      src_a_addr_q <= '0;
      src_b_addr_q <= '0;
      dst_addr_q <= '0;
      transpose_a_q <= 1'b0;
      generic_q <= 1'b0;
      use_c_q <= 1'b0;
      src_c_addr_q <= '0;
      row_instruction_q <= '0;
      element_q <= '0;
      sent_q <= '0;
      completed_q <= '0;
      row_a_q <= '0;
      row_b_q <= '0;
      row_c_q <= '0;
      row_result_q <= '0;
    end else if (simd_valid && simd_error) begin
      state_q <= Faulted;
    end else begin
      case (state_q)
        Idle: begin
          if (cmd_valid_i && cmd_ready_o) begin
            if (command_valid) begin
              src_a_addr_q <= src_a_addr;
              src_b_addr_q <= src_b_addr;
              dst_addr_q <= dst_addr;
              transpose_a_q <= transpose_a;
              generic_q <= (operation_id == SIMD_ROW);
              use_c_q <= use_c;
              src_c_addr_q <= src_c_addr;
              row_instruction_q <= (operation_id == SIMD_ROW) ? row_instruction : ADD_I32;
              element_q <= '0;
              state_q <= ReadA;
            end else begin
              state_q <= Faulted;
            end
          end
        end
        ReadA, ReadB, ReadC, WriteRow: begin
          sent_q <= sent_q | accepted;
          completed_q <= completed_q | completed;
          for (int lane = 0; lane < NUM_LANES; lane++) begin
            if (vec_rsp_valid_i[lane]) begin
              if (state_q == ReadA) begin
                row_a_q[lane] <= vec_rsp_rdata_i[lane];
              end else if (state_q == ReadB) begin
                row_b_q[lane] <= vec_rsp_rdata_i[lane];
              end else if (state_q == ReadC) begin
                row_c_q[lane] <= vec_rsp_rdata_i[lane];
              end
            end
          end
          if (&(completed_q | completed)) begin
            sent_q <= '0;
            completed_q <= '0;
            case (state_q)
              ReadA:   state_q <= ReadB;
              ReadB:   state_q <= use_c_q ? ReadC : SetInitialVl;
              ReadC:   state_q <= SetInitialVl;
              default: state_q <= Idle;
            endcase
          end
        end
        SetInitialVl: begin
          if (simd_done) begin
            state_q <= SetScalarTwo;
          end
        end
        SetScalarTwo: begin
          if (simd_done) begin
            state_q <= SetScalarFour;
          end
        end
        SetScalarFour: begin
          if (simd_done) begin
            state_q <= SetVl;
          end
        end
        SetVl: begin
          if (simd_done) begin
            state_q <= LoadA;
          end
        end
        LoadA:   state_q <= LoadB;
        LoadB:   state_q <= generic_q ? LoadC : Execute;
        LoadC:   state_q <= Execute;
        Execute: begin
          if (simd_done) begin
            state_q <= simd_vector_result ? Capture : Faulted;
          end
        end
        Capture: begin
          for (int lane = 0; lane < NUM_LANES; lane++) begin
            row_result_q[lane][ELEMENT_BITS*element_q+:ELEMENT_BITS] <=
                memory_rdata[lane][ELEMENT_BITS-1:0];
          end
          element_q <= element_q + 1'b1;
          state_q   <= (&element_q) ? WriteRow : LoadA;
        end
        default: state_q <= Faulted;
      endcase
    end
  end
`ifndef SYNTHESIS
  KernelOwnershipHeld_A :
  assert property (
    @(posedge clk_i) disable iff (!rst_ni)
    kernel_selected && !kernel_ready && !kernel_fault |=>
      kernel_selected || kernel_done || kernel_fault
  );

  SimdControlKnown_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) simd_valid |-> !$isunknown(
    {simd_done, simd_vector_result, simd_error}
  ))
  else $fatal(1, "Unknown SIMD completion or error for command %08h", simd_command);

  SimdResultKnown_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni) (state_q == Capture) |-> !$isunknown(
    memory_rdata
  ))
  else
    $fatal(1, "Unknown SIMD result for command %08h at element %0d", row_instruction_q, element_q);

  for (genvar lane = 0; lane < NUM_LANES; lane++) begin : gen_lane_checks
    ReqHeld_A :
    assert property (
      @(posedge clk_i) disable iff (!rst_ni)
      vec_req_valid_o[lane] && !vec_req_ready_i[lane] |=>
        vec_req_valid_o[lane] && $stable(
      {vec_req_is_write_o[lane],
          vec_req_transpose_o, vec_req_element_width_o, vec_req_addr_o[lane], vec_req_wdata_o[lane]}
    ));

    RspHasOutstandingReq_A :
    assert property (
      @(posedge clk_i) disable iff (!rst_ni)
      completed[lane] |-> (sent_q[lane] || accepted[lane]) && !completed_q[lane]
    );
  end
`endif
endmodule
