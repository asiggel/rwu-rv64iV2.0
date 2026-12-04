// cc_imem_tb.sv
`timescale 1ns/1ps
/*
cc_imem_tb - self-checking block test of as_imem (I-Mem) against the I-Mem
chapter of the specification (operating modes, load procedure).

  T1  load mode (im_mode_i = 1): words written with tck_i when wr_i = 1
  T2  load mode, wr_i = 0: no write, the output keeps the last read word
  T3  function mode (im_mode_i = 0): synchronous read with clk_i, the word
      appears after the rising edge, word address = addr_i[14:2]
      (addr_i[1:0] ignored)
  T4  function mode: wr_i = 1 does not write (CPU cannot write the I-Mem)
  T5  function mode ignores tck_i, load mode ignores clk_i
  T6  whole memory: 8192 words loaded through the load port, read back

Built with IMEM_NO_PRELOAD: contents undefined as on silicon.
Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_imem_tb;

  localparam int AW_C = imem_addr_width;

  logic                   clk_s, tck_s, mode_s, wr_s;
  logic [AW_C-1:0]        addr_s;
  logic [instr_width-1:0] din_s, dout_s;
  logic                   clk_en_s, tck_en_s;
  int                     pass_cnt_s, fail_cnt_s;

  as_imem DUT (.tck_i(tck_s), .clk_i(clk_s), .im_mode_i(mode_s),
               .addr_i(addr_s), .data_i(din_s), .wr_i(wr_s), .data_o(dout_s));

  // Separate, gateable clocks: clk 100 MHz, tck 10 MHz.
  always
  begin
    clk_s = 1'b0; #5;
    clk_s = clk_en_s; #5;
  end

  always
  begin
    tck_s = 1'b0; #50;
    tck_s = tck_en_s; #50;
  end

  task automatic chk(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
      pass_cnt_s++;
    else
    begin
      fail_cnt_s++;
      $display("FAIL %s: got 0x%0h, expected 0x%0h", lbl, got, exp);
    end
  endtask

  task automatic jtag_write(input logic [AW_C-1:0] a, input logic [31:0] d);
    @(negedge tck_s);
    addr_s = a; din_s = d; wr_s = 1'b1;
    @(negedge tck_s);
    wr_s = 1'b0;
  endtask

  task automatic fetch(input logic [AW_C-1:0] a, output logic [31:0] d);
    @(negedge clk_s);
    addr_s = a;
    @(negedge clk_s);
    d = dout_s;
  endtask

  function automatic logic [31:0] pattern(input int w);
    return 32'(w) * 32'h9E37_79B9 ^ 32'h0000_0013;
  endfunction

  initial
  begin
    logic [31:0] d;
    pass_cnt_s = 0; fail_cnt_s = 0;
    clk_en_s = 1'b0; tck_en_s = 1'b1;
    mode_s = 1'b1; wr_s = 1'b0; addr_s = '0; din_s = '0;

    // ---------------------------------------------------------------- T1
    $display("--- T1 load mode writes with TCK");
    jtag_write(15'h0000, 32'h0000_0013);
    jtag_write(15'h0004, 32'h0010_0093);
    jtag_write(15'h0008, 32'h0020_0113);
    jtag_write(15'h7FFC, 32'hDEAD_BEEF);

    jtag_write(15'h0010, 32'h1234_5678);

    // ---------------------------------------------------------------- T3
    // Mode switch only while the core clock stands still (load procedure).
    @(negedge tck_s);
    tck_en_s = 1'b0;
    #200;
    mode_s = 1'b0;
    #200;
    clk_en_s = 1'b1;
    $display("--- T3 function mode reads with clk_i");
    fetch(15'h0000, d); chk("T3 word 0", d, 32'h0000_0013);
    fetch(15'h0004, d); chk("T3 word 1", d, 32'h0010_0093);
    fetch(15'h0008, d); chk("T3 word 2", d, 32'h0020_0113);
    fetch(15'h0010, d); chk("T3 word 4 (written in T2)", d, 32'h1234_5678);
    fetch(15'h7FFC, d); chk("T3 last word 0x7FFC", d, 32'hDEAD_BEEF);
    fetch(15'h0006, d); chk("T3 addr_i[1:0] ignored: 0x6 -> word 1", d, 32'h0010_0093);
    @(negedge clk_s);
    addr_s = 15'h0008;
    #2;
    chk("T3 before the clock edge: previous word", dout_s, 32'h0010_0093);
    @(negedge clk_s);
    chk("T3 after the clock edge: new word", dout_s, 32'h0020_0113);

    // ---------------------------------------------------------------- T4
    $display("--- T4 function mode cannot write");
    @(negedge clk_s);
    addr_s = 15'h0000; din_s = 32'hFFFF_FFFF; wr_s = 1'b1;
    repeat (3) @(negedge clk_s);
    wr_s = 1'b0;
    fetch(15'h0000, d); chk("T4 wr_i = 1 in function mode: word 0 unchanged", d, 32'h0000_0013);

    // ---------------------------------------------------------------- T5b
    tck_en_s = 1'b1;
    fetch(15'h0004, d);
    repeat (3) @(negedge tck_s);
    chk("T5 function mode: tck_i does not disturb the read", dout_s, 32'h0010_0093);

    // ---------------------------------------------------------------- T6
    $display("--- T6 whole memory");
    clk_en_s = 1'b0;
    #200;
    mode_s = 1'b1;
    // The output holds the last word read in function mode (0x00100093).
    $display("--- T2 load mode without write keeps the output");
    @(negedge tck_s);
    addr_s = 15'h0008; wr_s = 1'b0;
    repeat (3) @(negedge tck_s);
    chk("T2 wr_i = 0: no read in load mode, output unchanged", dout_s, 32'h0010_0093);
    clk_en_s = 1'b1;
    repeat (5) @(negedge clk_s);
    chk("T5 load mode: clk_i does not read", dout_s, 32'h0010_0093);
    clk_en_s = 1'b0;
    for (int w = 0; w < imemdepth; w++)
      jtag_write(AW_C'(4*w), pattern(w));
    @(negedge tck_s);
    tck_en_s = 1'b0;
    #200;
    mode_s = 1'b0;
    #200;
    clk_en_s = 1'b1;
    begin
      int bad;
      bad = 0;
      for (int w = 0; w < imemdepth; w++)
      begin
        fetch(AW_C'(4*w), d);
        if (d !== pattern(w))
        begin
          if (bad < 5) $display("FAIL T6 word %0d: got 0x%08h, expected 0x%08h", w, d, pattern(w));
          bad++;
        end
      end
      chk("T6 8192 words read back: mismatches", 64'(bad), 64'd0);
    end

    $display("==================================================");
    $display("cc_imem_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

  initial
  begin
    #10ms;
    $display("FAIL: watchdog timeout");
    $finish;
  end

endmodule : cc_imem_tb
