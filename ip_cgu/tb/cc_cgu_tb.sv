// cc_cgu_tb.sv
`timescale 1ns/1ps
/*
cc_cgu_tb - self-checking block test of as_cgu_top / as_cgucore against the
CGU chapter of the specification. Replaces cc_tb_cgu_top.sv.

  T1  reset: all four clock outputs 1 while rst_i = 1
  T2  first falling edge of every output div/2 + 1 clk_i cycles after the
      reset release
  T3  period and high time of clk_core_o, clk_qspi_o, clk_bus1_o,
      clk_bus2_o over several periods, no extra edges
  T4  reset asserted while running: outputs go to 1 at once (asynchronous)
  T5  CGU_ID: reads 0x10, writes ignored, partial byte select gets no ACK,
      other offsets read 0

The bus runs on clk_core_o as in the chip (clk_div_s). clk_i = 100 MHz.
Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_cgu_tb;

  localparam real TCLK_C = 10.0;

  logic                      clk_s, rst_s;
  logic                      clk_core_s, clk_qspi_s, clk_bus1_s, clk_bus2_s;
  logic [cgu_addr_width-1:0] addr_s;
  logic [reg_width-1:0]      wdat_s, rdat_s;
  logic                      we_s, stb_s, cyc_s, ack_s;
  logic [wbdSel-1:0]         sel_s;
  logic [63:0]               v_s;
  int                        pass_cnt_s, fail_cnt_s;

  as_cgu_top #(cgu_addr_width) DUT (
    .clk_i(clk_s), .clk_wb_i(clk_core_s), .rst_i(rst_s), .rst_wb_i(rst_s),
    .wbdAddr_i(addr_s), .wbdDat_i(wdat_s), .wbdDat_o(rdat_s),
    .wbdWe_i(we_s), .wbdSel_i(sel_s), .wbdStb_i(stb_s),
    .wbdAck_o(ack_s), .wbdCyc_i(cyc_s),
    .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
    .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
    .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
    .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
    .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
    .clk_bus1_o(clk_bus1_s), .clk_bus2_o(clk_bus2_s),
    .clk_qspi_o(clk_qspi_s), .clk_core_o(clk_core_s));

  always
  begin
    clk_s = 1'b0; #(TCLK_C/2);
    clk_s = 1'b1; #(TCLK_C/2);
  end

  task automatic chk(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
    begin
      pass_cnt_s++;
      $display("PASS %s", lbl);
    end
    else
    begin
      fail_cnt_s++;
      $display("FAIL %s: got %0d (0x%0h), expected %0d (0x%0h)", lbl, got, got, exp, exp);
    end
  endtask

  // Count clk_i rising edges until the selected output falls.
  task automatic edges_to_fall(input int sel, output int n);
    logic prev, cur;
    n = 0;
    prev = 1'b1;
    forever
    begin
      @(posedge clk_s); #1;
      n++;
      case (sel)
        0: cur = clk_core_s;
        1: cur = clk_qspi_s;
        2: cur = clk_bus1_s;
        default: cur = clk_bus2_s;
      endcase
      if (prev && !cur) break;
      prev = cur;
      if (n > 1000) break;
    end
  endtask

  // Sample the output at every clk_i edge for k periods after a falling
  // edge: high time, period and number of rising edges.
  task automatic measure(input string name, input int sel, input int div);
    int high, edges, n;
    logic prev, cur;
    edges_to_fall(sel, n);
    high = 0; edges = 0; prev = 1'b0;
    for (int i = 0; i < 4*div; i++)
    begin
      @(posedge clk_s); #1;
      case (sel)
        0: cur = clk_core_s;
        1: cur = clk_qspi_s;
        2: cur = clk_bus1_s;
        default: cur = clk_bus2_s;
      endcase
      high += cur;
      if (!prev && cur) edges++;
      prev = cur;
    end
    chk($sformatf("T3 %s: 4 periods of %0d clk_i -> 4 rising edges", name, div),
        64'(edges), 64'd4);
    chk($sformatf("T3 %s: high time div/2 = %0d clk_i", name, div/2),
        64'(high), 64'(4*(div/2)));
  endtask

  task automatic bus_idle();
    stb_s = 1'b0; cyc_s = 1'b0; we_s = 1'b0; sel_s = '1;
    addr_s = '0; wdat_s = '0;
  endtask

  task automatic bus_write(input logic [7:0] a, input logic [63:0] d, input logic [7:0] sel,
                           output logic ack);
    @(posedge clk_core_s); #1;
    addr_s = a; wdat_s = d; sel_s = sel; we_s = 1'b1; stb_s = 1'b1; cyc_s = 1'b1;
    #1 ack = ack_s;
    @(posedge clk_core_s); #1;
    bus_idle();
  endtask

  task automatic bus_read(input logic [7:0] a, output logic [63:0] d);
    @(posedge clk_core_s); #1;
    addr_s = a; we_s = 1'b0; stb_s = 1'b1; cyc_s = 1'b1;
    #1 d = rdat_s;
    @(posedge clk_core_s); #1;
    bus_idle();
  endtask

  initial
  begin
    int n;
    logic ack;
    pass_cnt_s = 0; fail_cnt_s = 0;
    bus_idle();
    rst_s = 1'b1;

    // ---------------------------------------------------------------- T1
    $display("--- T1 reset");
    repeat (20) @(posedge clk_s);
    #1;
    chk("T1 rst_i = 1: all clocks 1",
        64'({clk_core_s, clk_qspi_s, clk_bus1_s, clk_bus2_s}), 64'hF);

    // ---------------------------------------------------------------- T2
    $display("--- T2 first falling edge after reset");
    @(negedge clk_s);
    rst_s = 1'b0;
    fork
      begin edges_to_fall(0, n); chk("T2 clk_core_o falls after div/2+1 = 41 clk_i", 64'(n), 64'(clk_core_div/2 + 1)); end
      begin int m; edges_to_fall(1, m); chk("T2 clk_qspi_o falls after div/2+1 = 3 clk_i", 64'(m), 64'(clk_qspi_div/2 + 1)); end
      begin int m; edges_to_fall(2, m); chk("T2 clk_bus1_o falls after div/2+1 = 41 clk_i", 64'(m), 64'(clk_bus1_div/2 + 1)); end
      begin int m; edges_to_fall(3, m); chk("T2 clk_bus2_o falls after div/2+1 = 51 clk_i", 64'(m), 64'(clk_bus2_div/2 + 1)); end
    join

    // ---------------------------------------------------------------- T3
    $display("--- T3 period and duty cycle");
    fork
      measure("clk_core_o", 0, clk_core_div);
      measure("clk_qspi_o", 1, clk_qspi_div);
      measure("clk_bus1_o", 2, clk_bus1_div);
      measure("clk_bus2_o", 3, clk_bus2_div);
    join

    // ---------------------------------------------------------------- T5
    $display("--- T5 CGU_ID");
    bus_read(8'h00, v_s);
    chk("T5 CGU_ID = 0x10", v_s, 64'h10);
    bus_write(8'h00, 64'hDEAD_BEEF_CAFE_F00D, 8'hFF, ack);
    chk("T5 write is acknowledged", 64'(ack), 64'd1);
    bus_read(8'h00, v_s);
    chk("T5 write to CGU_ID ignored", v_s, 64'h10);
    bus_write(8'h00, 64'h1111, 8'h0F, ack);
    chk("T5 partial byte select: no ACK", 64'(ack), 64'd0);
    bus_read(8'h08, v_s);
    chk("T5 offset 0x08 reads 0", v_s, 64'h0);
    bus_read(8'hF8, v_s);
    chk("T5 offset 0xF8 reads 0", v_s, 64'h0);

    // ---------------------------------------------------------------- T4
    $display("--- T4 reset while running");
    @(negedge clk_core_s);
    #(3*TCLK_C + 2);
    rst_s = 1'b1;
    #1;
    chk("T4 rst_i = 1: all clocks 1 at once",
        64'({clk_core_s, clk_qspi_s, clk_bus1_s, clk_bus2_s}), 64'hF);
    repeat (5) @(posedge clk_s);
    @(negedge clk_s);
    rst_s = 1'b0;
    edges_to_fall(0, n);
    chk("T4 restart: clk_core_o falls after 41 clk_i", 64'(n), 64'(clk_core_div/2 + 1));

    $display("==================================================");
    $display("cc_cgu_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

  initial
  begin
    #2ms;
    $display("FAIL: watchdog timeout");
    $finish;
  end

endmodule : cc_cgu_tb
