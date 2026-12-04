// cc_dmem_tb.sv
`timescale 1ns/1ps
/*
cc_dmem_tb - self-checking block test of as_dmem_top (D-Mem0) against the
D-Mem chapter of the specification (store/load tables, bus rules, timing).

  T1  SD/LD: whole doubleword, several words, top word of the 8 KiB
  T2  SB to every byte lane: only that byte changes; LB sign-extends,
      LBU zero-extends every lane
  T3  SH to every halfword lane, LH/LHU
  T4  SW to both word lanes, LW/LWU
  T5  bus rules: partial SEL -> no ACK, no write; STB = 0 or CYC = 0 ->
      no ACK, no write; ACK in the same cycle as STB
  T6  synchronous read: the read register follows the address one clock
      later; read during idle bus cycles (STB = 0) still updates it
  T7  random stores of all sizes against a byte-array reference model,
      read back with all load types

The reference is a byte array mem_ref_s, independent of the RTL lane logic.
Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_dmem_tb;

  localparam int AW_C   = dmem_addr_width;
  localparam int NBYT_C = dmemdepth * 8;
  localparam logic [6:0] OP_LOAD_C  = 7'b0000011;
  localparam logic [6:0] OP_STORE_C = 7'b0100011;

  logic              clk_s, rst_s;
  logic [AW_C-1:0]   addr_s;
  logic [63:0]       wdat_s, rdat_s;
  logic              we_s, stb_s, cyc_s, ack_s;
  logic [7:0]        sel_s;
  logic [6:0]        opcode_s;
  logic [2:0]        func3_s;
  logic [7:0]        mem_ref_s [NBYT_C];
  logic [63:0]       v_s;
  int                pass_cnt_s, fail_cnt_s;

  as_dmem_top #(AW_C) DUT (
    .clk_i(clk_s), .rst_i(rst_s),
    .wbdAddr_i(addr_s), .wbdDat_i(wdat_s), .wbdDat_o(rdat_s),
    .wbdWe_i(we_s), .wbdSel_i(sel_s), .wbdStb_i(stb_s),
    .wbdAck_o(ack_s), .wbdCyc_i(cyc_s),
    .opcode_i(opcode_s), .func3_i(func3_s));

  always
  begin
    clk_s = 1'b0; #5;
    clk_s = 1'b1; #5;
  end

  task automatic chk(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
      pass_cnt_s++;
    else
    begin
      fail_cnt_s++;
      $display("FAIL %s: got 0x%016h, expected 0x%016h", lbl, got, exp);
    end
  endtask

  task automatic bus_idle();
    stb_s = 1'b0; cyc_s = 1'b0; we_s = 1'b0; sel_s = 8'hFF;
    opcode_s = 7'b0010011; func3_s = 3'b000; wdat_s = '0;
  endtask

  // size: 0 = byte, 1 = half, 2 = word, 3 = double (func3 of the store)
  task automatic store(input logic [AW_C-1:0] a, input logic [63:0] d, input logic [2:0] f3);
    int n;
    @(negedge clk_s);
    addr_s = a; wdat_s = d; we_s = 1'b1; stb_s = 1'b1; cyc_s = 1'b1; sel_s = 8'hFF;
    opcode_s = OP_STORE_C; func3_s = f3;
    @(posedge clk_s);
    n = 1 << f3[1:0];
    for (int i = 0; i < n; i++)
      mem_ref_s[a + i] = d[8*i +: 8];
    @(negedge clk_s);
    bus_idle();
  endtask

  // Address in one cycle (EXEC_ST), data taken in the next (EXECLD_ST)
  // with address, opcode and func3 unchanged, as the CPU does.
  task automatic load(input logic [AW_C-1:0] a, input logic [2:0] f3, output logic [63:0] d);
    @(negedge clk_s);
    addr_s = a; we_s = 1'b0; stb_s = 1'b1; cyc_s = 1'b1; sel_s = 8'hFF;
    opcode_s = OP_LOAD_C; func3_s = f3;
    @(negedge clk_s);
    d = rdat_s;
    bus_idle();
  endtask

  function automatic logic [63:0] ref_load(input logic [AW_C-1:0] a, input logic [2:0] f3);
    logic [63:0] v;
    int n;
    n = 1 << f3[1:0];
    v = '0;
    for (int i = 0; i < n; i++)
      v[8*i +: 8] = mem_ref_s[a + i];
    if (!f3[2])
      case (f3[1:0])
        2'd0: v = {{56{v[7]}},  v[7:0]};
        2'd1: v = {{48{v[15]}}, v[15:0]};
        2'd2: v = {{32{v[31]}}, v[31:0]};
        default: ;
      endcase
    return v;
  endfunction

  task automatic chk_load(input string lbl, input logic [AW_C-1:0] a, input logic [2:0] f3);
    logic [63:0] d;
    load(a, f3, d);
    chk($sformatf("%s addr 0x%04h func3 %0d", lbl, a, f3), d, ref_load(a, f3));
  endtask

  initial
  begin
    logic [63:0] d;
    logic        ack;
    pass_cnt_s = 0; fail_cnt_s = 0;
    bus_idle();
    addr_s = '0;
    rst_s = 1'b1;
    repeat (3) @(posedge clk_s);
    rst_s = 1'b0;

    // The array is not reset: give every word a defined value first.
    for (int w = 0; w < dmemdepth; w++)
      store(AW_C'(8*w), {32'(w) ^ 32'hA5A5_0000, 32'(~w)}, 3'b011);

    // ---------------------------------------------------------------- T1
    $display("--- T1 SD/LD");
    store(13'h0000, 64'h0123_4567_89AB_CDEF, 3'b011);
    store(13'h0008, 64'hFEDC_BA98_7654_3210, 3'b011);
    store(13'h1FF8, 64'h8000_0000_0000_0001, 3'b011);
    chk_load("T1 LD", 13'h0000, 3'b011);
    chk_load("T1 LD", 13'h0008, 3'b011);
    chk_load("T1 LD top word", 13'h1FF8, 3'b011);
    load(13'h0000, 3'b011, d);
    chk("T1 LD absolute value", d, 64'h0123_4567_89AB_CDEF);

    // ---------------------------------------------------------------- T2
    $display("--- T2 SB / LB / LBU");
    store(13'h0100, 64'h1111_2222_3333_4444, 3'b011);
    for (int n = 0; n < 8; n++)
    begin
      store(13'h0100 + 13'(n), 64'hFFFF_FFFF_FFFF_FF80 | 64'(n), 3'b000);
      chk_load($sformatf("T2 after SB lane %0d: LD", n), 13'h0100, 3'b011);
    end
    for (int n = 0; n < 8; n++)
    begin
      chk_load("T2 LB", 13'h0100 + 13'(n), 3'b000);
      chk_load("T2 LBU", 13'h0100 + 13'(n), 3'b100);
    end
    load(13'h0103, 3'b000, d);
    chk("T2 LB 0x83 sign-extended", d, 64'hFFFF_FFFF_FFFF_FF83);
    load(13'h0103, 3'b100, d);
    chk("T2 LBU 0x83 zero-extended", d, 64'h0000_0000_0000_0083);

    // ---------------------------------------------------------------- T3
    $display("--- T3 SH / LH / LHU");
    store(13'h0200, 64'h0, 3'b011);
    for (int n = 0; n < 4; n++)
    begin
      store(13'h0200 + 13'(2*n), 64'h0000_0000_0000_8000 | 64'(n << 4), 3'b001);
      chk_load($sformatf("T3 after SH lane %0d: LD", n), 13'h0200, 3'b011);
      chk_load("T3 LH", 13'h0200 + 13'(2*n), 3'b001);
      chk_load("T3 LHU", 13'h0200 + 13'(2*n), 3'b101);
    end

    // ---------------------------------------------------------------- T4
    $display("--- T4 SW / LW / LWU");
    store(13'h0300, 64'h0, 3'b011);
    store(13'h0300, 64'hDEAD_BEEF_8765_4321, 3'b010);
    chk_load("T4 after SW lane 0: LD", 13'h0300, 3'b011);
    store(13'h0304, 64'h0000_0000_1234_5678, 3'b010);
    chk_load("T4 after SW lane 1: LD", 13'h0300, 3'b011);
    chk_load("T4 LW", 13'h0300, 3'b010);
    chk_load("T4 LWU", 13'h0300, 3'b110);
    chk_load("T4 LW", 13'h0304, 3'b010);
    load(13'h0300, 3'b010, d);
    chk("T4 LW 0x87654321 sign-extended", d, 64'hFFFF_FFFF_8765_4321);

    // ---------------------------------------------------------------- T5
    $display("--- T5 bus rules");
    store(13'h0400, 64'h5555_5555_5555_5555, 3'b011);
    @(negedge clk_s);
    addr_s = 13'h0400; wdat_s = '1; we_s = 1'b1; stb_s = 1'b1; cyc_s = 1'b1;
    opcode_s = OP_STORE_C; func3_s = 3'b011; sel_s = 8'h0F;
    #1 ack = ack_s;
    chk("T5 partial SEL: no ACK", 64'(ack), 64'd0);
    @(negedge clk_s);
    sel_s = 8'hFF; stb_s = 1'b0;
    #1 ack = ack_s;
    chk("T5 STB = 0: no ACK", 64'(ack), 64'd0);
    @(negedge clk_s);
    stb_s = 1'b1; cyc_s = 1'b0;
    #1 ack = ack_s;
    chk("T5 CYC = 0: no ACK", 64'(ack), 64'd0);
    @(negedge clk_s);
    bus_idle();
    chk_load("T5 none of the three wrote", 13'h0400, 3'b011);
    @(negedge clk_s);
    addr_s = 13'h0408; we_s = 1'b0; stb_s = 1'b1; cyc_s = 1'b1; sel_s = 8'hFF;
    #1 ack = ack_s;
    chk("T5 full SEL read: ACK in the same cycle", 64'(ack), 64'd1);
    @(negedge clk_s);
    bus_idle();

    // ---------------------------------------------------------------- T6
    $display("--- T6 synchronous read");
    store(13'h0500, 64'hAAAA_0000_0000_0001, 3'b011);
    store(13'h0508, 64'hBBBB_0000_0000_0002, 3'b011);
    @(negedge clk_s);
    addr_s = 13'h0500; opcode_s = OP_LOAD_C; func3_s = 3'b011;
    @(negedge clk_s);
    chk("T6 STB = 0: read register still follows the address", rdat_s, 64'hAAAA_0000_0000_0001);
    addr_s = 13'h0508;
    #1;
    chk("T6 before the clock edge: old word", rdat_s, 64'hAAAA_0000_0000_0001);
    @(negedge clk_s);
    chk("T6 after the clock edge: new word", rdat_s, 64'hBBBB_0000_0000_0002);
    bus_idle();

    // ---------------------------------------------------------------- T7
    $display("--- T7 random stores and loads against the reference");
    for (int k = 0; k < 2000; k++)
    begin
      logic [2:0]      f3;
      logic [AW_C-1:0] a;
      f3 = 3'($urandom_range(0, 3));
      a  = AW_C'($urandom_range(0, NBYT_C - 1)) & ~AW_C'((1 << f3) - 1);
      if ($urandom_range(0, 1))
        store(a, {$urandom, $urandom}, f3);
      else
      begin
        f3 = 3'($urandom_range(0, 6));
        a  = a & ~AW_C'((1 << f3[1:0]) - 1);
        chk_load("T7 random load", a, f3);
      end
    end
    for (int w = 0; w < dmemdepth; w++)
      chk_load("T7 final compare", AW_C'(8*w), 3'b011);

    $display("==================================================");
    $display("cc_dmem_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

  initial
  begin
    #5ms;
    $display("FAIL: watchdog timeout");
    $finish;
  end

endmodule : cc_dmem_tb
