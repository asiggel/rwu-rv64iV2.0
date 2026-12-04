// cc_regfile_tb.sv
`timescale 1ns/1ps
/*
cc_regfile_tb - self-checking block test of as_regfile, both variants:
WBR = 0 (Variant A, as_cpux) and WBR = 1 (Variant B, cc_cpupipefwd).

  T1  reset: all 32 registers read 0 on both ports
  T2  every register x1..x31 written and read back on both ports
  T3  x0: a write is ignored, x0 always reads 0 (also with WBR bypass)
  T4  we_i = 0: no write
  T5  write and read of the same register in one cycle:
      WBR = 0 -> old value until the clock edge, new value after it
      WBR = 1 -> new value already before the clock edge
  T6  asynchronous reset while running clears all registers
  T7  5000 random writes/reads against a reference array

Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_regfile_tb;

  logic                    clk_s, rst_s, we_s;
  logic [rwaddr_width-1:0] ra1_s, ra2_s, wa_s;
  logic [reg_width-1:0]    wd_s;
  logic [reg_width-1:0]    rd1_0_s, rd2_0_s, rd1_1_s, rd2_1_s;
  logic [reg_width-1:0]    ref_s [nr_regs];
  // Initialised at the declaration (Verilator 5.049, see cc_instr_decode_tb).
  int                      pass_cnt_s = 0, fail_cnt_s = 0;

  as_regfile #(.WBR(0)) DUT0 (.clk_i(clk_s), .rst_i(rst_s), .we_i(we_s),
    .raddr01_i(ra1_s), .raddr02_i(ra2_s), .waddr01_i(wa_s), .wdata01_i(wd_s),
    .rdata01_o(rd1_0_s), .rdata02_o(rd2_0_s));

  as_regfile #(.WBR(1)) DUT1 (.clk_i(clk_s), .rst_i(rst_s), .we_i(we_s),
    .raddr01_i(ra1_s), .raddr02_i(ra2_s), .waddr01_i(wa_s), .wdata01_i(wd_s),
    .rdata01_o(rd1_1_s), .rdata02_o(rd2_1_s));

  always
  begin
    clk_s = 1'b0; #5;
    clk_s = 1'b1; #5;
  end

  task automatic chk(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
      pass_cnt_s = pass_cnt_s + 1;
    else
    begin
      fail_cnt_s = fail_cnt_s + 1;
      if (fail_cnt_s <= 20)
        $display("FAIL %s: got 0x%016h, expected 0x%016h", lbl, got, exp);
    end
  endtask

  // Reads both ports of both instances for registers a and b.
  task automatic chk_read(input string lbl, input int a, input int b);
    ra1_s = 5'(a); ra2_s = 5'(b);
    #1;
    chk($sformatf("%s WBR0 port1 x%0d", lbl, a), rd1_0_s, ref_s[a]);
    chk($sformatf("%s WBR0 port2 x%0d", lbl, b), rd2_0_s, ref_s[b]);
    chk($sformatf("%s WBR1 port1 x%0d", lbl, a), rd1_1_s, ref_s[a]);
    chk($sformatf("%s WBR1 port2 x%0d", lbl, b), rd2_1_s, ref_s[b]);
  endtask

  task automatic write(input int a, input logic [63:0] d);
    @(negedge clk_s);
    wa_s = 5'(a); wd_s = d; we_s = 1'b1;
    @(posedge clk_s);
    if (a != 0) ref_s[a] = d;
    @(negedge clk_s);
    we_s = 1'b0;
  endtask

  initial
  begin
    we_s = 1'b0; wa_s = '0; wd_s = '0; ra1_s = '0; ra2_s = '0;
    foreach (ref_s[i]) ref_s[i] = '0;
    rst_s = 1'b1;
    repeat (2) @(posedge clk_s);
    @(negedge clk_s);
    rst_s = 1'b0;

    // ---------------------------------------------------------------- T1
    $display("--- T1 reset");
    for (int i = 0; i < nr_regs; i++)
      chk_read("T1 reset", i, nr_regs - 1 - i);

    // ---------------------------------------------------------------- T2
    $display("--- T2 write/read all registers");
    for (int i = 1; i < nr_regs; i++)
      write(i, {32'(i) * 32'h0101_0101, ~(32'(i) * 32'h1F1F_0001)});
    for (int i = 0; i < nr_regs; i++)
      chk_read("T2", i, (i + 7) % nr_regs);

    // ---------------------------------------------------------------- T3
    $display("--- T3 x0");
    write(0, 64'hFFFF_FFFF_FFFF_FFFF);
    chk_read("T3 after write to x0", 0, 0);
    @(negedge clk_s);
    wa_s = 5'd0; wd_s = 64'hDEAD; we_s = 1'b1; ra1_s = 5'd0; ra2_s = 5'd0;
    #1;
    chk("T3 WBR1 bypass does not apply to x0, port1", rd1_1_s, 64'h0);
    chk("T3 WBR1 bypass does not apply to x0, port2", rd2_1_s, 64'h0);
    @(negedge clk_s);
    we_s = 1'b0;

    // ---------------------------------------------------------------- T4
    $display("--- T4 we_i = 0");
    @(negedge clk_s);
    wa_s = 5'd5; wd_s = 64'h1234_5678_9ABC_DEF0; we_s = 1'b0;
    repeat (2) @(negedge clk_s);
    chk_read("T4 no write with we_i = 0", 5, 5);

    // ---------------------------------------------------------------- T5
    $display("--- T5 write and read in the same cycle");
    @(negedge clk_s);
    wa_s = 5'd9; wd_s = 64'hA5A5_5A5A_0F0F_F0F0; we_s = 1'b1; ra1_s = 5'd9; ra2_s = 5'd9;
    #1;
    chk("T5 WBR0 before the edge: old value", rd1_0_s, ref_s[9]);
    chk("T5 WBR0 port2 before the edge: old value", rd2_0_s, ref_s[9]);
    chk("T5 WBR1 before the edge: new value (bypass)", rd1_1_s, 64'hA5A5_5A5A_0F0F_F0F0);
    chk("T5 WBR1 port2 before the edge: new value (bypass)", rd2_1_s, 64'hA5A5_5A5A_0F0F_F0F0);
    ra2_s = 5'd10;
    #1;
    chk("T5 WBR1 other register: no bypass", rd2_1_s, ref_s[10]);
    @(posedge clk_s);
    ref_s[9] = 64'hA5A5_5A5A_0F0F_F0F0;
    @(negedge clk_s);
    we_s = 1'b0;
    chk_read("T5 after the edge", 9, 9);

    // ---------------------------------------------------------------- T6
    $display("--- T6 asynchronous reset");
    #2;
    rst_s = 1'b1;
    #1;
    foreach (ref_s[i]) ref_s[i] = '0;
    for (int i = 0; i < nr_regs; i++)
      chk_read("T6 reset while running", i, i);
    @(negedge clk_s);
    rst_s = 1'b0;

    // ---------------------------------------------------------------- T7
    $display("--- T7 random");
    for (int k = 0; k < 5000; k++)
    begin
      int a, b;
      if ($urandom_range(0, 1))
        write($urandom_range(0, nr_regs - 1), {$urandom, $urandom});
      a = $urandom_range(0, nr_regs - 1);
      b = $urandom_range(0, nr_regs - 1);
      chk_read("T7", a, b);
    end

    $display("==================================================");
    $display("cc_regfile_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

endmodule : cc_regfile_tb
