// UltraScale+ clock generator: 250 MHz * 4.5 / 2.5 = 450 MHz.
module platform_hbm_clock (
  input  logic clk_250m_i,
  input  logic rst_ni,
  output logic clk_450m_o,
  output logic locked_o
);
  logic feedback;
  logic feedback_buffered;
  logic clock_unbuffered;

  MMCME4_ADV #(
    .BANDWIDTH("OPTIMIZED"),
    .COMPENSATION("AUTO"),
    .DIVCLK_DIVIDE(1),
    .CLKFBOUT_MULT_F(4.5),
    .CLKOUT0_DIVIDE_F(2.5),
    .CLKIN1_PERIOD(4.0),
    .STARTUP_WAIT("FALSE")
  ) u_mmcm (
    .CLKIN1(clk_250m_i),
    .CLKIN2(1'b0),
    .CLKINSEL(1'b1),
    .CLKFBIN(feedback_buffered),
    .CLKFBOUT(feedback),
    .CLKFBOUTB(),
    .CLKOUT0(clock_unbuffered),
    .CLKOUT0B(),
    .CLKOUT1(),
    .CLKOUT1B(),
    .CLKOUT2(),
    .CLKOUT2B(),
    .CLKOUT3(),
    .CLKOUT3B(),
    .CLKOUT4(),
    .CLKOUT5(),
    .CLKOUT6(),
    .LOCKED(locked_o),
    .CLKINSTOPPED(),
    .CLKFBSTOPPED(),
    .DADDR(7'b0),
    .DCLK(1'b0),
    .DEN(1'b0),
    .DI(16'b0),
    .DO(),
    .DRDY(),
    .DWE(1'b0),
    .CDDCDONE(),
    .CDDCREQ(1'b0),
    .PSCLK(1'b0),
    .PSEN(1'b0),
    .PSINCDEC(1'b0),
    .PSDONE(),
    .PWRDWN(1'b0),
    .RST(!rst_ni)
  );
  BUFG u_feedback_buffer (
    .I(feedback),
    .O(feedback_buffered)
  );
  BUFG u_output_buffer (
    .I(clock_unbuffered),
    .O(clk_450m_o)
  );
endmodule
