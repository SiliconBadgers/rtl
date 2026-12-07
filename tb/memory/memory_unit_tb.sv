module memory_unit_tb #(
  parameter int unsigned HbmWidth = 512,
  parameter int unsigned CounterWidth = 3,
  parameter int unsigned CommandWidth = ((2 + 2 * CounterWidth + 1 + 34 + 32 + 32 + 31) / 32) * 32,
  parameter logic [34:0] HbmAccessibleBytes = 35'h400000000
);
  timeunit 1ns; timeprecision 1ps;

  localparam int unsigned HBM_ADDRESS_WIDTH = 34;
  localparam int unsigned SRAM_ADDRESS_WIDTH = 32;
  localparam int unsigned LENGTH_WIDTH = 32;
  localparam int unsigned COUNTER_WIDTH = CounterWidth;
  localparam int unsigned RECORD_PAYLOAD_BITS = 2 + 2 * CounterWidth + 1 + 34 + 32 + 32;
  localparam int unsigned EXTRA_WRAP_COMMANDS =
      (2**(CounterWidth-1) + 1 > 45) ? 2**(CounterWidth-1) + 1 - 45 : 0;
  localparam int unsigned ROW_BYTES = 512;
  localparam int unsigned WORD_BYTES = HbmWidth / 8;
  localparam int unsigned WORD_ADDRESS_WIDTH = HBM_ADDRESS_WIDTH - $clog2(WORD_BYTES);
  localparam int unsigned MODEL_BYTES = 32768;
  localparam int unsigned MAX_CYCLES = 100000;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic cmd_valid_i = 1'b0;
  logic cmd_ready_o;
  logic [CommandWidth-1:0] cmd_i = '0;
  logic [1:0] scoreboard_increment_o;
  logic busy_o;
  logic fault_o;
  logic mu_wvalid_o;
  logic [WORD_ADDRESS_WIDTH-1:0] mu_waddr_o;
  logic [HbmWidth-1:0] mu_wdata_o;
  logic mu_wready_i = 1'b0;
  logic mu_bvalid_i;
  logic mu_berror_i;
  logic mu_bready_o;
  logic mu_arvalid_o;
  logic [WORD_ADDRESS_WIDTH-1:0] mu_araddr_o;
  logic mu_arready_i = 1'b0;
  logic mu_rvalid_i;
  logic [HbmWidth-1:0] mu_rdata_i;
  logic mu_rerror_i;
  logic mu_rready_o;
  logic mm_req_valid_o;
  logic mm_req_ready_i = 1'b0;
  logic mm_req_is_write_o;
  logic [31:0] mm_req_addr_o;
  logic [4095:0] mm_req_wdata_o;
  logic [4095:0] mm_rsp_rdata_i = '0;

  byte unsigned hbm_memory[MODEL_BYTES];
  byte unsigned sram_memory[MODEL_BYTES+ROW_BYTES];
  byte unsigned expected_hbm[MODEL_BYTES];
  byte unsigned expected_sram[MODEL_BYTES+ROW_BYTES];
  int unsigned model_random_state;
  int unsigned stimulus_random_state;
  int unsigned seed = 1;
  int unsigned cycle_count = 0;
  int unsigned successful_commands = 0;
  int unsigned literal_records = 0;
  int unsigned malformed_records = 0;
  int unsigned idle_malformed_checks = 0;
  int unsigned nonzero_wait_commands = 0;
  int unsigned fault_cases = 0;
  int unsigned byte_checks = 0;
  int unsigned hbm_reads = 0;
  int unsigned hbm_writes = 0;
  int unsigned sram_reads = 0;
  int unsigned sram_writes = 0;
  int unsigned hbm_read_stalls = 0;
  int unsigned hbm_write_stalls = 0;
  int unsigned sram_stalls = 0;
  int unsigned observed_reset_stalled = 0;
  int unsigned observed_reset_hbm_pending = 0;
  int unsigned observed_reset_sram_pending = 0;
  int unsigned observed_fault_stalled = 0;
  int unsigned observed_fault_sram_return = 0;
  int unsigned observed_reset_sram_read = 0;
  int unsigned observed_reset_sram_write = 0;
  int unsigned immediate_reads = 0;
  int unsigned immediate_writes = 0;
  int unsigned increments_one = 0;
  int unsigned increments_two = 0;
  int unsigned counter_wraps = 0;
  logic [COUNTER_WIDTH-1:0] external_counter = '0;

  bit checking_command = 0;
  bit command_store = 0;
  int unsigned command_hbm;
  int unsigned command_sram;
  int unsigned command_length;
  int unsigned command_increments = 0;
  int unsigned command_read_count = 0;
  int unsigned command_write_count = 0;
  int unsigned completed_sram_bytes = 0;
  int unsigned completed_hbm_bytes = 0;
  bit first_row_complete = 0;
  bit command_failed = 0;
  int unsigned error_read_at = 0;
  int unsigned error_write_at = 0;
  bit stall_read = 0;
  bit stall_write = 0;
  bit stall_sram = 0;
  bit hold_responses = 0;
  bit unexpected_read = 0;
  bit unexpected_write = 0;
  bit inject_wrong_data = 0;
  bit inject_timeout = 0;
  bit missing_reset = 0;
  bit missing_stall = 0;
  bit immediate_hbm = 0;
  logic delayed_rvalid = 0;
  logic delayed_bvalid = 0;
  logic delayed_response_error = 0;
  logic [HbmWidth-1:0] delayed_rdata = '0;

  bit hbm_pending = 0;
  bit hbm_pending_write = 0;
  bit hbm_pending_error = 0;
  int unsigned hbm_pending_address;
  int unsigned hbm_response_delay = 0;
  logic [HbmWidth-1:0] hbm_pending_data;
  bit sram_pending = 0;
  bit sram_pending_write = 0;
  int unsigned sram_pending_address;
  logic [4095:0] sram_pending_data;

  memory_unit #(
    .HbmAddressWidth(HBM_ADDRESS_WIDTH),
    .SramAddressWidth(SRAM_ADDRESS_WIDTH),
    .TransferLengthWidth(LENGTH_WIDTH),
    .CounterWidth(COUNTER_WIDTH),
    .CommandWidth(CommandWidth),
    .HbmDataWidth(HbmWidth),
    .HbmCapacityBytes(HbmAccessibleBytes)
  ) u_memory_unit (
    .clk_i,
    .rst_ni,
    .cmd_valid_i,
    .cmd_ready_o,
    .cmd_i,
    .scoreboard_increment_o,
    .busy_o,
    .fault_o,
    .mu_wvalid_o,
    .mu_waddr_o,
    .mu_wdata_o,
    .mu_wready_i,
    .mu_bvalid_i,
    .mu_berror_i,
    .mu_bready_o,
    .mu_arvalid_o,
    .mu_araddr_o,
    .mu_arready_i,
    .mu_rvalid_i,
    .mu_rdata_i,
    .mu_rerror_i,
    .mu_rready_o,
    .mm_req_valid_o,
    .mm_req_ready_i,
    .mm_req_is_write_o,
    .mm_req_addr_o,
    .mm_req_wdata_o,
    .mm_rsp_rdata_i
  );

  always #5 clk_i = ~clk_i;

  function automatic int unsigned model_random_next();
    model_random_state ^= model_random_state << 13;
    model_random_state ^= model_random_state >> 17;
    model_random_state ^= model_random_state << 5;
    return model_random_state;
  endfunction

  function automatic int unsigned stimulus_random_next();
    stimulus_random_state ^= stimulus_random_state << 13;
    stimulus_random_state ^= stimulus_random_state >> 17;
    stimulus_random_state ^= stimulus_random_state << 5;
    return stimulus_random_state;
  endfunction

  function automatic logic [CommandWidth-1:0] pack_transfer;
    input bit store;
    input logic [33:0] hbm;
    input logic [31:0] sram;
    input logic [31:0] length;
    logic [CounterWidth-1:0] wait0;
    logic [CounterWidth-1:0] wait1;
    wait0 = '1;
    wait1 = CounterWidth'(3);
    return CommandWidth'({length, sram, hbm, store, wait1, wait0, 2'b00});
  endfunction

  // The final physical row has separate storage, so capacity-edge tests cannot alias low rows.
  function automatic int unsigned sram_model_index(input int unsigned address);
    if (address < MODEL_BYTES) begin
      return address;
    end
    if (address >= 8388608 - ROW_BYTES && address < 8388608) begin
      return MODEL_BYTES + address - (8388608 - ROW_BYTES);
    end
    return address;
  endfunction

  function automatic int unsigned overlap_bytes;
    input int unsigned address;
    input int unsigned size;
    input int unsigned base;
    input int unsigned length;
    int unsigned first_byte;
    int unsigned last_byte;
    first_byte = (address > base) ? address : base;
    last_byte  = (address + size < base + length) ? address + size : base + length;
    return (last_byte > first_byte) ? last_byte - first_byte : 0;
  endfunction

  HbmReadStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mu_arvalid_o && !mu_arready_i |=> mu_arvalid_o && $stable(
    mu_araddr_o
  ))
  else begin
    $fatal(1, "HBM read request changed while stalled");
  end
  HbmWriteStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mu_wvalid_o && !mu_wready_i |=> mu_wvalid_o && $stable(
    {mu_waddr_o, mu_wdata_o}
  ))
  else begin
    $fatal(1, "HBM write request changed while stalled");
  end
  SramRequestStable_A :
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mm_req_valid_o && !mm_req_ready_i |=> mm_req_valid_o &&
    $stable(
    {mm_req_is_write_o, mm_req_addr_o, mm_req_wdata_o}
  ))
  else begin
    $fatal(1, "SRAM request changed while stalled");
  end

  // The immediate path returns a response on the request acceptance edge.
  always_comb begin
    mu_rvalid_i = rst_ni && (delayed_rvalid || (immediate_hbm && mu_arvalid_o && mu_arready_i));
    mu_bvalid_i = rst_ni && (delayed_bvalid || (immediate_hbm && mu_wvalid_o && mu_wready_i));
    mu_rdata_i  = delayed_rdata;
    mu_rerror_i = delayed_response_error;
    mu_berror_i = delayed_response_error;
    if (immediate_hbm && mu_arvalid_o && mu_arready_i) begin
      for (int unsigned i = 0; i < WORD_BYTES; i++) begin
        mu_rdata_i[8*i+:8] = hbm_memory[int'(mu_araddr_o)*WORD_BYTES+i];
      end
      mu_rerror_i = 0;
    end
    if (immediate_hbm && mu_wvalid_o && mu_wready_i) begin
      mu_berror_i = 0;
    end
  end

  // Other external inputs change on falling edges. Read data lasts only through its scheduled edge.
  always @(negedge clk_i) begin
    mu_arready_i = rst_ni && !stall_read && (model_random_next() % 4 != 0);
    mu_wready_i = rst_ni && !stall_write && (model_random_next() % 4 != 0);
    mm_req_ready_i = rst_ni && !stall_sram && (model_random_next() % 4 != 0);
    if (hbm_pending && hbm_response_delay != 0 && !hold_responses) begin
      hbm_response_delay--;
    end
    delayed_rvalid = rst_ni && (unexpected_read ||
      (hbm_pending && !hbm_pending_write && hbm_response_delay == 0 && !hold_responses));
    delayed_bvalid = rst_ni && (unexpected_write ||
      (hbm_pending && hbm_pending_write && hbm_response_delay == 0 && !hold_responses));
    delayed_rdata = hbm_pending_data;
    delayed_response_error = hbm_pending_error;
    mm_rsp_rdata_i = (sram_pending && !sram_pending_write) ? sram_pending_data : 'x;
  end

  always @(posedge clk_i) begin : model_and_scoreboard
    int unsigned address;
    int unsigned eligible;
    int unsigned next_counter;
    bit first_eligible;
    bit full_eligible;
    cycle_count++;
    if (cycle_count >= MAX_CYCLES) begin
      $fatal(1, "TIMEOUT: bounded testbench watchdog expired");
    end
    if (!rst_ni) begin
      hbm_pending = 0;
      sram_pending = 0;
      external_counter = '0;
      #1;
      if ({cmd_ready_o, mu_arvalid_o, mu_wvalid_o, mu_rready_o, mu_bready_o,
           mm_req_valid_o, scoreboard_increment_o, busy_o, fault_o} !== '0) begin
        $fatal(1, "Reset outputs are not cleared");
      end
    end else begin
      if (cmd_valid_i && cmd_ready_o && cmd_i[1:0] == 2'b00 &&
          cmd_i[2+:CounterWidth] != '0 && cmd_i[2+CounterWidth+:CounterWidth] != '0) begin
        nonzero_wait_commands++;
      end
      // This models the external scoreboard sampling the registered pulse on its clock edge.
      next_counter = int'(external_counter) + int'(scoreboard_increment_o);
      if (next_counter >= 2 ** COUNTER_WIDTH) begin
        counter_wraps++;
      end
      external_counter = COUNTER_WIDTH'(next_counter);
      if (mu_arvalid_o && !mu_arready_i) begin
        hbm_read_stalls++;
      end
      if (mu_wvalid_o && !mu_wready_i) begin
        hbm_write_stalls++;
      end
      if (mm_req_valid_o && !mm_req_ready_i) begin
        sram_stalls++;
      end
      if (sram_pending) begin
        if (sram_pending_write) begin
          for (int unsigned i = 0; i < ROW_BYTES; i++) begin
            sram_memory[sram_model_index(sram_pending_address+i)] = sram_pending_data[8*i+:8];
          end
        end
        if (checking_command && sram_pending_write != command_store) begin
          completed_sram_bytes += overlap_bytes(
            sram_pending_address, ROW_BYTES, command_sram, command_length
          );
          if (sram_pending_address == (command_sram / ROW_BYTES) * ROW_BYTES) begin
            first_row_complete = 1;
          end
        end
        sram_pending = 0;
      end
      if (hbm_pending && ((hbm_pending_write && mu_bvalid_i && mu_bready_o) ||
                          (!hbm_pending_write && mu_rvalid_i && mu_rready_o))) begin
        if (hbm_pending_error) begin
          command_failed = 1;
        end else if (hbm_pending_write) begin
          for (int unsigned i = 0; i < WORD_BYTES; i++) begin
            hbm_memory[hbm_pending_address+i] = hbm_pending_data[8*i+:8];
          end
          if (checking_command) begin
            completed_hbm_bytes +=
              overlap_bytes(hbm_pending_address, WORD_BYTES, command_hbm, command_length);
          end
        end
        hbm_pending = 0;
      end
      if ((mu_arvalid_o && mu_arready_i) || (mu_wvalid_o && mu_wready_i)) begin
        if (hbm_pending || (mu_arvalid_o && mu_arready_i && mu_wvalid_o && mu_wready_i)) begin
          $fatal(1, "More than one outstanding HBM operation");
        end
        hbm_pending_write = mu_wvalid_o && mu_wready_i;
        address = (hbm_pending_write ? int'(mu_waddr_o) : int'(mu_araddr_o)) * WORD_BYTES;
        if (address >= MODEL_BYTES || address + WORD_BYTES > MODEL_BYTES) begin
          $fatal(1, "HBM request outside fixture memory: %h", address);
        end
        hbm_pending_address = address;
        hbm_pending = 1;
        hbm_response_delay = 1 + model_random_next() % 6;
        if (hbm_pending_write) begin
          hbm_writes++;
          command_write_count++;
          hbm_pending_data  = mu_wdata_o;
          hbm_pending_error = error_write_at != 0 && command_write_count == error_write_at;
        end else begin
          hbm_reads++;
          command_read_count++;
          for (int unsigned i = 0; i < WORD_BYTES; i++) begin
            hbm_pending_data[8*i+:8] = hbm_memory[address+i];
          end
          hbm_pending_error = error_read_at != 0 && command_read_count == error_read_at;
        end
        if (immediate_hbm) begin
          if (hbm_pending_write) begin
            if (!mu_bready_o) begin
              $fatal(1, "Immediate HBM write response was not accepted");
            end
            immediate_writes++;
            for (int unsigned i = 0; i < WORD_BYTES; i++) begin
              hbm_memory[address+i] = mu_wdata_o[8*i+:8];
            end
            completed_hbm_bytes += overlap_bytes(address, WORD_BYTES, command_hbm, command_length);
          end else begin
            if (!mu_rready_o) begin
              $fatal(1, "Immediate HBM read response was not accepted");
            end
            immediate_reads++;
          end
          hbm_pending = 0;
        end
      end
      if (mm_req_valid_o && mm_req_ready_i) begin
        if (sram_pending) begin
          $fatal(1, "More than one outstanding SRAM operation");
        end
        address = int'(mm_req_addr_o);
        if (address % ROW_BYTES != 0 ||
            (address + ROW_BYTES > MODEL_BYTES && address != 8388608 - ROW_BYTES)) begin
          $fatal(1, "Invalid SRAM fixture row: %h", address);
        end
        sram_pending = 1;
        sram_pending_write = mm_req_is_write_o;
        sram_pending_address = address;
        if (mm_req_is_write_o) begin
          sram_writes++;
          sram_pending_data = mm_req_wdata_o;
        end else begin
          sram_reads++;
          for (int unsigned i = 0; i < ROW_BYTES; i++) begin
            sram_pending_data[8*i+:8] = sram_memory[sram_model_index(address+i)];
          end
        end
      end
      #1;
      if ($isunknown(scoreboard_increment_o) || scoreboard_increment_o == 2'b11) begin
        $fatal(1, "Invalid scoreboard increment encoding");
      end
      if (fault_o && scoreboard_increment_o != 0) begin
        $fatal(1, "Fault published a new milestone");
      end
      if (scoreboard_increment_o != 0) begin
        if (!checking_command) begin
          $fatal(1, "Milestone without an active checked command");
        end
        first_eligible = command_length < ROW_BYTES ?
          completed_sram_bytes == command_length : first_row_complete;
        full_eligible = !command_failed && !fault_o && !hbm_pending && !sram_pending &&
          (command_store ? completed_hbm_bytes == command_length :
                           completed_sram_bytes == command_length);
        eligible = int'(first_eligible) + int'(full_eligible);
        if (command_increments + int'(scoreboard_increment_o) > eligible) begin
          $fatal(1, "Early/repeated milestone: emitted=%0d increment=%0d eligible=%0d",
                 command_increments, scoreboard_increment_o, eligible);
        end
        if (command_increments == 0 && eligible == 2 && scoreboard_increment_o != 2) begin
          $fatal(1, "Simultaneously eligible milestones must publish increment two");
        end
        command_increments += int'(scoreboard_increment_o);
        if (scoreboard_increment_o == 1) begin
          increments_one++;
        end
        if (scoreboard_increment_o == 2) begin
          increments_two++;
        end
      end
    end
  end

  task automatic reset_unit();
    checking_command = 0;
    @(negedge clk_i);
    rst_ni = 0;
    cmd_valid_i = 0;
    unexpected_read = 0;
    unexpected_write = 0;
    repeat (3) begin
      @(negedge clk_i);
    end
    error_read_at = 0;
    error_write_at = 0;
    stall_read = 0;
    stall_write = 0;
    stall_sram = 0;
    hold_responses = 0;
    rst_ni = 1;
    repeat (2) begin
      @(negedge clk_i);
    end
    if (fault_o || busy_o || external_counter != 0) begin
      $fatal(1, "Reset did not clear state");
    end
  endtask

  task automatic issue_command;
    input bit store;
    input logic [33:0] hbm;
    input logic [31:0] sram;
    input logic [31:0] length;
    input logic [CommandWidth-1:0] raw_override;
    input bit override_record;
    int unsigned attempts;
    attempts = 0;
    @(negedge clk_i);
    while (!cmd_ready_o) begin
      @(negedge clk_i);
      attempts++;
      if (attempts > 100) begin
        $fatal(1, "Command acceptance timeout");
      end
    end
    command_store = store;
    command_hbm = int'(hbm);
    command_sram = int'(sram);
    command_length = int'(length);
    command_increments = 0;
    command_read_count = 0;
    command_write_count = 0;
    completed_sram_bytes = 0;
    completed_hbm_bytes = 0;
    first_row_complete = 0;
    command_failed = 0;
    checking_command = 1;
    cmd_i = override_record ? raw_override : pack_transfer(store, hbm, sram, length);
    cmd_valid_i = 1;
    @(negedge clk_i);
    cmd_valid_i = 0;
    cmd_i = ~cmd_i;
  endtask

  task automatic wait_idle(input bit expect_fault);
    int unsigned attempts;
    attempts = 0;
    while (busy_o || (expect_fault && !fault_o)) begin
      @(negedge clk_i);
      attempts++;
      if (attempts > 10000) begin
        $fatal(1, "Command drain timeout");
      end
    end
    repeat (3) begin
      @(negedge clk_i);
    end
    if (fault_o != expect_fault) begin
      $fatal(1, "Unexpected fault status: %b", fault_o);
    end
    if (hbm_pending || sram_pending) begin
      $fatal(1, "Idle before endpoint drain");
    end
    if (expect_fault && cmd_ready_o) begin
      $fatal(1, "Fault accepted new work");
    end
  endtask

  task automatic run_copy;
    input bit store;
    input int unsigned hbm;
    input int unsigned sram;
    input int unsigned length;
    input logic [CommandWidth-1:0] raw_override;
    input bit override_record;
    int unsigned counter_before;
    int unsigned reads_before;
    int unsigned writes_before;
    int unsigned sram_reads_before;
    int unsigned sram_writes_before;
    counter_before = int'(external_counter);
    reads_before = hbm_reads;
    writes_before = hbm_writes;
    sram_reads_before = sram_reads;
    sram_writes_before = sram_writes;
    for (int unsigned i = 0; i < MODEL_BYTES; i++) begin
      expected_hbm[i]  = hbm_memory[i];
      expected_sram[i] = sram_memory[i];
    end
    for (int unsigned i = MODEL_BYTES; i < MODEL_BYTES + ROW_BYTES; i++) begin
      expected_sram[i] = sram_memory[i];
    end
    for (int unsigned i = 0; i < length; i++) begin
      if (store) begin
        expected_hbm[hbm+i] = sram_memory[sram_model_index(sram+i)];
      end else begin
        expected_sram[sram_model_index(sram+i)] = hbm_memory[hbm+i];
      end
    end
    if (inject_wrong_data) begin
      expected_sram[0] ^= 8'h01;
    end
    issue_command(store, 34'(hbm), 32'(sram), 32'(length), raw_override, override_record);
    wait_idle(0);
    if (command_increments != 2 || int'(external_counter) !=
        ((counter_before + 2) % (2**COUNTER_WIDTH))) begin
      $fatal(1, "Incorrect milestone total or wrapping counter");
    end
    if (length == ROW_BYTES && hbm % WORD_BYTES == 0 && sram % ROW_BYTES == 0) begin
      if (store && (hbm_reads != reads_before || hbm_writes - writes_before !=
          ROW_BYTES / WORD_BYTES || sram_reads - sram_reads_before != 1 ||
          sram_writes != sram_writes_before))
        begin
        $fatal(1, "Aligned store request counts");
      end
      if (!store && (hbm_reads - reads_before != ROW_BYTES / WORD_BYTES ||
          hbm_writes != writes_before || sram_writes - sram_writes_before != 1 ||
          sram_reads != sram_reads_before))
        begin
        $fatal(1, "Aligned load request counts");
      end
    end
    for (int unsigned i = 0; i < MODEL_BYTES; i++) begin
      if (hbm_memory[i] !== expected_hbm[i] || sram_memory[i] !== expected_sram[i]) begin
        $fatal(1, "BYTE_MISMATCH address=%0d store=%0d hbm=%h/%h sram=%h/%h", i, store,
               hbm_memory[i], expected_hbm[i], sram_memory[i], expected_sram[i]);
      end
      byte_checks += 2;
    end
    for (int unsigned i = MODEL_BYTES; i < MODEL_BYTES + ROW_BYTES; i++) begin
      if (sram_memory[i] !== expected_sram[i]) begin
        $fatal(1, "BYTE_MISMATCH final SRAM row offset=%0d actual=%h expected=%h", i - MODEL_BYTES,
               sram_memory[i], expected_sram[i]);
      end
      byte_checks++;
    end
    successful_commands++;
    checking_command = 0;
  endtask

  task automatic invalid_command;
    input logic [33:0] hbm;
    input logic [31:0] sram;
    input logic [31:0] length;
    int unsigned traffic_before;
    reset_unit();
    traffic_before = hbm_reads + hbm_writes + sram_reads + sram_writes;
    issue_command(0, hbm, sram, length, '0, 0);
    wait_idle(1);
    if (traffic_before != hbm_reads + hbm_writes + sram_reads + sram_writes ||
        command_increments != 0)
      begin
      $fatal(1, "Invalid command issued traffic or progress");
    end
    fault_cases++;
  endtask

  task automatic malformed_command(input logic [CommandWidth-1:0] record);
    int unsigned traffic_before;
    reset_unit();
    traffic_before = hbm_reads + hbm_writes + sram_reads + sram_writes;
    issue_command(0, 34'd4096, 32'd4096, 32'd1, record, 1);
    wait_idle(1);
    if (traffic_before != hbm_reads + hbm_writes + sram_reads + sram_writes ||
        command_increments != 0) begin
      $fatal(1, "Malformed raw command issued traffic or progress");
    end
    malformed_records++;
    fault_cases++;
  endtask

  task automatic check_malformed_idle();
    int unsigned traffic_before;
    traffic_before = hbm_reads + hbm_writes + sram_reads + sram_writes;
    @(negedge clk_i);
    cmd_i = '1;
    cmd_valid_i = 0;
    repeat (5) begin
      @(negedge clk_i);
      if (fault_o || busy_o || !cmd_ready_o || scoreboard_increment_o != 0 ||
          traffic_before != hbm_reads + hbm_writes + sram_reads + sram_writes) begin
        $fatal(1, "Invalid record with cmd_valid low affected idle state");
      end
    end
    idle_malformed_checks++;
  endtask

  task automatic error_command;
    input bit store;
    input bit preservation;
    input bit late_error;
    reset_unit();
    if (store && !preservation) begin
      error_write_at = late_error ? ROW_BYTES / WORD_BYTES : 1;
    end else begin
      error_read_at = late_error ? ROW_BYTES / WORD_BYTES + 1 : 1;
    end
    issue_command(store, preservation ? 34'd4097 : 34'd4096, 32'd4096,
                  late_error ? 32'd1024 : 32'd512, '0, 0);
    wait_idle(1);
    if (command_increments > 1 || (!late_error && !store && command_increments != 0)) begin
      $fatal(1, "Failed transfer published successful completion");
    end
    if (preservation && command_write_count != 0) begin
      $fatal(1, "Wrote after preservation error");
    end
    if (late_error && command_increments != 1) begin
      $fatal(1, "Late error did not retain its first milestone");
    end
    fault_cases++;
  endtask

  task automatic wait_request(input int unsigned endpoint);
    int unsigned attempts;
    attempts = 0;
    while (!((endpoint == 0 && mu_arvalid_o) || (endpoint == 1 && mu_wvalid_o) ||
             (endpoint == 2 && mm_req_valid_o))) begin
      @(negedge clk_i);
      attempts++;
      if (attempts > 1000) begin
        $fatal(1, "MISSING_STALL: request was not observed");
      end
    end
  endtask

  task automatic fault_during_stall;
    input int unsigned endpoint;
    input bit same_type;
    reset_unit();
    stall_read  = endpoint == 0;
    stall_write = endpoint == 1;
    stall_sram  = endpoint == 2;
    issue_command(endpoint == 1, 34'd8192, 32'd8192, 32'd512, '0, 0);
    wait_request(endpoint);
    repeat (3) begin
      @(negedge clk_i);
    end
    unexpected_write = same_type ? endpoint == 1 : endpoint != 1;
    unexpected_read  = same_type ? endpoint == 0 : endpoint == 1;
    repeat (2) begin
      @(negedge clk_i);
    end
    if (!fault_o || !busy_o) begin
      $fatal(1, "Fault did not retain the stalled request");
    end
    observed_fault_stalled++;
    unexpected_write = 0;
    unexpected_read  = 0;
    // Remove the spurious response before allowing the held request to be accepted.
    repeat (2) begin
      @(negedge clk_i);
    end
    stall_read  = 0;
    stall_write = 0;
    stall_sram  = 0;
    wait_idle(1);
    fault_cases++;
  endtask

  task automatic fault_during_sram_return();
    int unsigned attempts;
    int unsigned writes_before;
    logic [4095:0] captured_row;
    reset_unit();
    writes_before = hbm_writes;
    issue_command(1, 34'd4096, 32'd4096, 32'd512, '0, 0);
    attempts = 0;
    while (!sram_pending) begin
      @(negedge clk_i);
      attempts++;
      if (attempts > 1000) begin
        $fatal(1, "MISSING_RESET: scheduled SRAM read absent");
      end
    end
    if (sram_pending_write) begin
      $fatal(1, "Expected a source SRAM read");
    end
    captured_row = sram_pending_data;
    // Inject after the falling-edge driver, before the scheduled SRAM capture edge.
    #1;
    unexpected_write = 1;
    delayed_bvalid   = 1;
    @(posedge clk_i);
    #2;
    if (!fault_o || u_memory_unit.source_buffer_q !== captured_row) begin
      $fatal(1, "Fault prevented capture of the scheduled SRAM source return");
    end
    observed_fault_sram_return++;
    @(negedge clk_i);
    unexpected_write = 0;
    delayed_bvalid   = 0;
    wait_idle(1);
    if (hbm_writes != writes_before || command_increments != 0) begin
      $fatal(1, "Fault on source return selected new work or published progress");
    end
    fault_cases++;
  endtask

  task automatic reset_during_work(input int unsigned scenario);
    int unsigned attempts;
    reset_unit();
    if (scenario == 0) begin
      stall_read = 1;
    end
    if (scenario == 1) begin
      hold_responses = 1;
    end
    if (scenario == 2) begin
      stall_sram = 1;
    end
    issue_command(scenario == 2 || scenario == 3, 34'd12288, 32'd12288, 32'd512, '0, 0);
    if (scenario == 0 || scenario == 2) begin
      wait_request(scenario == 0 ? 0 : 2);
      repeat (2) begin
        @(negedge clk_i);
      end
      if (!busy_o) begin
        $fatal(1, "MISSING_RESET: stalled active command absent");
      end
      observed_reset_stalled++;
    end else begin
      attempts = 0;
      while (!(scenario == 1 ? hbm_pending :
               sram_pending && (scenario == 4 ? sram_pending_write : !sram_pending_write))) begin
        @(negedge clk_i);
        attempts++;
        if (attempts > 1000) begin
          $fatal(1, "MISSING_RESET: accepted work absent at reset");
        end
      end
      if (!busy_o) begin
        $fatal(1, "MISSING_RESET: accepted command was idle");
      end
      if (scenario == 1) begin
        observed_reset_hbm_pending++;
      end else begin
        observed_reset_sram_pending++;
        if (sram_pending_write) begin
          observed_reset_sram_write++;
        end else begin
          observed_reset_sram_read++;
        end
      end
    end
    // Assert now: another rising edge would retire the pending SRAM operation.
    rst_ni = 0;
    checking_command = 0;
    reset_unit();
    repeat (6) begin
      @(negedge clk_i);
    end
    if (scoreboard_increment_o != 0) begin
      $fatal(1, "Reset leaked canceled progress");
    end
    run_copy(0, 16384, 16384, 1, '0, 0);
  endtask

  initial begin : stimulus
    int unsigned unused_seed;
    logic [CommandWidth-1:0] malformed_record;
    unused_seed = $value$plusargs("seed=%d", seed);
    model_random_state = seed == 0 ? 32'h1 : seed;
    stimulus_random_state = seed == 0 ? 32'h1 : seed;
    unused_seed = $value$plusargs("inject_wrong_data=%d", inject_wrong_data);
    unused_seed = $value$plusargs("inject_timeout=%d", inject_timeout);
    unused_seed = $value$plusargs("missing_reset=%d", missing_reset);
    unused_seed = $value$plusargs("missing_stall=%d", missing_stall);
    for (int unsigned i = 0; i < MODEL_BYTES; i++) begin
      hbm_memory[i]  = 8'((i * 29 + i / 7 + seed) % 256);
      sram_memory[i] = 8'((i * 13 + i / 11 + 91 + seed) % 256);
    end
    for (int unsigned i = MODEL_BYTES; i < MODEL_BYTES + ROW_BYTES; i++) begin
      sram_memory[i] = 8'((i * 13 + i / 11 + 91 + seed) % 256);
    end
    reset_unit();
    if (inject_timeout) begin
      while (1) begin
        @(negedge clk_i);
      end
    end
    if (missing_reset) begin
      if (observed_reset_hbm_pending == 0) begin
        $fatal(1, "MISSING_RESET: accepted work absent at reset");
      end
    end
    if (missing_stall) begin
      if (observed_fault_stalled == 0) begin
        $fatal(1, "MISSING_STALL: request was not observed");
      end
    end
    check_malformed_idle();
    immediate_hbm = 1;
    run_copy(0, 4096, 4096, 512, '0, 0);
    run_copy(1, 8192, 8192, 512, '0, 0);
    immediate_hbm = 0;
    if (CounterWidth == 3) begin
      run_copy(1, 32'h1123, 32'h2255, 259, CommandWidth'(128'h00000000000818000112a80000224774), 1);
    end else if (CounterWidth == 8) begin
      run_copy(1, 32'h1123, 32'h2255, 259, CommandWidth'(128'h00000000206000044aa00000891cf294), 1);
    end else begin
      $fatal(1, "No independent literal record for this counter width");
    end
    literal_records++;
    run_copy(0, 2048, 2048, 1024, '0, 0);
    run_copy(1, 6145, 6144, 1025, '0, 0);
    run_copy(0, 101, 511, 2, '0, 0);
    run_copy(1, 135, 1023, 2, '0, 0);
    for (int unsigned direction = 0; direction < 2; direction++) begin
      run_copy(1'(direction), 1024 + WORD_BYTES - 1, 2048 + 509, 1, '0, 0);
      run_copy(1'(direction), 3072 + 3, 4096 + 7, WORD_BYTES - 1, '0, 0);
      run_copy(1'(direction), 5120 + 1, 6144 + 2, WORD_BYTES, '0, 0);
      run_copy(1'(direction), 7168 + 7, 8192 + 11, WORD_BYTES + 1, '0, 0);
      run_copy(1'(direction), 9216 + 9, 10240 + 13, 511, '0, 0);
      run_copy(1'(direction), 11264 + 15, 12288 + 17, 512, '0, 0);
      run_copy(1'(direction), 13312 + 21, 14336 + 23, 513, '0, 0);
      for (int unsigned trial = 0; trial < 12; trial++) begin
        run_copy(1'(direction), 2048 + stimulus_random_next() % 512,
                 8192 + stimulus_random_next() % 512, 1 + stimulus_random_next() % 1536, '0, 0);
      end
    end
    repeat (EXTRA_WRAP_COMMANDS) begin
      run_copy(1'(successful_commands % 2), 32'd20001, 32'd24003, 1, '0, 0);
    end
    if (HbmAccessibleBytes == 35'(MODEL_BYTES)) begin
      run_copy(0, MODEL_BYTES - 1, 8388607, 1, '0, 0);
      run_copy(1, MODEL_BYTES - 1, 8388607, 1, '0, 0);
      invalid_command(34'(MODEL_BYTES), 32'd0, 32'd1);
      invalid_command(34'(MODEL_BYTES - 1), 32'd0, 32'd2);
      invalid_command(34'(MODEL_BYTES + WORD_BYTES), 32'd0, 32'd1);
    end
    for (int unsigned kind = 1; kind < 4; kind++) begin
      malformed_record = pack_transfer(0, 34'd4096, 32'd4096, 32'd1);
      malformed_record[1:0] = 2'(kind);
      malformed_command(malformed_record);
    end
    malformed_record = pack_transfer(0, 34'd4096, 32'd4096, 32'd1);
    malformed_record[RECORD_PAYLOAD_BITS] = 1;
    malformed_command(malformed_record);
    malformed_record = pack_transfer(0, 34'd4096, 32'd4096, 32'd1);
    malformed_record[CommandWidth-1] = 1;
    malformed_command(malformed_record);
    invalid_command(34'd0, 32'd0, 32'd0);
    invalid_command(34'd0, 32'd8388608, 32'd1);
    invalid_command(34'd0, 32'd8388607, 32'd2);
    invalid_command(34'd0, 32'hffffffff, 32'd2);
    invalid_command(34'h3ffffffff, 32'd0, 32'd2);
    invalid_command(34'h3fffffff0, 32'd0, 32'hffffffff);
    error_command(0, 0, 0);
    error_command(0, 0, 1);
    error_command(1, 0, 0);
    error_command(1, 0, 1);
    error_command(1, 1, 0);
    for (int unsigned endpoint = 0; endpoint < 3; endpoint++) begin
      fault_during_stall(endpoint, 0);
    end
    fault_during_stall(0, 1);
    fault_during_stall(1, 1);
    fault_during_sram_return();
    for (int unsigned scenario = 0; scenario < 5; scenario++) begin
      reset_during_work(scenario);
    end
    reset_unit();
    unexpected_read = 1;
    repeat (2) begin
      @(negedge clk_i);
    end
    unexpected_read = 0;
    wait_idle(1);
    fault_cases++;
    reset_unit();
    unexpected_write = 1;
    repeat (2) begin
      @(negedge clk_i);
    end
    unexpected_write = 0;
    wait_idle(1);
    fault_cases++;
    reset_unit();
    if (literal_records != 1 || malformed_records != 5 || idle_malformed_checks != 1 ||
        nonzero_wait_commands == 0) begin
      $fatal(1, "Required raw-command scenario did not occur");
    end
    if (increments_one == 0 || increments_two == 0 || counter_wraps == 0 ||
        immediate_reads == 0 || immediate_writes == 0 ||
        hbm_read_stalls == 0 || hbm_write_stalls == 0 || sram_stalls == 0 ||
        observed_reset_stalled != 2 || observed_reset_hbm_pending != 1 ||
        observed_reset_sram_pending != 2 || observed_fault_stalled != 5 ||
        observed_fault_sram_return != 1 || observed_reset_sram_read != 1 ||
        observed_reset_sram_write != 1) begin
      $fatal(1, "Required scenario did not occur");
    end
    $display({"RESULT status=PASS width=%0d capacity=%0d seed=%0d commands=%0d ",
              "counter_width=%0d command_width=%0d literal_records=%0d ",
              "malformed_records=%0d idle_malformed=%0d nonzero_wait_commands=%0d ",
              "fault_cases=%0d byte_checks=%0d hbm_reads=%0d hbm_writes=%0d sram_reads=%0d ",
              "sram_writes=%0d read_stalls=%0d write_stalls=%0d sram_stalls=%0d ",
              "reset_stalled=%0d reset_hbm_pending=%0d reset_sram_pending=%0d ",
              "fault_stalled=%0d increments_one=%0d increments_two=%0d counter_wraps=%0d ",
              "immediate_reads=%0d immediate_writes=%0d fault_sram_return=%0d ",
              "reset_sram_read=%0d reset_sram_write=%0d cycles=%0d"}, HbmWidth, HbmAccessibleBytes,
               seed, successful_commands, CounterWidth, CommandWidth, literal_records,
               malformed_records, idle_malformed_checks, nonzero_wait_commands, fault_cases,
               byte_checks, hbm_reads, hbm_writes, sram_reads, sram_writes, hbm_read_stalls,
               hbm_write_stalls, sram_stalls, observed_reset_stalled, observed_reset_hbm_pending,
               observed_reset_sram_pending, observed_fault_stalled, increments_one, increments_two,
               counter_wraps, immediate_reads, immediate_writes, observed_fault_sram_return,
               observed_reset_sram_read, observed_reset_sram_write, cycle_count);
    $finish;
  end
endmodule
