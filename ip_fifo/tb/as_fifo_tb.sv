`timescale 1ns/1ps
// =============================================================================
// as_fifo_tb.sv  --  self-checking testbench
//
// Covers:
//   1. Reset and flush
//   2. Sequential writes until full
//   3. Sequential reads until empty
//   4. Simultaneous read+write (FIFO not stalled)
//   5. Write-when-full rejection
//   6. Read-when-empty rejection
//   7. half_full_o / half_empty_o thresholds
//   8. level_o tracking
//   9. almost_full_o / almost_empty_o thresholds
//  10. read + write while full
//  11. read + write while empty (read ignored, word kept)
// The DUT is ip_fifo/src/as_fifo.sv. Until 2026-12-04 this file carried its
// own, outdated copy of as_fifo (synchronous reset) and tested that copy.
// =============================================================================
module as_fifo_tb;

  // DUT parameters
  localparam int DW    = 64;
  localparam int DEPTH = 16;
  localparam int HALF  = DEPTH / 2;

  // DUT ports
  logic               rst_i, clk_i, flush_i;
  logic               wr_en_i;
  logic [DW-1:0]      data_wr_i;
  logic               full_o, almost_full_o, half_full_o;
  logic               rd_en_i;
  logic [DW-1:0]      data_rd_o;
  logic               empty_o, almost_empty_o, half_empty_o;
  logic [$clog2(DEPTH):0] level_o;

  // Instantiate DUT
  as_fifo #(.DATA_WIDTH(DW), .FIFO_DEPTH(DEPTH)) dut (.*);

  // 100 MHz clock
  initial clk_i = 0;
  always #5 clk_i = ~clk_i;

  // Stimuli change at the falling edge, so the DUT flip-flops never race
  // with the testbench at the rising edge.
  // Helper task: single write
  task automatic write_word(input logic [DW-1:0] d);
    @(negedge clk_i);
    wr_en_i    = 1'b1;
    data_wr_i  = d;
    rd_en_i    = 1'b0;
    flush_i    = 1'b0;
    @(negedge clk_i);
    wr_en_i    = 1'b0;
  endtask

  // Helper task: single read, returns data. First-word fall-through:
  // data_rd_o shows the head before the read; rd_en_i removes it.
  task automatic read_word(output logic [DW-1:0] d);
    @(negedge clk_i);
    rd_en_i    = 1'b1;
    wr_en_i    = 1'b0;
    flush_i    = 1'b0;
    #1;
    d          = data_rd_o;
    @(negedge clk_i);
    rd_en_i    = 1'b0;
  endtask

  // Helper: apply reset
  task automatic do_reset;
    rst_i     = 1'b1;
    wr_en_i   = 1'b0;
    rd_en_i   = 1'b0;
    flush_i   = 1'b0;
    data_wr_i = '0;
    @(negedge clk_i);
    @(negedge clk_i);
    rst_i     = 1'b0;
  endtask

  // Simple assertion
  int pass_count = 0;
  int fail_count = 0;

  task automatic check(input string label,
                       input logic got,
                       input logic exp);
    if (got !== exp) begin
      $display("FAIL  [%0t] %s: got %0b, expected %0b", $time, label, got, exp);
      fail_count++;
    end else begin
      $display("PASS  [%0t] %s", $time, label);
      pass_count++;
    end
  endtask

  task automatic check_val(input string label,
                           input int got,
                           input int exp);
    if (got !== exp) begin
      $display("FAIL  [%0t] %s: got %0d, expected %0d", $time, label, got, exp);
      fail_count++;
    end else begin
      $display("PASS  [%0t] %s = %0d", $time, label, got);
      pass_count++;
    end
  endtask

  // -------------------------------------------------------------------------
  // Main test sequence
  // -------------------------------------------------------------------------
  logic [DW-1:0] rdat;
  int i;

  initial begin
    $dumpfile("as_fifo_tb.vcd");
    $dumpvars(0, as_fifo_tb);

    $display("=== as_fifo Testbench START ===");

    // ---------------------------------------------------------
    // Test 1: Reset
    // ---------------------------------------------------------
    $display("-- Test 1: Reset --");
    do_reset();
    @(posedge clk_i); #1;
    check("empty after reset",    empty_o, 1'b1);
    check("full  after reset",    full_o,  1'b0);
    check_val("level after reset", int'(level_o), 0);

    // ---------------------------------------------------------
    // Test 2: Write DEPTH words → should become full
    // ---------------------------------------------------------
    $display("-- Test 2: Fill FIFO --");
    for (i = 0; i < DEPTH; i++) begin
      write_word(64'(i));
    end
    @(posedge clk_i); #1;
    check("full after DEPTH writes",  full_o,  1'b1);
    check("empty after DEPTH writes", empty_o, 1'b0);
    check_val("level = DEPTH", int'(level_o), DEPTH);

    // ---------------------------------------------------------
    // Test 3: Write-when-full must be rejected (level unchanged)
    // ---------------------------------------------------------
    $display("-- Test 3: Write when full (should be ignored) --");
    write_word(64'hDEAD_BEEF_DEAD_BEEF);
    @(posedge clk_i); #1;
    check("still full after overwrite attempt", full_o, 1'b1);
    check_val("level unchanged at DEPTH", int'(level_o), DEPTH);

    // ---------------------------------------------------------
    // Test 4: Read all words back and verify data
    // ---------------------------------------------------------
    $display("-- Test 4: Drain FIFO and check data integrity --");
    for (i = 0; i < DEPTH; i++) begin
      read_word(rdat);
      check_val($sformatf("data[%0d]", i), int'(rdat), i);
    end
    @(posedge clk_i); #1;
    check("empty after drain", empty_o, 1'b1);
    check_val("level = 0 after drain", int'(level_o), 0);

    // ---------------------------------------------------------
    // Test 5: Read-when-empty must be rejected
    // ---------------------------------------------------------
    $display("-- Test 5: Read when empty (should be ignored) --");
    read_word(rdat);
    @(posedge clk_i); #1;
    check("still empty after underread", empty_o, 1'b1);
    check_val("level unchanged at 0", int'(level_o), 0);

    // ---------------------------------------------------------
    // Test 6: half_full / half_empty threshold
    // ---------------------------------------------------------
    $display("-- Test 6: half_full / half_empty --");
    do_reset();
    // Write HALF-1 words: should be half-empty
    for (i = 0; i < HALF-1; i++) write_word(64'(i));
    @(posedge clk_i); #1;
    check("half_empty before HALF", half_empty_o, 1'b1);
    check("NOT half_full before HALF", half_full_o,  1'b0);
    // Write one more: level == HALF → half_full
    write_word(64'hAA);
    @(posedge clk_i); #1;
    check("half_full  at HALF", half_full_o,  1'b1);
    check("NOT half_empty at HALF", half_empty_o, 1'b0);

    // ---------------------------------------------------------
    // Test 7: Simultaneous read + write (level stays constant)
    // ---------------------------------------------------------
    $display("-- Test 7: Simultaneous read+write --");
    // FIFO currently has HALF entries
    @(negedge clk_i);
    wr_en_i   = 1'b1;
    rd_en_i   = 1'b1;
    data_wr_i = 64'hCAFE_F00D_CAFE_F00D;
    flush_i   = 1'b0;
    @(negedge clk_i);
    wr_en_i   = 1'b0;
    rd_en_i   = 1'b0;
    @(posedge clk_i); #1;
    check_val("level unchanged after sim. rw", int'(level_o), HALF);

    // ---------------------------------------------------------
    // Test 8: Flush
    // ---------------------------------------------------------
    $display("-- Test 8: Flush --");
    // FIFO has HALF entries; flush should empty in one cycle
    @(negedge clk_i);
    flush_i = 1'b1;
    @(negedge clk_i);
    flush_i = 1'b0;
    @(posedge clk_i); #1;
    check("empty after flush", empty_o, 1'b1);
    check_val("level = 0 after flush", int'(level_o), 0);

    // ---------------------------------------------------------
    // Test 9: almost_full / almost_empty (AF_LEVEL = 12, AE_LEVEL = 4)
    // ---------------------------------------------------------
    $display("-- Test 9: almost_full / almost_empty --");
    do_reset();
    for (i = 0; i < 3; i++) write_word(64'(i));
    @(posedge clk_i); #1;
    check("almost_empty at level 3", almost_empty_o, 1'b1);
    write_word(64'd3);
    @(posedge clk_i); #1;
    check("NOT almost_empty at level 4", almost_empty_o, 1'b0);
    for (i = 4; i < 12; i++) write_word(64'(i));
    @(posedge clk_i); #1;
    check("NOT almost_full at level 12", almost_full_o, 1'b0);
    write_word(64'd12);
    @(posedge clk_i); #1;
    check("almost_full at level 13", almost_full_o, 1'b1);

    // ---------------------------------------------------------
    // Test 10: read and write in the same cycle while full: the head is
    // read, the new word takes the freed place, order is kept
    // ---------------------------------------------------------
    $display("-- Test 10: read + write while full --");
    for (i = 13; i < DEPTH; i++) write_word(64'(i));
    @(negedge clk_i);
    wr_en_i = 1'b1; rd_en_i = 1'b1; data_wr_i = 64'h77;
    #1;
    check_val("head while full", int'(data_rd_o), 0);
    @(negedge clk_i);
    wr_en_i = 1'b0; rd_en_i = 1'b0;
    #1;
    check_val("level stays DEPTH", int'(level_o), DEPTH);
    for (i = 1; i < DEPTH; i++) begin
      read_word(rdat);
      check_val($sformatf("data[%0d] after rw while full", i), int'(rdat), i);
    end
    read_word(rdat);
    check_val("new word last", int'(rdat), 'h77);

    // ---------------------------------------------------------
    // Test 11: read and write in the same cycle while empty: there is no
    // word to read, the read must be ignored and the written word kept
    // ---------------------------------------------------------
    $display("-- Test 11: read + write while empty --");
    do_reset();
    @(negedge clk_i);
    wr_en_i = 1'b1; rd_en_i = 1'b1; data_wr_i = 64'h55;
    @(negedge clk_i);
    wr_en_i = 1'b0; rd_en_i = 1'b0;
    #1;
    check_val("level 1: written word kept", int'(level_o), 1);
    check_val("head = written word", int'(data_rd_o), 'h55);

    // ---------------------------------------------------------
    // Summary
    // ---------------------------------------------------------
    $display("=== SUMMARY: %0d passed, %0d failed ===", pass_count, fail_count);
    $display("as_fifo_tb: %0d PASS, %0d FAIL", pass_count, fail_count);
    if (fail_count == 0)
      $display("RESULT: ALL TESTS PASSED");
    else
      $display("SOME TESTS FAILED -- review output above");

    $finish;
  end

  // Timeout watchdog
  initial begin
    #1000000;
    $display("FAIL: Simulation timeout");
    $finish;
  end

endmodule : as_fifo_tb
