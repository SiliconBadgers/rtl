module vector_unit_tb;
  timeunit 1ns; timeprecision 1ps;
  import sram_arbiter_pkg::*;

  localparam logic [31:0] TILE_BASE = 'h4000;
  localparam logic [31:0] SOURCE_B = 'h8000;
  localparam logic [31:0] DESTINATION = 'h8200;
  localparam int unsigned PANEL = 11;
  localparam int unsigned LANE_WORDS = LANE_BYTES / 4;
  localparam logic [31:0] SUB_WORD = {3'd1, 7'd10, 4'd4, 5'd0, 5'd1, 8'd0};
  localparam logic [31:0] FMA_WORD = {3'd2, 7'd1, 4'd3, 5'd0, 5'd1, 5'd2, 3'd0};
  localparam logic [31:0] FLOAT_A = 'h8400;
  localparam logic [31:0] FLOAT_B = 'h8600;
  localparam logic [31:0] FLOAT_C = 'h8800;

  localparam logic [31:0] KERNEL_SOURCE = 'h8a00;
  localparam logic [31:0] KERNEL_DESTINATION = 'h8c00;
  localparam logic [1:0] ACTION_LOAD = 2'd0;
  localparam logic [1:0] ACTION_STORE = 2'd1;
  localparam logic [1:0] ACTION_SIMD = 2'd2;
  localparam logic [1:0] ACTION_RESERVED = 2'd3;
  localparam logic [4:0] LOAD_ELEMENT = 5'd15;
  localparam logic [4:0] STORE_ELEMENT = 5'd5;
  localparam logic [31:0] SETVL_ONE = {3'd0, 7'd0, 4'd0, 5'd18, 13'd0};
  localparam logic [31:0] ADD_ONES = {3'd1, 7'd3, 4'd8, 5'd18, 5'd18, 8'd0};
  localparam logic [31:0] DOUBLE_S0 = {3'd1, 7'd3, 4'd8, 5'd8, 5'd8, 8'd0};
  localparam logic [31:0] SETVL_S0 = {3'd0, 7'd0, 4'd0, 5'd8, 13'd0};
  localparam logic [31:0] REDUCE_SUM_I64 = {3'd3, 7'd3, 4'd10, 5'd6, 13'd0};

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic cmd_valid = 1'b0, cmd_ready, vector_idle, vector_fault;
  logic [511:0] command = '0;
  logic [  1:0] increment;
  logic [NUM_LANES-1:0] vector_valid, vector_ready, vector_write, vector_rsp_valid;
  logic [NUM_LANES-1:0][ADDR_WIDTH-1:0] vector_addr;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] vector_wdata, vector_rdata;
  logic vector_transpose;
  logic [1:0] vector_width;
  logic check_transpose = 1'b0;
  logic [NUM_LANES-1:0] transpose_valid = '0;
  logic [NUM_LANES-1:0][ADDR_WIDTH-1:0] transpose_addr = '0;
  logic [1:0] transpose_width = '0;
  logic mm_valid = 1'b0, mm_ready, mm_write = 1'b0, mm_rsp_valid;
  logic [ADDR_WIDTH-1:0] mm_addr = '0;
  logic [DATA_WIDTH-1:0] mm_wdata = '0, mm_rdata;
  logic sram_read, sram_write, sram_ready, sram_transpose, sram_fault;
  logic [1:0] sram_element_width;
  logic [ADDR_WIDTH-1:0] sram_addr;
  logic [DATA_WIDTH-1:0] sram_wdata, sram_rdata;
  logic [WR_BE_WIDTH-1:0] sram_be;
  logic sram_rsp_valid, sram_rsp_write, write_done;
  req_tag_e sram_tag, sram_rsp_tag, write_tag;
  int unsigned milestones = 0, word_checks = 0, transpose_byte_checks = 0;
  int unsigned reads = 0, writes = 0, mm_contention = 0, reset_pending = 0;

  logic kernel_active = 1'b0, action_valid = 1'b0;
  logic action_ready, action_done, action_fault;
  logic [1:0] action_kind = '0;
  logic [ADDR_WIDTH-1:0] action_addr = '0;
  logic [2:0] action_reg = '0;
  logic [4:0] action_element = '0;
  logic [31:0] action_instruction = '0;
  logic [63:0] scalar_rdata;
  int unsigned kernel_reads = 0, kernel_writes = 0, kernel_completions = 0;
  int unsigned kernel_lane_checks = 0, kernel_neighbor_checks = 0;
  int unsigned kernel_scalar_checks = 0, kernel_fault_checks = 0;

  always #5 clk = ~clk;

  vector_unit #(
    .EnableKernel(1'b1)
  ) u_vector (
    .clk_i(clk),
    .rst_ni(rst_n),
    .cmd_valid_i(cmd_valid),
    .cmd_ready_o(cmd_ready),
    .cmd_payload_i(command),
    .milestone_inc_o(increment),
    .idle_o(vector_idle),
    .fault_o(vector_fault),
    .kernel_active_i(kernel_active),
    .action_valid_i(action_valid),
    .action_ready_o(action_ready),
    .action_kind_i(action_kind),
    .action_addr_i(action_addr),
    .action_reg_i(action_reg),
    .action_element_i(action_element),
    .action_wide_i(1'b1),
    .action_instruction_i(action_instruction),
    .action_done_o(action_done),
    .action_fault_o(action_fault),
    .scalar_rdata_o(scalar_rdata),
    .vec_req_valid_o(vector_valid),
    .vec_req_ready_i(vector_ready),
    .vec_req_is_write_o(vector_write),
    .vec_req_transpose_o(vector_transpose),
    .vec_req_element_width_o(vector_width),
    .vec_req_addr_o(vector_addr),
    .vec_req_wdata_o(vector_wdata),
    .vec_rsp_valid_i(vector_rsp_valid),
    .vec_rsp_rdata_i(vector_rdata),
    .sram_wr_done_i(write_done),
    .sram_wr_tag_i(write_tag)
  );

  sram_arbiter #(
    .BankBusyCycles(1)
  ) u_arbiter (
    .clk_i(clk),
    .rst_ni(rst_n),
    .matrix_req_valid_i(1'b0),
    .matrix_req_ready_o(),
    .matrix_req_is_write_i(1'b0),
    .matrix_req_size_bytes_i('0),
    .matrix_req_addr_i('0),
    .matrix_req_wdata_i('0),
    .matrix_rsp_valid_o(),
    .matrix_rsp_rdata_o(),
    .vec_req_valid_i(check_transpose ? transpose_valid : vector_valid),
    .vec_req_ready_o(vector_ready),
    .vec_req_is_write_i(vector_write),
    .vec_req_transpose_i(check_transpose || vector_transpose),
    .vec_req_element_width_i(check_transpose ? transpose_width : vector_width),
    .vec_req_addr_i(check_transpose ? transpose_addr : vector_addr),
    .vec_req_wdata_i(vector_wdata),
    .vec_rsp_valid_o(vector_rsp_valid),
    .vec_rsp_rdata_o(vector_rdata),
    .mm_req_valid_i(mm_valid),
    .mm_req_ready_o(mm_ready),
    .mm_req_is_write_i(mm_write),
    .mm_req_addr_i(mm_addr),
    .mm_req_wdata_i(mm_wdata),
    .mm_rsp_valid_o(mm_rsp_valid),
    .mm_rsp_rdata_o(mm_rdata),
    .sram_rd_req_o(sram_read),
    .sram_wr_req_o(sram_write),
    .sram_req_ready_i(sram_ready),
    .sram_addr_o(sram_addr),
    .sram_wdata_o(sram_wdata),
    .sram_wr_be_o(sram_be),
    .sram_tag_o(sram_tag),
    .sram_transpose_o(sram_transpose),
    .sram_element_width_o(sram_element_width),
    .sram_rsp_valid_i(sram_rsp_valid),
    .sram_rsp_tag_i(sram_rsp_tag),
    .sram_rsp_is_write_i(sram_rsp_write),
    .sram_rdata_i(sram_rdata),
    .sb_rd_done_o(),
    .sb_rd_tag_o(),
    .sb_wr_done_o(write_done),
    .sb_wr_tag_o(write_tag)
  );

  sram_banked u_sram (
    .clk_i(clk),
    .rst_ni(rst_n),
    .rd_req_i(sram_read),
    .wr_req_i(sram_write),
    .req_ready_o(sram_ready),
    .addr_i(sram_addr),
    .wdata_i(sram_wdata),
    .wr_be_i(sram_be),
    .tag_i(sram_tag),
    .transpose_i(sram_transpose),
    .element_width_i(sram_element_width),
    .rsp_valid_o(sram_rsp_valid),
    .rsp_tag_o(sram_rsp_tag),
    .rsp_is_write_o(sram_rsp_write),
    .rdata_o(sram_rdata),
    .fault_o(sram_fault)
  );

  always @(posedge clk) begin
    if (rst_n) begin
      if (sram_fault) begin
        $fatal(1, "SRAM rejected a request");
      end
      if (kernel_active) begin
        kernel_reads <= kernel_reads + $countones(vector_valid & vector_ready & ~vector_write);
        kernel_writes <= kernel_writes + $countones(vector_valid & vector_ready & vector_write);
        kernel_completions <= kernel_completions + int'(action_done);
        if (increment != 0 || cmd_ready) begin
          $fatal(1, "Kernel action signaled legacy command progress or readiness");
        end
      end
      if (!kernel_active && (|(vector_valid & vector_ready & ~vector_write))) begin
        reads <= reads + 1;
      end
      if (!kernel_active && (|(vector_valid & vector_ready & vector_write))) begin
        writes <= writes + 1;
      end
      if ((|vector_valid) && mm_valid && mm_ready && !(|vector_ready)) begin
        mm_contention <= mm_contention + 1;
      end
      if (increment != 0) begin
        if (increment != 1) begin
          $fatal(1, "Expected a distinct pulse for each milestone");
        end
        if (milestones % 2 == 0) begin
          if (!(|(vector_valid & vector_ready & vector_write)) || writes % NUM_LANES != 3) begin
            $fatal(1, "Issue milestone did not coincide with last write request");
          end
        end else if (!(write_done && write_tag inside {[TagVec0 : TagVec3]}) ||
                     writes % NUM_LANES != 0) begin
          $fatal(1, "Completion milestone did not coincide with tagged write completion");
        end
        milestones <= milestones + 1;
      end
    end
  end

  function automatic logic [31:0] tile_word(int unsigned row, int unsigned word_index);
    return 32'h10203040 + 32'(row * 8003 + word_index * 135353);
  endfunction

  function automatic logic [7:0] panel_byte(int unsigned panel, int unsigned elem_bytes,
                                            int unsigned byte_index);
    int unsigned col, row, src_byte;
    logic [31:0] word_value;
    col = byte_index / (NUM_BANKS * elem_bytes);
    row = (byte_index / elem_bytes) % NUM_BANKS;
    src_byte = panel * BANK_WORD_BYTES + col * elem_bytes + byte_index % elem_bytes;
    word_value = tile_word(row, src_byte / 4);
    return word_value[8*(src_byte%4)+:8];
  endfunction

  task automatic write_row(logic [31:0] addr, logic [DATA_WIDTH-1:0] data);
    mm_valid = 1'b1;
    mm_write = 1'b1;
    mm_addr  = addr;
    mm_wdata = data;
    do @(posedge clk); while (!mm_ready);
    @(negedge clk);
    mm_valid = 1'b0;
  endtask

  task automatic read_row(logic [31:0] addr, output logic [DATA_WIDTH-1:0] data);
    mm_valid = 1'b1;
    mm_write = 1'b0;
    mm_addr  = addr;
    do @(posedge clk); while (!mm_ready);
    @(negedge clk);
    mm_valid = 1'b0;
    do @(posedge clk); while (!mm_rsp_valid);
    data = mm_rdata;
    @(negedge clk);
  endtask

  task automatic issue_command(logic [7:0] op, logic [31:0] addr_a, logic [31:0] addr_b,
                               bit transpose, logic [31:0] instruction = '0, bit use_c = 1'b0,
                               logic [31:0] addr_c = '0);
    command = {
      276'b0, use_c, addr_c, instruction, transpose, DESTINATION, addr_b, addr_a, op, 64'b0, 2'b10
    };
    cmd_valid = 1'b1;
    do @(posedge clk); while (!cmd_ready);
    @(negedge clk);
    cmd_valid = 1'b0;
  endtask

  task automatic wait_done(int unsigned target);
    while (milestones != target && !vector_fault) begin
      @(negedge clk);
    end
    if (vector_fault || !vector_idle) begin
      $fatal(1, "Vector failed before milestone %0d", target);
    end
  endtask

  task automatic check_panel(int unsigned lane, int unsigned panel, int unsigned width_code);
    check_transpose = 1'b1;
    transpose_addr[lane] = TILE_BASE + 32'(panel * BANK_WORD_BYTES);
    transpose_width = 2'(width_code);
    transpose_valid[lane] = 1'b1;
    do @(posedge clk); while (!vector_ready[lane]);
    @(negedge clk);
    transpose_valid = '0;
    do @(posedge clk); while (!(|vector_rsp_valid));
    if (vector_rsp_valid !== (4'b0001 << lane)) begin
      $fatal(1, "Wrong lane response from transpose: %0b", vector_rsp_valid);
    end
    for (int j = 0; j < LANE_BYTES; j++) begin
      if (vector_rdata[lane][8*j+:8] !== panel_byte(
          panel, 1 << (width_code - 1), lane * LANE_BYTES + j
        )) begin
        $fatal(1, "Wrong transpose data lane=%0d panel=%0d width=%0d byte=%0d", lane, panel,
               width_code, j);
      end
      transpose_byte_checks++;
    end
    @(negedge clk);
    check_transpose = 1'b0;
  endtask

  task automatic run_action(logic [1:0] kind, logic [ADDR_WIDTH-1:0] addr = '0,
                            logic [2:0] reg_index = '0, logic [4:0] element_index = '0,
                            logic [31:0] instruction = '0, bit expect_fault = 1'b0);
    int unsigned reads_before, writes_before;
    reads_before = kernel_reads;
    writes_before = kernel_writes;
    action_kind = kind;
    action_addr = addr;
    action_reg = reg_index;
    action_element = element_index;
    action_instruction = instruction;
    action_valid = 1'b1;
    do @(posedge clk); while (!action_ready);
    @(negedge clk);
    action_valid = 1'b0;
    while (!action_done && !action_fault) begin
      if (action_ready) begin
        $fatal(1, "Kernel accepted another action before completing kind %0d", kind);
      end
      @(negedge clk);
    end
    if (expect_fault) begin
      repeat (2) begin
        if (!action_fault || action_done || action_ready || vector_valid != '0 ||
            kernel_reads != reads_before || kernel_writes != writes_before) begin
          $fatal(1, "Illegal kernel action kind=%0d addr=%h did not fault without SRAM traffic",
                 kind, addr);
        end
        @(negedge clk);
      end
      kernel_fault_checks++;
      rst_n = 1'b0;
      repeat (2) @(negedge clk);
      rst_n = 1'b1;
      @(negedge clk);
      if (!action_ready || action_fault || action_done || (|vector_rsp_valid)) begin
        $fatal(1, "Reset did not restore the kernel action interface");
      end
    end else begin
      if (!action_done || action_fault) begin
        $fatal(1, "Kernel action kind=%0d instruction=%h failed", kind, instruction);
      end
      @(negedge clk);
      if (action_done) begin
        $fatal(1, "Kernel action completion lasted more than one cycle");
      end
    end
  endtask

  task automatic check_kernel_actions();
    logic [DATA_WIDTH-1:0] source, destination, actual;
    logic [63:0] values[NUM_LANES];
    int unsigned store_word;

    for (int word_index = 0; word_index < DATA_WIDTH / 64; word_index++) begin
      source[64*word_index+:64] = 64'hfeed_face_0123_4567 ^ 64'(word_index);
      destination[64*word_index+:64] = 64'hdeaf_beef_89ab_cdef ^ 64'(word_index);
    end
    for (int lane = 0; lane < NUM_LANES; lane++) begin
      values[lane] = {32'(lane + 1), 32'(lane)};
      source[lane*LANE_DATA_WIDTH+64*LOAD_ELEMENT+:64] = values[lane];
    end
    write_row(KERNEL_SOURCE, source);
    write_row(KERNEL_DESTINATION, destination);

    kernel_active = 1'b1;
    run_action(ACTION_LOAD, KERNEL_SOURCE, 3'd6, LOAD_ELEMENT);
    run_action(ACTION_STORE, KERNEL_DESTINATION, 3'd6, STORE_ELEMENT);
    read_row(KERNEL_DESTINATION, actual);
    for (int word_index = 0; word_index < DATA_WIDTH / 64; word_index++) begin
      store_word = word_index % (LANE_DATA_WIDTH / 64);
      if (store_word == STORE_ELEMENT) begin
        if (actual[64*word_index+:64] !== values[word_index/(LANE_DATA_WIDTH/64)]) begin
          $fatal(1, "Kernel wide load/store corrupted destination word %0d", word_index);
        end
        kernel_lane_checks++;
      end else begin
        if (actual[64*word_index+:64] !== destination[64*word_index+:64]) begin
          $fatal(1, "Kernel wide store modified neighboring word %0d", word_index);
        end
        kernel_neighbor_checks++;
      end
    end

    // Set the active length to four before summing V6 into S2.
    run_action(ACTION_SIMD, .instruction(SETVL_ONE));
    run_action(ACTION_SIMD, .instruction(ADD_ONES));
    run_action(ACTION_SIMD, .instruction(DOUBLE_S0));
    run_action(ACTION_SIMD, .instruction(SETVL_S0));
    run_action(ACTION_SIMD, .instruction(REDUCE_SUM_I64));
    if (scalar_rdata !== 64'd4) begin
      $fatal(1, "Wrong kernel scalar result from S0: %h", scalar_rdata);
    end
    kernel_scalar_checks++;
    action_reg = 3'd2;
    @(negedge clk);
    if (scalar_rdata !== 64'h0000_000a_0000_0006) begin
      $fatal(1, "Wrong kernel scalar result from SUM.I64_I64 in S2: %h", scalar_rdata);
    end
    kernel_scalar_checks++;

    run_action(ACTION_LOAD, KERNEL_SOURCE + 32'd8, .expect_fault(1'b1));
    run_action(ACTION_STORE, KERNEL_DESTINATION, .element_index(5'd16), .expect_fault(1'b1));
    run_action(ACTION_RESERVED, .expect_fault(1'b1));
    run_action(ACTION_SIMD, .instruction(32'he000_0000), .expect_fault(1'b1));
    run_action(ACTION_SIMD, .instruction(SETVL_ONE));
    kernel_active = 1'b0;

    if (kernel_reads != 8 || kernel_writes != 4 || kernel_completions != 8 ||
        kernel_lane_checks != 4 || kernel_neighbor_checks != 60 || kernel_scalar_checks != 2 ||
        kernel_fault_checks != 4) begin
      $fatal(1, "Unexpected kernel regression counts");
    end
  endtask

  initial begin
    logic [DATA_WIDTH-1:0] data;
    logic [31:0] expected;
    int unsigned missing_stall = 0, missing_reset = 0;
    void'($value$plusargs("missing_stall=%d", missing_stall));
    void'($value$plusargs("missing_reset=%d", missing_reset));
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    for (int row = 0; row < NUM_BANKS; row++) begin
      for (int j = 0; j < ROW_BYTES / 4; j++) begin
        data[32*j+:32] = tile_word(row, j);
      end
      write_row(TILE_BASE + 32'(row * ROW_BYTES), data);
    end
    for (int j = 0; j < ROW_BYTES / 4; j++) begin
      data[32*j+:32] = 32'(j * 71);
    end
    write_row(SOURCE_B, data);
    check_panel(2, 7, 1);
    check_panel(3, 15, 2);
    check_panel(1, PANEL, 3);

    issue_command(8'd1, TILE_BASE + 32'(PANEL * BANK_WORD_BYTES), SOURCE_B, 1'b1);
    if (missing_stall == 0) begin
      read_row(SOURCE_B, data);
    end
    wait_done(2);
    read_row(DESTINATION, data);
    for (int j = 0; j < ROW_BYTES / 4; j++) begin
      expected = tile_word(j % LANE_WORDS, PANEL * 4 + j / LANE_WORDS) + 32'(j * 71);
      if (data[32*j+:32] !== expected) begin
        $fatal(1, "ADD result mismatch at word %0d expected=%08h actual=%08h", j, expected,
               data[32*j+:32]);
      end
      word_checks++;
    end

    issue_command(8'd2, DESTINATION, SOURCE_B, 1'b0, SUB_WORD);
    wait_done(4);
    read_row(DESTINATION, data);
    for (int j = 0; j < ROW_BYTES / 4; j++) begin
      expected = tile_word(j % LANE_WORDS, PANEL * 4 + j / LANE_WORDS);
      if (data[32*j+:32] !== expected) begin
        $fatal(1, "Generic SUB result mismatch at word %0d", j);
      end
      word_checks++;
    end

    write_row(FLOAT_A, {(ROW_BYTES / 4) {32'h40000000}});
    write_row(FLOAT_B, {(ROW_BYTES / 4) {32'h40400000}});
    write_row(FLOAT_C, {(ROW_BYTES / 4) {32'h40800000}});
    issue_command(8'd2, FLOAT_A, FLOAT_B, 1'b0, FMA_WORD, 1'b1, FLOAT_C);
    wait_done(6);
    read_row(DESTINATION, data);
    for (int j = 0; j < ROW_BYTES / 4; j++) begin
      if (data[32*j+:32] !== 32'h41200000) begin
        $fatal(1, "Generic FMA result mismatch at word %0d", j);
      end
      word_checks++;
    end

    issue_command(8'd255, SOURCE_B, SOURCE_B, 1'b0);
    repeat (2) @(negedge clk);
    if (!vector_fault || !vector_idle || cmd_ready || vector_valid != '0 || increment != 0) begin
      $fatal(1, "Invalid operation did not enter an inactive fault state");
    end
    rst_n = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    #1;
    if (!vector_idle || !cmd_ready || vector_fault) begin
      $fatal(1, "Reset did not clear the Vector fault");
    end
    @(negedge clk);
    issue_command(8'd2, SOURCE_B, SOURCE_B, 1'b0, 32'he0000000);
    do @(negedge clk); while (!vector_fault);
    if (!vector_idle || cmd_ready || vector_valid != '0 || increment != 0 ||
        writes != 12 || milestones != 6) begin
      $fatal(1, "Invalid SIMD word left active work, a write, or progress");
    end
    read_row(DESTINATION, data);
    if (data !== {(ROW_BYTES / 4) {32'h41200000}}) begin
      $fatal(1, "Invalid SIMD word modified its destination");
    end
    rst_n = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    if (missing_reset == 0) begin
      issue_command(8'd1, SOURCE_B, SOURCE_B, 1'b0);
      do @(posedge clk); while (!(|(vector_valid & vector_ready)));
      @(negedge clk);
      if (vector_idle || reads != 37) begin
        $fatal(1, "Reset test did not reach the first of four Vector lane reads");
      end
      reset_pending++;
      rst_n = 1'b0;
      repeat (2) @(negedge clk);
      rst_n = 1'b1;
      repeat (5) @(negedge clk);
      if (!vector_idle || vector_fault || (|vector_rsp_valid)) begin
        $fatal(1, "Reset left Vector activity or a stale read response");
      end
    end
    if (mm_contention == 0) begin
      $fatal(1, "MISSING_STALL: Memory Manager never blocked a valid Vector request");
    end
    if (reset_pending == 0) begin
      $fatal(1, "MISSING_RESET: no accepted Vector read was reset in flight");
    end
    if (word_checks != 384 || transpose_byte_checks != 384 || reads != 37 || writes != 12 ||
        milestones != 6) begin
      $fatal(1, "Unexpected Vector regression counts");
    end
    check_kernel_actions();
    $display({"RESULT status=PASS word_checks=%0d transpose_byte_checks=%0d ",
              "reads=%0d writes=%0d milestones=%0d mm_contention=%0d reset_pending=%0d ",
              "kernel_reads=%0d kernel_writes=%0d kernel_completions=%0d ",
              "kernel_lane_checks=%0d kernel_neighbor_checks=%0d ",
              "kernel_scalar_checks=%0d kernel_fault_checks=%0d"}, word_checks,
               transpose_byte_checks, reads, writes, milestones, mm_contention, reset_pending,
               kernel_reads, kernel_writes, kernel_completions, kernel_lane_checks,
               kernel_neighbor_checks, kernel_scalar_checks, kernel_fault_checks);
    $finish;
  end

  initial begin
    #100000;
    $fatal(1, "Vector watchdog expired");
  end
endmodule
