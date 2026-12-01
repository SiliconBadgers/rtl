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

  always #5 clk = ~clk;

  vector_unit u_vector (
    .clk_i(clk),
    .rst_ni(rst_n),
    .cmd_valid_i(cmd_valid),
    .cmd_ready_o(cmd_ready),
    .cmd_payload_i(command),
    .milestone_inc_o(increment),
    .idle_o(vector_idle),
    .fault_o(vector_fault),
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
      if (|(vector_valid & vector_ready & ~vector_write)) begin
        reads <= reads + 1;
      end
      if (|(vector_valid & vector_ready & vector_write)) begin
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
    $display({"RESULT status=PASS word_checks=%0d transpose_byte_checks=%0d ",
              "reads=%0d writes=%0d milestones=%0d mm_contention=%0d reset_pending=%0d"},
               word_checks, transpose_byte_checks, reads, writes, milestones, mm_contention,
               reset_pending);
    $finish;
  end

  initial begin
    #100000;
    $fatal(1, "Vector watchdog expired");
  end
endmodule
