`timescale 1ns/1ps

import as_pack::*;

// riscv-arch-test / own Sail tests testbench (sailtest/run_sailtest.py).
// Build with the simulation define ARCHTEST_MEM (as_pack.sv): I-Mem 2 MiB,
// D-Mem window 4 MiB. The I-Mem loads riscvtest.mem (code from 0x0), this
// testbench loads the D-Mem image (data from 0x200000). The test halts with a
// store to tohost; then the signature [begin_signature, end_signature) is
// written as 32-bit words, one per line, as riscof/Sail write it.
//   +DMEM_FILE=<file>   D-Mem image, 64-bit words, @-addresses in words
//   +TOHOST=<hex>       address of tohost
//   +SIG_BEGIN=<hex>    begin_signature
//   +SIG_END=<hex>      end_signature
//   +SIG_FILE=<file>    signature output
//   +MAX_CYCLES=<n>     core clock cycles until timeout (default 2000000)
//   +TRACE              print address and instruction of every executed
//                       instruction (PC_instr_r, IR) and every register
//                       write (TRACEW, riscvdv/run_riscvdv.py)
module tb_rv64i ();
  localparam int clk_2_t = 5;

  logic              clk_s;
  logic              rst_s;
  logic              tdo_s;
  tri   [nr_gpios-1:0] gpio_s;
  logic [nr_gpios-1:0] gpio_o_s, gpio_oe_s;
  logic              cs_s;

  string             dmem_file;
  string             sig_file;
  logic [63:0]       tohost;
  logic [63:0]       sig_begin;
  logic [63:0]       sig_end;
  longint            max_cycles;
  longint            cycles;
  logic [63:0]       word;
  int                fd;
  bit                halted;
  bit                trace;
  bit                fetched;

  as_top_mem DUT (
    .clk_i(clk_s),
    .rst_i(rst_s),
    .tck_i(1'b0),
    .trst_i(1'b0),            // JTAG held in reset in normal operation
    .tms_i(1'b1),
    .tdi_i(1'b0),
    .tdo_o(tdo_s),
    .tdo_oe_o(),
    .gpio_o(gpio_o_s), .gpio_oe_o(gpio_oe_s), .gpio_i(gpio_s),
    .cs_o(cs_s),
    .uart0_tx_o(),
    .uart0_rx_i(1'b1),
    .clk_core_o(),
    .rst_core_o()
  );

  genvar gp;
  generate
    for (gp = 0; gp < nr_gpios; gp++)
    begin : g_gpio_pin
      assign gpio_s[gp] = gpio_oe_s[gp] ? gpio_o_s[gp] : 1'bz;
      pulldown pd (gpio_s[gp]); // board pull-down (spec: Electrical Characteristics)
    end
  endgenerate

  always begin clk_s <= 1; #clk_2_t; clk_s <= 0; #clk_2_t; end

  initial
  begin
    if (!$value$plusargs("DMEM_FILE=%s", dmem_file)) dmem_file = "dmem.mem";
    if (!$value$plusargs("SIG_FILE=%s", sig_file))   sig_file  = "DUT.signature";
    if (!$value$plusargs("TOHOST=%h", tohost))       $fatal(1, "+TOHOST missing");
    if (!$value$plusargs("SIG_BEGIN=%h", sig_begin)) $fatal(1, "+SIG_BEGIN missing");
    if (!$value$plusargs("SIG_END=%h", sig_end))     $fatal(1, "+SIG_END missing");
    if (!$value$plusargs("MAX_CYCLES=%d", max_cycles)) max_cycles = 2000000;
    trace   = $test$plusargs("TRACE");
    fetched = 0;
    halted  = 0;
    cycles = 0;
    $readmemh(dmem_file, DUT.DMem.dmem.asDMem.ram_s);
    rst_s = 1;
    #(10*2*clk_2_t);
    rst_s = 0;
  end

  always @(posedge DUT.clk_div_s)
  begin
    cycles++;
    if (trace && fetched)
      $display("TRACE %0d: %08h  %08h", cycles, DUT.cpu.PC_instr_r, DUT.cpu.ir_s);
    // register write of this edge (for the riscv-dv trace compare)
    if (trace && DUT.cpu.regWr_final_s && DUT.cpu.ir_s[11:7] != 5'd0)
      $display("TRACEW x%0d %016h", DUT.cpu.ir_s[11:7], DUT.cpu.regfile_data_w_s);
    fetched = DUT.cpu.fetch1_phase_s;
    if (!halted && DUT.dMemWr3_s && DUT.dBusAddr3_s == tohost)
    begin
      halted = 1;
      // let the signature stores of the last instructions settle
      repeat (4) @(posedge DUT.clk_div_s);
      fd = $fopen(sig_file, "w");
      for (logic [63:0] a = sig_begin; a < sig_end; a += 4)
      begin
        word = DUT.DMem.dmem.asDMem.ram_s[a[dmem_addr_width-1:3]];
        $fdisplay(fd, "%08h", a[2] ? word[63:32] : word[31:0]);
      end
      $fclose(fd);
      $display("ARCHTEST: halted after %0d cycles, signature %s", cycles, sig_file);
      $finish;
    end
    if (cycles > max_cycles && !halted)
    begin
      $display("ARCHTEST: TIMEOUT after %0d cycles, PC = 0x%0h", cycles, DUT.iBusAddr3_s);
      $finish;
    end
  end

endmodule : tb_rv64i
