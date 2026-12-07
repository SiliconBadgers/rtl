// Runs the catalogue cases emitted by isa_vectors.py against vec_simd.
module vec_isa_tb #(
  parameter int NumLanes = 4
);
  timeunit 1ns; timeprecision 1ps;

  localparam int COUNT_WIDTH = $clog2(NumLanes + 1);
  localparam int TIMEOUT_CYCLES = 500;
  localparam logic [63:0] SENTINEL = 64'hA5A5_A5A5_A5A5_A5A5;

  typedef logic [NumLanes-1:0][63:0] vector_t;

  logic clk = 0;
  logic rst_n = 0;
  logic valid = 0;
  logic strict_mode = 0;
  logic done, error, busy, faulted;
  logic [31:0] command = 0;
  logic [2:0] address = 0;
  logic memory_write = 0;
  vector_t memory_data = '0;
  vector_t memory_read;
  logic [COUNT_WIDTH-1:0] sat_add, sat_sub, sat_product, sat_convert;
  int checks, failures, commands, expected_cases;
  int inject_failure, skip_reset;

  always #5 clk = ~clk;

  vec_simd #(
    .NumLanes(NumLanes)
  ) u_dut (
    .clk_i(clk),
    .rst_ni(rst_n),
    .valid_i(valid),
    .command_i(command),
    .strict_i(strict_mode),
    .memory_reg_i(address),
    .memory_write_i(memory_write),
    .memory_wdata_i(memory_data),
    .memory_rdata_o(memory_read),
    .scalar_rdata_o(),
    .done_o(done),
    .error_o(error),
    .busy_o(busy),
    .faulted_o(faulted),
    .saturated_add_count_o(sat_add),
    .saturated_sub_count_o(sat_sub),
    .saturated_product_count_o(sat_product),
    .saturated_convert_count_o(sat_convert)
  );

  task automatic check(input bit passed, input string name, input string what);
    checks++;
    if (!passed) begin
      failures++;
      $display("FAIL %s %s", name, what);
    end
  endtask

  task automatic run(input logic [31:0] encoded, input string name, input bit want_error = 0,
                     input logic [4*COUNT_WIDTH-1:0] want_sat = 0);
    int cycles = 0;
    @(negedge clk);
    command = encoded;
    valid   = 1;
    #1;
    while (!(done || error)) begin
      @(negedge clk);
      #1;
      cycles++;
      if (cycles == TIMEOUT_CYCLES) $fatal(1, "%s timed out: %08h", name, command);
    end
    check({done, error} === {!want_error, want_error}, name, $sformatf(
          "completion %b/%b, expected error=%b", done, error, want_error));
    check({sat_convert, sat_product, sat_sub, sat_add} === want_sat, name, $sformatf(
          "saturation %h expected %h", {sat_convert, sat_product, sat_sub, sat_add}, want_sat));
    @(posedge clk);
    #1;
    valid = 0;
    #1;
    check(faulted === want_error, name, "sticky fault");
  endtask

  task automatic preload(input logic [2:0] reg_num, input vector_t value);
    @(negedge clk);
    address = reg_num;
    memory_write = 1;
    memory_data = value;
    @(posedge clk);
    #1;
    memory_write = 0;
  endtask

  task automatic check_vector(input logic [2:0] reg_num, input vector_t want, input string name);
    address = reg_num;
    #1;
    for (int lane = 0; lane < NumLanes; lane++) begin
      check(memory_read[lane] === want[lane], name, $sformatf(
            "V%0d[%0d]=%h expected %h", reg_num, lane, memory_read[lane], want[lane]));
    end
  endtask

  initial begin
    string vectors_path;
    string name;
    int source, scanned, strict_case, want_error, want_vl, start_vl;
    logic [31:0] encoded;
    logic [4*COUNT_WIDTH-1:0] want_sat;
    logic [NumLanes-1:0] want_pred, mask;
    vector_t a, b, c, d, second, mask_data;

    if (!$value$plusargs(
        "vectors=%s", vectors_path
      ) || !$value$plusargs(
        "cases=%d", expected_cases
      ))
      $fatal(1, "Missing vectors or case count");
    if (!$value$plusargs("inject_failure=%d", inject_failure)) inject_failure = 0;
    if (!$value$plusargs("skip_reset=%d", skip_reset)) skip_reset = 0;
    source = $fopen(vectors_path, "r");
    if (source == 0) $fatal(1, "Could not open %s", vectors_path);
    while ($fscanf(
      source,
      "%s %h %d %d %h %d %h %h %d",
      name,
      encoded,
      strict_case,
      want_error,
      want_sat,
      want_vl,
      want_pred,
      mask,
      start_vl
    ) == 9) begin
      commands++;
      scanned = 0;
      for (int lane = 0; lane < NumLanes; lane++) scanned += $fscanf(source, "%h", a[lane]);
      for (int lane = 0; lane < NumLanes; lane++) scanned += $fscanf(source, "%h", b[lane]);
      for (int lane = 0; lane < NumLanes; lane++) scanned += $fscanf(source, "%h", c[lane]);
      for (int lane = 0; lane < NumLanes; lane++) scanned += $fscanf(source, "%h", d[lane]);
      for (int lane = 0; lane < NumLanes; lane++) scanned += $fscanf(source, "%h", second[lane]);
      if (scanned != 5 * NumLanes) $fatal(1, "%s: malformed operands", name);

      @(negedge clk);
      strict_mode = 0;
      // PAND leaves VL nonzero for the following PNOT case.
      if (!(skip_reset && commands == 3)) begin
        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
      end
      check(u_dut.vl === 0 && faulted === 0 && busy === 0, name, "reset prerequisites");
      preload(1, a);
      preload(2, b);
      preload(3, c);
      preload(4, encoded[17:13] == 4 ? a : {NumLanes{SENTINEL}});
      preload(5, {NumLanes{SENTINEL}});
      if (start_vl != 0) begin
        run(32'h0002_4000, "SETVL 1");
        run(32'h20E2_5200, "ADD.U32 S0 = 1 + 1");
        run(32'h20E1_0800, "ADD.U32 S0 = 2 + 2");
        run(32'h20E6_5200, "ADD.U32 S1 = 1 + 1");
        run(32'h0001_0000, "SETVL S0");
        if (NumLanes == 8) begin
          run(32'h20E9_0800, "ADD.U32 S2 = 4 + 4");
          run(32'h0001_4000, "SETVL S2");
        end
        run(32'hC0B2_6000, "COPY64 S4 = all ones");
        run(32'hC0B6_6000, "COPY64 S5 = all ones");
      end
      if (mask != 0) begin
        for (int lane = 0; lane < NumLanes; lane++) mask_data[lane] = 64'(mask[lane]);
        preload(6, mask_data);
        run(32'h2484_D200, "EQ.I32 P1 = (V6 == 1)");
        run(32'h0088_2000, "PNOT P2 = !P1");
      end
      if (start_vl == 4 && NumLanes == 8) run(32'h0001_0000, "SETVL S0");
      if (start_vl == 2) run(32'h0001_2000, "SETVL S1");
      strict_mode = strict_case != 0;
      run(encoded, name, want_error != 0, want_sat);
      check(u_dut.vl === 32'(want_vl), name, "VL");
      check(u_dut.u_register_file.p_reg[1] === want_pred, name, "P1");
      if (encoded[21:18] == 12 && !want_error) begin
        check(u_dut.u_register_file.s_reg[4] === d[0], name, $sformatf(
              "S4=%h expected %h", u_dut.u_register_file.s_reg[4], d[0]));
        d[0] = SENTINEL;
      end else begin
        check(u_dut.u_register_file.s_reg[4] === (start_vl == 0 ? 64'b0 : '1), name,
              "unexpected S4 write");
      end
      if (encoded[7:3] == 13 && encoded[31:29] == 5 && !want_error) begin
        check(u_dut.u_register_file.s_reg[5] === second[0], name, $sformatf(
              "S5=%h expected %h", u_dut.u_register_file.s_reg[5], second[0]));
        second[0] = SENTINEL;
      end else begin
        check(u_dut.u_register_file.s_reg[5] === (start_vl == 0 ? 64'b0 : '1), name,
              "unexpected S5 write");
      end
      if (inject_failure && commands == 1) d[0] ^= 1;
      check_vector(4, d, name);
      check_vector(5, second, name);
    end
    if (!$feof(source)) $fatal(1, "Malformed case header");
    $fclose(source);
    check(commands == expected_cases && checks > commands, "suite", "required cases");
    $display("RESULT vec_isa_tb status=%s commands=%0d checks=%0d failures=%0d",
             failures == 0 ? "PASS" : "FAIL", commands, checks, failures);
    if (failures != 0) $fatal(1, "SIMD ISA regression failed");
    $finish;
  end
endmodule
