module sram_banked_tb;
  timeunit 1ns; timeprecision 1ps;

  import sram_arbiter_pkg::*;

  localparam int unsigned NUM_TEST_TILES = 3;
  localparam int unsigned TILE_BYTES = NUM_BANKS * ROW_BYTES;

  typedef enum logic [1:0] {
    ElementReserved = 2'd0,
    Element8 = 2'd1,
    Element16 = 2'd2,
    Element32 = 2'd3
  } elem_width_e;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic sram_rd_req_o;
  logic sram_wr_req_o;
  logic sram_req_ready_i;
  logic [ADDR_WIDTH-1:0] sram_addr_o;
  logic [DATA_WIDTH-1:0] sram_wdata_o;
  logic [WR_BE_WIDTH-1:0] sram_wr_be_o;
  req_tag_e sram_tag_o;
  logic sram_transpose_o;
  elem_width_e sram_element_width_o;
  logic sram_rsp_valid_i;
  req_tag_e sram_rsp_tag_i;
  logic sram_rsp_is_write_i;
  logic [DATA_WIDTH-1:0] sram_rdata_i;
  logic bank_fault_o;

  // This model addresses logical bytes only; it never uses the endpoint's bank map.
  byte unsigned reference_memory[int unsigned];
  int unsigned tile_bases[NUM_TEST_TILES];
  int pending_delay;
  req_tag_e pending_tag;
  bit pending_write;
  bit pending_transpose;
  int unsigned pending_address;
  elem_width_e pending_width;
  logic [DATA_WIDTH-1:0] pending_data;
  logic [WR_BE_WIDTH-1:0] pending_enables;
  logic [DATA_WIDTH-1:0] pending_expected;
  bit last_accepted;
  int unsigned seed;
  int unsigned random_state;
  int unsigned cycles;
  int unsigned accepted;
  int unsigned reads;
  int unsigned writes;
  int unsigned byte_checks;
  int unsigned transpose_count[4];
  int unsigned matrix_transpose;
  logic [NUM_BANKS-1:0] observed_rotations;
  int unsigned prefix_writes;
  int unsigned vector_writes;
  int unsigned boundary_reads;
  int unsigned busy_stalls;
  int unsigned fault_cases;
  int unsigned complete_accept;
  int unsigned reset_transpose_first;
  int unsigned reset_transpose_second;
  int unsigned reset_write;
  int unsigned forwarding;
  int unsigned vector_reads;
  bit inject_wrong_data;
  bit inject_timeout;
  bit missing_reset;
  bit missing_stall;

  sram_banked u_sram_banked (
    .clk_i,
    .rst_ni,
    .rd_req_i(sram_rd_req_o),
    .wr_req_i(sram_wr_req_o),
    .req_ready_o(sram_req_ready_i),
    .addr_i(sram_addr_o),
    .wdata_i(sram_wdata_o),
    .wr_be_i(sram_wr_be_o),
    .tag_i(sram_tag_o),
    .transpose_i(sram_transpose_o),
    .element_width_i(sram_element_width_o),
    .rsp_valid_o(sram_rsp_valid_i),
    .rsp_tag_o(sram_rsp_tag_i),
    .rsp_is_write_o(sram_rsp_is_write_i),
    .rdata_o(sram_rdata_i),
    .fault_o(bank_fault_o)
  );

  always #5 clk_i <= ~clk_i;

  RequestStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni || bank_fault_o)
      (sram_rd_req_o || sram_wr_req_o) && !sram_req_ready_i |=>
      $stable(
    {
      sram_rd_req_o,
      sram_wr_req_o,
      sram_addr_o,
      sram_wdata_o,
      sram_wr_be_o,
      sram_tag_o,
      sram_transpose_o,
      sram_element_width_o
    }
  ));

  function automatic int unsigned random_word();
    random_state ^= random_state << 13;
    random_state ^= random_state >> 17;
    random_state ^= random_state << 5;
    return random_state;
  endfunction

  function automatic byte unsigned reference_byte(input int unsigned address);
    if (reference_memory.exists(address) == 0) begin
      $fatal(1, "UNINITIALIZED_REFERENCE address=%0h", address);
    end
    return reference_memory[address];
  endfunction

  function automatic logic [DATA_WIDTH-1:0] reference_read(
    input int unsigned address, input bit transpose, input elem_width_e width);
    logic [DATA_WIDTH-1:0] result;
    int unsigned scalar_bytes;
    int unsigned tile_base;
    int unsigned panel_byte;
    result = '0;
    if (!transpose) begin
      for (int index = 0; index < ROW_BYTES; index++) begin
        result[8*index+:8] = reference_byte(address + index);
      end
    end else begin
      scalar_bytes = 1 << (int'(width) - 1);
      tile_base = (address / TILE_BYTES) * TILE_BYTES;
      panel_byte = address - tile_base;
      for (int column = 0; column < BANK_WORD_BYTES / scalar_bytes; column++) begin
        for (int row = 0; row < NUM_BANKS; row++) begin
          for (int index = 0; index < scalar_bytes; index++) begin
            result[8*((column*NUM_BANKS+row)*scalar_bytes+index)+:8] = reference_byte(
              tile_base + ROW_BYTES * row + panel_byte + scalar_bytes * column + index);
          end
        end
      end
    end
    return result;
  endfunction

  task automatic clear_requests();
    sram_rd_req_o = 1'b0;
    sram_wr_req_o = 1'b0;
    sram_addr_o = '0;
    sram_wdata_o = '0;
    sram_wr_be_o = '0;
    sram_tag_o = TagMm;
    sram_transpose_o = 1'b0;
    sram_element_width_o = ElementReserved;
  endtask

  task automatic request(input req_tag_e tag, input bit is_write, input int unsigned address,
                         input bit transpose = 1'b0, input elem_width_e width = ElementReserved,
                         input int unsigned size_bytes = ROW_BYTES,
                         input int unsigned start_byte = 0);
    sram_rd_req_o = !is_write;
    sram_wr_req_o = is_write;
    sram_addr_o = address;
    sram_tag_o = tag;
    sram_transpose_o = transpose;
    sram_element_width_o = width;
    for (int unsigned index = 0; index < ROW_BYTES; index++) begin
      sram_wdata_o[8*index+:8] = 8'(random_word());
      sram_wr_be_o[index] = is_write && index >= start_byte && index < start_byte + size_bytes;
    end
  endtask

  // Inspect the response before its completion edge. Model a retiring write
  // before predicting data for a read accepted on that edge.
  task automatic step();
    bit due;
    bit available;
    bit accepting;
    logic [DATA_WIDTH-1:0] expected_data;

    @(negedge clk_i);
    #1;
    if (bank_fault_o !== 1'b0) begin
      $fatal(1, "UNEXPECTED_FAULT cycle=%0d", cycles);
    end
    due = pending_delay == 1;
    available = pending_delay != 2;
    accepting = available && (sram_rd_req_o || sram_wr_req_o);
    if (sram_req_ready_i !== available) begin
      $fatal(1, "READY_MISMATCH cycle=%0d remaining=%0d", cycles, pending_delay);
    end
    if (sram_rsp_valid_i !== due) begin
      $fatal(1, "RESPONSE_TIMING cycle=%0d remaining=%0d", cycles, pending_delay);
    end
    if (due) begin
      if (sram_rsp_tag_i !== pending_tag || sram_rsp_is_write_i !== pending_write) begin
        $fatal(1, "RESPONSE_METADATA cycle=%0d", cycles);
      end
      if (pending_write) begin
        for (int index = 0; index < ROW_BYTES; index++) begin
          if (pending_enables[index]) begin
            reference_memory[pending_address+index] = pending_data[8*index+:8];
          end
        end
        writes++;
        if (pending_tag == TagMatrix && pending_enables != '1) begin
          prefix_writes++;
        end
        if (pending_tag inside {[TagVec0 : TagVec3]}) begin
          vector_writes++;
        end
      end else begin
        expected_data = pending_expected;
        if (inject_wrong_data) begin
          expected_data[0]  = !expected_data[0];
          inject_wrong_data = 0;
        end
        for (int index = 0; index < ROW_BYTES; index++) begin
          if (sram_rdata_i[8*index+:8] !== expected_data[8*index+:8]) begin
            $fatal(1, "BYTE_MISMATCH cycle=%0d tag=%0d transpose=%0d byte=%0d", cycles,
                   pending_tag, pending_transpose, index);
          end
          byte_checks++;
        end
        reads++;
        if (pending_tag inside {[TagVec0 : TagVec3]}) begin
          vector_reads++;
        end
        if (pending_transpose) begin
          transpose_count[int'(pending_width)]++;
          if (pending_tag == TagMatrix) begin
            matrix_transpose++;
          end
        end else if (pending_tag == TagMm) begin
          observed_rotations[(pending_address/ROW_BYTES)%NUM_BANKS] = 1'b1;
        end
        if (pending_address >= SRAM_BYTES - TILE_BYTES) begin
          boundary_reads++;
        end
      end
    end
    if (due && accepting) begin
      complete_accept++;
      if (pending_write && sram_rd_req_o && !sram_transpose_o &&
          pending_address == sram_addr_o / ROW_BYTES * ROW_BYTES) begin
        forwarding++;
      end
    end
    if (!available && (sram_rd_req_o || sram_wr_req_o)) begin
      busy_stalls++;
    end

    @(posedge clk_i);
    cycles++;
    last_accepted = accepting;
    if (accepting) begin
      pending_delay = sram_transpose_o ? 2 : 1;
      pending_tag = sram_tag_o;
      pending_write = sram_wr_req_o;
      pending_transpose = sram_transpose_o;
      pending_address = sram_transpose_o ? sram_addr_o : sram_addr_o / ROW_BYTES * ROW_BYTES;
      pending_width = sram_element_width_o;
      pending_data = sram_wdata_o;
      pending_enables = sram_wr_be_o;
      if (!pending_write) begin
        pending_expected = reference_read(pending_address, pending_transpose, pending_width);
      end
      accepted++;
    end else if (pending_delay > 0) begin
      pending_delay--;
    end
    #1;
    if (bank_fault_o !== 1'b0) begin
      $fatal(1, "FAULT_AFTER_EDGE cycle=%0d", cycles);
    end
  endtask

  task automatic drain();
    clear_requests();
    while (pending_delay > 0) begin
      step();
    end
  endtask

  task automatic transaction(input req_tag_e tag, input bit is_write, input int unsigned address,
                             input bit transpose = 1'b0, input elem_width_e width = ElementReserved,
                             input int unsigned size_bytes = ROW_BYTES,
                             input int unsigned start_byte = 0);
    request(tag, is_write, address, transpose, width, size_bytes, start_byte);
    step();
    if (!last_accepted) begin
      $fatal(1, "TRANSACTION_NOT_ACCEPTED tag=%0d", tag);
    end
    clear_requests();
  endtask

  task automatic reset_fixture();
    @(negedge clk_i);
    rst_ni = 1'b0;
    clear_requests();
    pending_delay = 0;
    last_accepted = 0;
    #1;
    if ({sram_rsp_valid_i, sram_req_ready_i, bank_fault_o} !== '0) begin
      $fatal(1, "RESET_OUTPUTS");
    end
    @(posedge clk_i);
    #1;
    rst_ni = 1'b1;
  endtask

  task automatic expect_fault();
    @(negedge clk_i);
    if (sram_req_ready_i !== 1'b1 || sram_rsp_valid_i !== 1'b0) begin
      $fatal(1, "FAULT_TEST_NOT_IDLE");
    end
    @(posedge clk_i);
    #1;
    if ({bank_fault_o, sram_req_ready_i, sram_rsp_valid_i} !== 3'b100) begin
      $fatal(1, "INVALID_REQUEST_NOT_REJECTED");
    end
    clear_requests();
    @(posedge clk_i);
    #1;
    if ({bank_fault_o, sram_req_ready_i, sram_rsp_valid_i} !== 3'b100) begin
      $fatal(1, "FAULT_NOT_STICKY");
    end
    fault_cases++;
    reset_fixture();
  endtask

  initial begin : run_test
    int unsigned row_address;
    int unsigned prefix_size;
    seed = 1;
    void'($value$plusargs("seed=%d", seed));
    random_state = seed + 1;
    void'($value$plusargs("inject_wrong_data=%d", inject_wrong_data));
    void'($value$plusargs("inject_timeout=%d", inject_timeout));
    void'($value$plusargs("missing_reset=%d", missing_reset));
    void'($value$plusargs("missing_stall=%d", missing_stall));
    cycles = 0;
    accepted = 0;
    reads = 0;
    writes = 0;
    byte_checks = 0;
    observed_rotations = '0;
    prefix_writes = 0;
    vector_writes = 0;
    boundary_reads = 0;
    busy_stalls = 0;
    fault_cases = 0;
    complete_accept = 0;
    reset_transpose_first = 0;
    reset_transpose_second = 0;
    reset_write = 0;
    forwarding = 0;
    matrix_transpose = 0;
    for (int width = 0; width < 4; width++) begin
      transpose_count[width] = 0;
    end
    vector_reads  = 0;
    tile_bases[0] = 0;
    tile_bases[1] = 7 * TILE_BYTES;
    tile_bases[2] = SRAM_BYTES - TILE_BYTES;
    clear_requests();
    reset_fixture();
    if (inject_timeout) begin
      forever begin
        step();
      end
    end

    // Initialize every source byte through the Memory port before any read.
    for (int tile = 0; tile < NUM_TEST_TILES; tile++) begin
      for (int row = 0; row < NUM_BANKS; row++) begin
        transaction(TagMm, 1, tile_bases[tile] + ROW_BYTES * row);
      end
    end
    for (int tile = 0; tile < NUM_TEST_TILES; tile++) begin
      for (int row = 0; row < NUM_BANKS; row++) begin
        transaction(TagMm, 0, tile_bases[tile] + ROW_BYTES * row);
      end
    end

    // Matrix prefixes and Vector slices exercise byte enables at every
    // diagonal rotation. Full-row reads detect changes to disabled bytes.
    for (int row = 0; row < NUM_BANKS; row++) begin
      row_address = tile_bases[1] + ROW_BYTES * row;
      for (int length_case = 0; length_case < 5; length_case++) begin
        case (length_case)
          0: prefix_size = 1;
          1: prefix_size = 15;
          2: prefix_size = 16;
          3: prefix_size = 17;
          default: prefix_size = ROW_BYTES - 1;
        endcase
        transaction(TagMatrix, 1, row_address, 0, ElementReserved, prefix_size);
        transaction(TagMm, 0, row_address);
      end
      for (int unsigned lane = 0; lane < NUM_LANES; lane++) begin
        transaction(vec_lane_tag(LANE_IDX_BITS'(lane)), 1, row_address + lane * LANE_BYTES, 0,
                    ElementReserved, LANE_BYTES, lane * LANE_BYTES);
        transaction(TagMm, 0, row_address);
        transaction(vec_lane_tag(LANE_IDX_BITS'(lane)), 0, row_address + lane * LANE_BYTES);
      end
    end
    drain();

    for (int tile = 0; tile < NUM_TEST_TILES; tile++) begin
      for (int width = 1; width <= 3; width++) begin
        for (int panel = 0; panel < NUM_BANKS; panel++) begin
          transaction(TagMatrix, 0, tile_bases[tile] + BANK_WORD_BYTES * panel, 1,
                      elem_width_e'(width));
          drain();
        end
      end
    end

    // A row response can retire as a transpose is accepted. The next row
    // request waits through the transpose bubble and is accepted at completion.
    transaction(TagMm, 0, 0);
    transaction(TagMatrix, 0, BANK_WORD_BYTES * 3, 1, Element16);
    if (!missing_stall) begin
      request(TagVec2, 0, ROW_BYTES * 7 + 2 * LANE_BYTES);
      step();
      if (last_accepted || pending_delay != 1 || !sram_rd_req_o) begin
        $fatal(1, "MISSING_STALL");
      end
      step();
      if (!last_accepted) begin
        $fatal(1, "STALLED_REQUEST_NOT_ACCEPTED");
      end
      clear_requests();
    end
    drain();

    if (!missing_reset) begin
      transaction(TagMatrix, 0, tile_bases[2] + BANK_WORD_BYTES * 31, 1, Element32);
      if (pending_delay != 2 || !last_accepted || !pending_transpose) begin
        $fatal(1, "RESET_FIRST_PHASE_NOT_OBSERVED");
      end
      reset_transpose_first++;
      reset_fixture();
      transaction(TagMatrix, 0, tile_bases[2] + BANK_WORD_BYTES * 30, 1, Element8);
      clear_requests();
      step();
      if (pending_delay != 1 || last_accepted || !pending_transpose) begin
        $fatal(1, "RESET_SECOND_PHASE_NOT_OBSERVED");
      end
      reset_transpose_second++;
      reset_fixture();
      transaction(TagVec3, 1, tile_bases[2] + ROW_BYTES * 31 + 3 * LANE_BYTES, 0, ElementReserved,
                  LANE_BYTES, 3 * LANE_BYTES);
      if (pending_delay != 1 || !pending_write || !last_accepted) begin
        $fatal(1, "RESET_WRITE_NOT_OBSERVED");
      end
      reset_write++;
      reset_fixture();
    end

    // Re-read committed data after cancellation, then forward a new write into
    // a read accepted on that write's completion edge.
    transaction(TagMm, 0, tile_bases[2] + ROW_BYTES * 31);
    transaction(TagMm, 1, tile_bases[2] + ROW_BYTES * 31);
    transaction(TagMm, 0, tile_bases[2] + ROW_BYTES * 31);
    drain();
    transaction(TagMatrix, 0, tile_bases[2] + BANK_WORD_BYTES * 31, 1, Element32);
    drain();
    clear_requests();
    step();
    if (reset_transpose_first != 1 || reset_transpose_second != 1 || reset_write != 1) begin
      $fatal(1, "MISSING_RESET first=%0d second=%0d write=%0d", reset_transpose_first,
             reset_transpose_second, reset_write);
    end
    if (busy_stalls == 0) begin
      $fatal(1, "MISSING_STALL busy=%0d", busy_stalls);
    end
    if (observed_rotations !== '1 || prefix_writes != 160 || vector_writes != 128 ||
        boundary_reads == 0 || complete_accept == 0 || forwarding == 0 ||
        vector_reads < 128 || matrix_transpose < 288) begin
      $fatal(1, "MISSING_SCENARIO rotations=%h vector=%0d matrix=%0d", observed_rotations,
             vector_reads, matrix_transpose);
    end
    for (int width = 1; width <= 3; width++) begin
      if (transpose_count[width] < 96) begin
        $fatal(1, "MISSING_WIDTH width=%0d count=%0d", width, transpose_count[width]);
      end
    end

    request(TagMm, 0, SRAM_BYTES);
    expect_fault();
    request(TagMm, 1, 1);
    expect_fault();
    request(TagVec1, 0, 0);
    expect_fault();
    request(TagVec1, 0, LANE_BYTES + 1);
    expect_fault();
    request(req_tag_e'('1), 0, 0);
    expect_fault();
    request(TagMm, 0, 0);
    sram_wr_req_o = 1'b1;
    expect_fault();
    request(TagMatrix, 1, 0, 1, Element16);
    expect_fault();
    request(TagMatrix, 0, ROW_BYTES, 1, Element16);
    expect_fault();
    request(TagMatrix, 0, 1, 1, Element16);
    expect_fault();
    request(TagMatrix, 0, 0, 1, ElementReserved);
    expect_fault();
    transaction(TagMm, 0, 0);
    drain();

    $display({"RESULT status=PASS seed=%0d cycles=%0d accepted=%0d reads=%0d writes=%0d ",
              "byte_checks=%0d transpose8=%0d transpose16=%0d transpose32=%0d ",
              "vector_reads=%0d matrix_transpose=%0d row_rotations=%0d ",
              "prefix_writes=%0d vector_writes=%0d boundary_reads=%0d busy_stalls=%0d ",
              "complete_accept=%0d reset_transpose_first=%0d reset_transpose_second=%0d ",
              "reset_write=%0d forwarding=%0d fault_cases=%0d"}, seed, cycles, accepted, reads,
               writes, byte_checks, transpose_count[1], transpose_count[2], transpose_count[3],
               vector_reads, matrix_transpose, $countones(observed_rotations), prefix_writes,
               vector_writes, boundary_reads, busy_stalls, complete_accept, reset_transpose_first,
               reset_transpose_second, reset_write, forwarding, fault_cases);
    $finish;
  end

  initial begin : watchdog
    #1000000;
    $fatal(1, "TESTBENCH_TIMEOUT");
  end
endmodule
