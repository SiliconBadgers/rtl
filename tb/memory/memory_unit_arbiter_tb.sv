module memory_unit_arbiter_tb;
  timeunit 1ns; timeprecision 1ps;

  import sram_arbiter_pkg::*;

  localparam int unsigned MODEL_BYTES = 32768;
  localparam int unsigned MAX_CYCLES = 30000;
  localparam int unsigned COMPUTE_BASE = 32 * ROW_BYTES;
  localparam int unsigned SOURCES = NUM_LANES + 2;
  localparam int unsigned COMPUTE_END = MODEL_BYTES;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic cmd_valid_i = 1'b0;
  logic cmd_ready_o;
  logic [127:0] cmd_i = '0;
  logic [1:0] scoreboard_increment_o;
  logic busy_o;
  logic mu_fault;
  logic mu_wvalid_o;
  logic [27:0] mu_waddr_o;
  logic [511:0] mu_wdata_o;
  logic mu_wready_i = 1'b0;
  logic mu_bvalid_i = 1'b0;
  logic mu_bready_o;
  logic mu_arvalid_o;
  logic [27:0] mu_araddr_o;
  logic mu_arready_i = 1'b0;
  logic mu_rvalid_i = 1'b0;
  logic [511:0] mu_rdata_i = '0;
  logic mu_rready_o;
  logic mm_req_valid;
  logic mm_req_ready;
  logic mm_req_is_write;
  logic [31:0] mm_req_addr;
  logic [4095:0] mm_req_wdata;
  logic mm_rsp_valid;
  logic [4095:0] mm_rsp_rdata;
  logic matrix_req_valid = 1'b0;
  logic matrix_req_ready;
  logic matrix_req_is_write = 1'b0;
  logic [9:0] matrix_req_size_bytes = 10'd97;
  logic [31:0] matrix_req_addr = COMPUTE_BASE;
  logic [4095:0] matrix_req_wdata = '0;
  logic matrix_rsp_valid;
  logic [4095:0] matrix_rsp_rdata;
  logic [NUM_LANES-1:0] vec_req_valid = '0;
  logic [NUM_LANES-1:0] vec_req_ready;
  logic [NUM_LANES-1:0] vec_req_is_write = '0;
  logic [NUM_LANES-1:0][ADDR_WIDTH-1:0] vec_req_addr = '0;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] vec_req_wdata = '0;
  logic [NUM_LANES-1:0] vec_rsp_valid;
  logic [NUM_LANES-1:0][LANE_DATA_WIDTH-1:0] vec_rsp_rdata;
  logic sram_rd_req;
  logic sram_wr_req;
  logic sram_req_ready;
  logic endpoint_ready;
  logic endpoint_fault;
  logic sram_permit = 1'b0;
  bit fixture_mode = 1;
  logic fixture_valid = 1'b0;
  logic fixture_write = 1'b0;
  logic [31:0] fixture_address = '0;
  logic [4095:0] fixture_data = '0;
  logic arb_mm_valid;
  logic arb_mm_ready;
  logic arb_mm_write;
  logic [31:0] arb_mm_address;
  logic [4095:0] arb_mm_data;
  bit last_fixture_accept;
  logic [31:0] sram_addr;
  logic [4095:0] sram_wdata;
  logic [511:0] sram_wr_be;
  req_tag_e sram_tag;
  logic sram_transpose;
  logic [1:0] sram_element_width;
  logic sram_rsp_valid;
  req_tag_e sram_rsp_tag;
  logic sram_rsp_is_write;
  logic [4095:0] sram_rdata;

  byte unsigned hbm_memory[MODEL_BYTES];
  // Logical committed bytes, updated from client requests without bank-address equations.
  byte unsigned sram_memory[MODEL_BYTES];
  byte unsigned expected_hbm[MODEL_BYTES];
  byte unsigned expected_sram[MODEL_BYTES];
  bit sram_pending = 0;
  bit sram_pending_write;
  bit sram_pending_fixture;
  logic [4095:0] sram_pending_expected;
  int unsigned sram_pending_address;
  int sram_pending_source;
  logic [4095:0] sram_pending_data;
  logic [511:0] sram_pending_enables;
  bit hbm_pending = 0;
  bit hbm_pending_write;
  int unsigned hbm_pending_address;
  int unsigned hbm_delay;
  logic [511:0] hbm_pending_data;
  bit background_enabled = 0;
  bit active_command = 0;
  bit command_store;
  int unsigned command_hbm;
  int unsigned command_sram;
  int unsigned command_length;
  int unsigned command_milestones;
  int unsigned command_sram_reads;
  int unsigned command_sram_writes;
  bit last_cmd_accept;
  int unsigned seed = 1;
  int unsigned random_state;
  int unsigned cycles = 0;
  int unsigned commands = 0;
  int unsigned milestones = 0;
  int unsigned hbm_reads = 0;
  int unsigned hbm_writes = 0;
  int unsigned mm_reads = 0;
  int unsigned mm_writes = 0;
  int unsigned sram_stalls = 0;
  int unsigned mm_stalls = 0;
  int unsigned mm_contention = 0;
  int unsigned compute_grants = 0;
  int unsigned matrix_grants = 0;
  int unsigned vector_grants = 0;
  int unsigned vector_reads[NUM_LANES] = '{default: 0};
  int unsigned vector_writes[NUM_LANES] = '{default: 0};
  int unsigned byte_checks = 0;
  int unsigned forced_mm_stalls = 3;
  int unsigned fixture_init_rows = 0;
  int unsigned fixture_readback_rows = 0;
  int unsigned matrix_prefix_writes = 0;
  logic sb_rd_done;
  req_tag_e sb_rd_tag;
  logic sb_wr_done;
  req_tag_e sb_wr_tag;

  memory_unit #(
    .CounterWidth(8),
    .CommandWidth(128),
    .HbmDataWidth(512)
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
    .mu_berror_i(1'b0),
    .mu_bready_o,
    .mu_arvalid_o,
    .mu_araddr_o,
    .mu_arready_i,
    .mu_rvalid_i,
    .mu_rdata_i,
    .mu_rerror_i(1'b0),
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
    .matrix_req_valid_i(matrix_req_valid),
    .matrix_req_ready_o(matrix_req_ready),
    .matrix_req_is_write_i(matrix_req_is_write),
    .matrix_req_size_bytes_i(matrix_req_size_bytes),
    .matrix_req_addr_i(matrix_req_addr),
    .matrix_req_wdata_i(matrix_req_wdata),
    .matrix_rsp_valid_o(matrix_rsp_valid),
    .matrix_rsp_rdata_o(matrix_rsp_rdata),
    .vec_req_valid_i(vec_req_valid),
    .vec_req_ready_o(vec_req_ready),
    .vec_req_is_write_i(vec_req_is_write),
    .vec_req_transpose_i(1'b0),
    .vec_req_element_width_i('0),
    .vec_req_addr_i(vec_req_addr),
    .vec_req_wdata_i(vec_req_wdata),
    .vec_rsp_valid_o(vec_rsp_valid),
    .vec_rsp_rdata_o(vec_rsp_rdata),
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
    .sb_rd_done_o(sb_rd_done),
    .sb_rd_tag_o(sb_rd_tag),
    .sb_wr_done_o(sb_wr_done),
    .sb_wr_tag_o(sb_wr_tag)
  );


  assign arb_mm_valid = fixture_mode ? fixture_valid : mm_req_valid;
  assign arb_mm_write = fixture_mode ? fixture_write : mm_req_is_write;
  assign arb_mm_address = fixture_mode ? fixture_address : mm_req_addr;
  assign arb_mm_data = fixture_mode ? fixture_data : mm_req_wdata;
  assign mm_req_ready = !fixture_mode && arb_mm_ready;
  // Stall injection gates both acceptance and endpoint strobes at the same boundary.
  assign sram_req_ready = endpoint_ready && sram_permit;

  sram_banked u_sram_banked (
    .clk_i,
    .rst_ni,
    .rd_req_i(sram_rd_req && sram_permit),
    .wr_req_i(sram_wr_req && sram_permit),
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

  always #5 clk_i = ~clk_i;

  function automatic int unsigned random_word();
    random_state ^= random_state << 13;
    random_state ^= random_state >> 17;
    random_state ^= random_state << 5;
    return random_state;
  endfunction

  task automatic generate_background();
    if (background_enabled) begin
      if (!matrix_req_valid && cycles % 13 == 0) begin
        matrix_req_valid = 1'b1;
        matrix_req_is_write = matrix_grants % 2 == 0;
        matrix_req_size_bytes = SIZE_WIDTH'(1 + (matrix_grants * 47) % (ROW_BYTES - 1));
        for (int index = 0; index < ROW_BYTES; index++) begin
          matrix_req_wdata[index*8+:8] = 8'(random_word());
        end
      end
      if (vec_req_valid == '0 && cycles % 19 == 0) begin
        // Offer all lanes together so lower-priority lanes remain pending across grants.
        for (int lane = 0; lane < NUM_LANES; lane++) begin
          vec_req_valid[lane] = 1'b1;
          vec_req_is_write[lane] = vector_writes[lane] == vector_reads[lane];
          vec_req_addr[lane] = ADDR_WIDTH'(COMPUTE_BASE + 2 * ROW_BYTES + lane * LANE_BYTES);
          for (int index = 0; index < LANE_BYTES; index++) begin
            vec_req_wdata[lane][index*8+:8] = 8'(random_word());
          end
        end
      end
    end
  endtask

  task automatic check_destination();
    for (int unsigned index = 0; index < command_length; index++) begin
      if (command_store) begin
        if (hbm_memory[command_hbm+index] !== expected_hbm[command_hbm+index]) begin
          $fatal(1, "FINAL_MILESTONE_HBM address=%0h", command_hbm + index);
        end
      end else begin
        if (sram_memory[command_sram+index] !== expected_sram[command_sram+index]) begin
          $fatal(1, "FINAL_MILESTONE_SRAM address=%0h", command_sram + index);
        end
      end
      byte_checks++;
    end
  endtask

  // Drive stimulus before the capture edge. The logical oracle commits writes at
  // their response edge and snapshots reads after any preceding write commits.
  task automatic tick();
    int winner;
    int unsigned address;
    bit is_write;
    bit completing;
    int unsigned lane_offset;
    bit accepted;
    bit hbm_read_accept;
    bit hbm_write_accept;
    bit hbm_complete;
    logic [4095:0] write_data;
    logic [511:0] enables;
    logic [SOURCES-1:0] expected_ready;
    logic [SOURCES-1:0] expected_response;
    logic [511:0] captured_hbm_data;
    int unsigned captured_hbm_address;

    @(negedge clk_i);
    generate_background();
    sram_permit = (random_word() % 4) != 0;
    if (!fixture_mode && mm_req_valid && forced_mm_stalls > 0) begin
      sram_permit = 1'b0;
      forced_mm_stalls--;
    end
    mu_rvalid_i = 1'b0;
    mu_bvalid_i = 1'b0;
    mu_rdata_i  = '0;
    if (hbm_pending) begin
      if (hbm_delay == 0) begin
        mu_bvalid_i = hbm_pending_write;
        mu_rvalid_i = !hbm_pending_write;
        for (int index = 0; index < 64; index++) begin
          mu_rdata_i[index*8+:8] = hbm_memory[hbm_pending_address+index];
        end
      end else begin
        hbm_delay--;
      end
    end
    mu_arready_i = !hbm_pending && (random_word() % 4 != 0);
    mu_wready_i  = !hbm_pending && (random_word() % 4 != 0);
    #1;

    winner = -1;
    address = 0;
    is_write = 0;
    lane_offset = 0;
    completing = sram_pending;
    write_data = '0;
    enables = '0;
    if (arb_mm_valid) begin
      winner = int'(TagMm);
      address = arb_mm_address;
      is_write = arb_mm_write;
      write_data = arb_mm_data;
      enables = '1;
    end else if (matrix_req_valid) begin
      winner = int'(TagMatrix);
      address = matrix_req_addr;
      is_write = matrix_req_is_write;
      write_data = matrix_req_wdata;
      for (int index = 0; index < 512; index++) begin
        enables[index] = index < int'(matrix_req_size_bytes);
      end
    end else begin
      for (int lane = 0; lane < NUM_LANES; lane++) begin
        if (vec_req_valid[lane]) begin
          winner = int'(vec_lane_tag(LANE_IDX_BITS'(lane)));
          address = vec_req_addr[lane];
          is_write = vec_req_is_write[lane];
          lane_offset = lane * LANE_BYTES;
          write_data[lane*LANE_DATA_WIDTH+:LANE_DATA_WIDTH] = vec_req_wdata[lane];
          enables[lane_offset+:LANE_BYTES] = '1;
          break;
        end
      end
    end
    accepted = winner >= 0 && sram_req_ready;
    expected_ready = '0;
    expected_response = '0;
    if (accepted) begin
      expected_ready[winner] = 1'b1;
    end
    if (completing && !sram_pending_write) begin
      expected_response[sram_pending_source] = 1'b1;
    end
    if ({vec_req_ready, matrix_req_ready, arb_mm_ready} !== expected_ready ||
        {vec_rsp_valid, matrix_rsp_valid, mm_rsp_valid} !== expected_response) begin
      $fatal(1, "ARBITER_ROUTE cycle=%0d", cycles);
    end
    if ({sram_wr_req, sram_rd_req} !== {1'(accepted && is_write),
                                                   1'(accepted && !is_write)} ||
        sram_wr_be !== ((accepted && is_write) ? enables : 512'b0) ||
        sram_transpose !== 1'b0) begin
      $fatal(1, "ARBITER_ISSUE cycle=%0d", cycles);
    end
    if (sram_rsp_valid !== completing ||
        (completing && (int'(sram_rsp_tag) != sram_pending_source ||
                        sram_rsp_is_write !== sram_pending_write))) begin
      $fatal(1, "ENDPOINT_COMPLETION cycle=%0d expected=%0b actual=%0b", cycles, completing,
             sram_rsp_valid);
    end
    if (sb_rd_done !== (completing && !sram_pending_write) ||
        sb_wr_done !== (completing && sram_pending_write) ||
        (sb_rd_done && int'(sb_rd_tag) != sram_pending_source) ||
        (sb_wr_done && int'(sb_wr_tag) != sram_pending_source)) begin
      $fatal(1, "ARBITER_SCOREBOARD cycle=%0d", cycles);
    end
    if (accepted) begin
      if (address >= MODEL_BYTES ||
          sram_addr !== ADDR_WIDTH'(address / ROW_BYTES * ROW_BYTES + lane_offset) ||
          int'(sram_tag) != winner) begin
        $fatal(1, "SRAM_ADDRESS_OR_TAG cycle=%0d source=%0d address=%0h", cycles, winner, address);
      end
      for (int index = 0; index < 512; index++) begin
        if (is_write && enables[index] && sram_wdata[index*8+:8] !== write_data[index*8+:8]) begin
          $fatal(1, "SRAM_WRITE_MAPPING source=%0d byte=%0d", winner, index);
        end
      end
    end
    if (completing && !sram_pending_write) begin
      for (int index = 0; index < 512; index++) begin
        if (sram_pending_source == int'(TagMm)) begin
          if (mm_rsp_rdata[index*8+:8] !== sram_pending_expected[index*8+:8]) begin
            $fatal(1, "MM_READ_ROUTE byte=%0d", index);
          end
          if (sram_pending_fixture &&
              mm_rsp_rdata[index*8+:8] !== expected_sram[sram_pending_address+index]) begin
            $fatal(1, "READBACK_BYTE address=%0h", sram_pending_address + index);
          end
          byte_checks++;
        end else if (sram_pending_source == int'(TagMatrix)) begin
          if (matrix_rsp_rdata[index*8+:8] !== sram_pending_expected[index*8+:8]) begin
            $fatal(1, "MATRIX_READ byte=%0d", index);
          end
          byte_checks++;
        end
      end
      if (sram_pending_source >= int'(TagVec0)) begin
        int lane;
        lane = sram_pending_source - int'(TagVec0);
        for (int index = 0; index < LANE_BYTES; index++) begin
          if (vec_rsp_rdata[lane][index*8+:8] !==
              sram_pending_expected[(lane*LANE_BYTES+index)*8+:8]) begin
            $fatal(1, "VECTOR_READ lane=%0d byte=%0d", lane, index);
          end
          byte_checks++;
        end
      end
    end
    if (winner >= 0 && !sram_req_ready) begin
      sram_stalls++;
    end
    if (mm_req_valid && !mm_req_ready) begin
      mm_stalls++;
    end
    if (mm_req_valid && (matrix_req_valid || (|vec_req_valid))) begin
      mm_contention++;
    end
    hbm_read_accept = mu_arvalid_o && mu_arready_i;
    hbm_write_accept = mu_wvalid_o && mu_wready_i;
    hbm_complete = (mu_rvalid_i && mu_rready_o) || (mu_bvalid_i && mu_bready_o);
    captured_hbm_address = 64 * (hbm_write_accept ? int'(mu_waddr_o) : int'(mu_araddr_o));
    captured_hbm_data = mu_wdata_o;
    if (hbm_read_accept && hbm_write_accept) begin
      $fatal(1, "HBM_MULTIPLE_ACCEPTS");
    end
    if ((hbm_read_accept || hbm_write_accept) && captured_hbm_address + 64 > MODEL_BYTES) begin
      $fatal(1, "HBM_MODEL_RANGE address=%0h", captured_hbm_address);
    end
    last_cmd_accept = cmd_valid_i && cmd_ready_o;
    last_fixture_accept = fixture_mode && fixture_valid && arb_mm_ready;

    @(posedge clk_i);
    cycles++;
    if (cycles > MAX_CYCLES) begin
      $fatal(1, "TIMEOUT cycles=%0d", cycles);
    end
    if (completing) begin
      if (sram_pending_write) begin
        for (int index = 0; index < 512; index++) begin
          if (sram_pending_enables[index]) begin
            sram_memory[sram_pending_address+index] = sram_pending_data[index*8+:8];
          end
        end
      end
      if (sram_pending_source == int'(TagMm) && !sram_pending_fixture && active_command) begin
        if (sram_pending_write) begin
          command_sram_writes++;
        end else begin
          command_sram_reads++;
        end
      end
      sram_pending = 0;
    end
    if (accepted) begin
      sram_pending = 1;
      sram_pending_source = winner;
      sram_pending_address = address / ROW_BYTES * ROW_BYTES;
      sram_pending_fixture = fixture_mode && winner == int'(TagMm);
      sram_pending_write = is_write;
      sram_pending_data = write_data;
      if (!is_write) begin
        for (int unsigned index = 0; index < ROW_BYTES; index++) begin
          sram_pending_expected[index*8+:8] = sram_memory[sram_pending_address+index];
        end
      end
      sram_pending_enables = enables;
      if (winner == int'(TagMm)) begin
        if (fixture_mode) begin
          if (is_write) begin
            fixture_init_rows++;
          end else begin
            fixture_readback_rows++;
          end
        end else if (is_write) begin
          mm_writes++;
        end else begin
          mm_reads++;
        end
      end else begin
        compute_grants++;
        if (winner == int'(TagMatrix)) begin
          matrix_grants++;
          if (is_write && int'(matrix_req_size_bytes) < ROW_BYTES) begin
            matrix_prefix_writes++;
          end
        end else begin
          int lane;
          lane = winner - int'(TagVec0);
          vector_grants++;
          if (is_write) begin
            vector_writes[lane]++;
          end else begin
            vector_reads[lane]++;
          end
        end
        if (is_write) begin
          for (int index = 0; index < 512; index++) begin
            if (enables[index]) begin
              expected_sram[sram_pending_address+index] = write_data[index*8+:8];
            end
          end
        end
      end
    end
    if (hbm_complete) begin
      if (hbm_pending_write) begin
        for (int index = 0; index < 64; index++) begin
          hbm_memory[hbm_pending_address+index] = hbm_pending_data[index*8+:8];
        end
      end
      hbm_pending = 0;
    end
    if (hbm_read_accept || hbm_write_accept) begin
      if (hbm_pending) begin
        $fatal(1, "HBM_OVERLAP");
      end
      hbm_pending = 1;
      hbm_pending_write = hbm_write_accept;
      hbm_pending_address = captured_hbm_address;
      hbm_pending_data = captured_hbm_data;
      hbm_delay = 1 + random_word() % 3;
      if (hbm_write_accept) begin
        hbm_writes++;
      end else begin
        hbm_reads++;
      end
    end
    #1;
    if (accepted && winner == int'(TagMatrix)) begin
      matrix_req_valid = 1'b0;
    end else if (accepted && winner >= int'(TagVec0)) begin
      vec_req_valid[winner-int'(TagVec0)] = 1'b0;
    end
    if (mu_fault !== 1'b0 || endpoint_fault !== 1'b0) begin
      $fatal(1, "UNEXPECTED_FAULT mu=%0b endpoint=%0b cycle=%0d", mu_fault, endpoint_fault, cycles);
    end
    if (scoreboard_increment_o != 0) begin
      if (!active_command || scoreboard_increment_o == 3) begin
        $fatal(1, "UNEXPECTED_MILESTONE increment=%0d", scoreboard_increment_o);
      end
      if ((command_store && command_sram_reads == 0) ||
          (!command_store && command_sram_writes == 0)) begin
        $fatal(1, "EARLY_FIRST_MILESTONE");
      end
      command_milestones += int'(scoreboard_increment_o);
      milestones += int'(scoreboard_increment_o);
      if (command_milestones > 2) begin
        $fatal(1, "EXCESS_MILESTONES command=%0d cycle=%0d total=%0d increment=%0d", commands,
               cycles, command_milestones, scoreboard_increment_o);
      end
      if (command_milestones == 2) begin
        check_destination();
      end
    end
  endtask

  task automatic check_memories(input bit include_compute);
    for (int unsigned address = 0; address < MODEL_BYTES; address++) begin
      if (hbm_memory[address] !== expected_hbm[address]) begin
        $fatal(1, "HBM_BYTE address=%0h actual=%0h expected=%0h", address, hbm_memory[address],
               expected_hbm[address]);
      end
      byte_checks++;
      if (include_compute || address < COMPUTE_BASE || address >= COMPUTE_END) begin
        if (sram_memory[address] !== expected_sram[address]) begin
          $fatal(1, "SRAM_BYTE address=%0h actual=%0h expected=%0h", address, sram_memory[address],
                 expected_sram[address]);
        end
        byte_checks++;
      end
    end
  endtask

  task automatic fixture_row(input bit write_request, input int unsigned address);
    fixture_mode = 1;
    fixture_valid = 1'b1;
    fixture_write = write_request;
    fixture_address = address;
    for (int unsigned index = 0; index < 512; index++) begin
      fixture_data[index*8+:8] = expected_sram[address+index];
    end
    do begin
      tick();
    end while (!last_fixture_accept);
    fixture_valid = 1'b0;
    while (sram_pending) begin
      tick();
    end
  endtask

  task automatic transfer(input bit store, input int unsigned hbm_address,
                          input int unsigned sram_address, input int unsigned length_bytes);
    command_store = store;
    command_hbm = hbm_address;
    command_sram = sram_address;
    command_length = length_bytes;
    command_milestones = 0;
    command_sram_reads = 0;
    command_sram_writes = 0;
    active_command = 1;
    for (int unsigned index = 0; index < length_bytes; index++) begin
      if (store) begin
        expected_hbm[hbm_address+index] = expected_sram[sram_address+index];
      end else begin
        expected_sram[sram_address+index] = expected_hbm[hbm_address+index];
      end
    end
    cmd_i = '0;
    cmd_i[18] = store;
    cmd_i[19+:34] = 34'(hbm_address);
    cmd_i[53+:32] = 32'(sram_address);
    cmd_i[85+:32] = 32'(length_bytes);
    cmd_valid_i = 1'b1;
    do begin
      tick();
    end while (!last_cmd_accept);
    cmd_valid_i = 1'b0;
    do begin
      tick();
    end while (busy_o);
    if (command_milestones != 2 || hbm_pending ||
        (sram_pending && sram_pending_source == int'(TagMm))) begin
      $fatal(1, "COMMAND_RETIRE milestones=%0d", command_milestones);
    end
    active_command = 0;
    commands++;
    check_memories(0);
    tick();
  endtask

  MmStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      mm_req_valid && !mm_req_ready |=> mm_req_valid &&
      $stable(
    {mm_req_is_write, mm_req_addr, mm_req_wdata}
  ));
  for (genvar lane = 0; lane < NUM_LANES; lane++) begin : gen_vector_stable
    VectorStable_A :
    assert property (@(posedge clk_i) disable iff (!rst_ni)
        vec_req_valid[lane] && !vec_req_ready[lane] |=> vec_req_valid[lane] &&
        $stable(
      {vec_req_is_write[lane], vec_req_addr[lane], vec_req_wdata[lane]}
    ));
  end
  HbmReadStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      mu_arvalid_o && !mu_arready_i |=> mu_arvalid_o && $stable(
    mu_araddr_o
  ));
  HbmWriteStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
      mu_wvalid_o && !mu_wready_i |=> mu_wvalid_o && $stable(
    {mu_waddr_o, mu_wdata_o}
  ));

  initial begin
    if ($value$plusargs("seed=%d", seed)) begin
    end
    random_state = seed == 0 ? 32'h4a17b395 : seed;
    for (int unsigned address = 0; address < MODEL_BYTES; address++) begin
      hbm_memory[address] = 8'(random_word());
      sram_memory[address] = 8'(random_word());
      expected_hbm[address] = hbm_memory[address];
      expected_sram[address] = sram_memory[address];
    end
    repeat (3) @(posedge clk_i);
    @(negedge clk_i);
    rst_ni = 1'b1;
    // Launch commands from tick's post-edge phase so every handshake is observed.
    tick();
    for (int unsigned row = 0; row < MODEL_BYTES / 512; row++) begin
      fixture_row(1, row * 512);
    end
    fixture_mode = 0;
    background_enabled = 1;
    transfer(0, 1024, 2048, 1024);
    transfer(0, 4093, 4091, 777);
    transfer(1, 8192, 6144, 1024);
    transfer(1, 10297, 8197, 777);
    transfer(0, 12347, 11261, 37);
    transfer(1, 14269, 13307, 29);
    while (matrix_grants < 5 || vector_grants < 8) begin
      tick();
    end
    background_enabled = 0;
    do begin
      tick();
    end while (matrix_req_valid || (|vec_req_valid) || sram_pending || hbm_pending);
    for (int unsigned row = 0; row < MODEL_BYTES / 512; row++) begin
      fixture_row(0, row * 512);
    end
    check_memories(1);
    if (fixture_init_rows != 64 || fixture_readback_rows != 64) begin
      $fatal(1, "MISSING_FIXTURE_ROWS");
    end
    if (commands != 6 || milestones != 12 || mm_reads == 0 || mm_writes == 0 ||
        hbm_reads == 0 || hbm_writes == 0 || sram_stalls == 0 || mm_stalls < 3 ||
        mm_contention == 0 || matrix_grants < 5 || matrix_prefix_writes == 0) begin
      $fatal(1, "MISSING_REQUIRED_SCENARIO");
    end
    for (int lane = 0; lane < NUM_LANES; lane++) begin
      if (vector_reads[lane] == 0 || vector_writes[lane] == 0) begin
        $fatal(1, "MISSING_VECTOR_SCENARIO lane=%0d", lane);
      end
    end
    $display({"RESULT status=PASS seed=%0d cycles=%0d commands=%0d milestones=%0d ",
              "hbm_reads=%0d hbm_writes=%0d mm_reads=%0d mm_writes=%0d ",
              "compute_grants=%0d matrix_grants=%0d vector_grants=%0d ",
              "sram_stalls=%0d mm_stalls=%0d ",
              "mm_contention=%0d byte_checks=%0d fixture_init_rows=%0d fixture_readback_rows=%0d ",
              "matrix_prefix_writes=%0d vector_lanes_checked=%0d"}, seed, cycles, commands,
               milestones, hbm_reads, hbm_writes, mm_reads, mm_writes, compute_grants,
               matrix_grants, vector_grants, sram_stalls, mm_stalls, mm_contention, byte_checks,
               fixture_init_rows, fixture_readback_rows, matrix_prefix_writes, NUM_LANES);
    $finish;
  end

  initial begin
    #1000000;
    $fatal(1, "WATCHDOG_TIMEOUT");
  end
endmodule
