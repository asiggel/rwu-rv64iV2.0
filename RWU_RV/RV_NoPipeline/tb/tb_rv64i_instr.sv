`timescale 1ns/1ps

import as_pack::*;

// Unified instruction testbench.
// Configured at runtime via plusargs:
//   +TEST_NAME=<name>     log label written to error.txt
//   +EXPECTED=<int>       GPIO value that signals test success
module tb_rv64i ();
  parameter tclk_2_t = 20;
  parameter clk_2_t  = 5;
  parameter clk_80_t = 400;

  logic clk_s, clk_core_s;
  logic rst_s;
  logic tck_s, trst_s, tms_s, tdi_s, tdo_s;
  tri [nr_gpios-1:0] gpio_s;
  logic [nr_gpios-1:0] gpio_o_s, gpio_oe_s;
  logic cs_s;

  logic [instr_width-1:0] iram_s[imemdepth-1:0];

  int    fd;
  string test_name;
  int    expected;
  int    cs_count;
  logic    clk_core_o_s, rst_core_o_s;
  realtime t_clk_core_rise;

  as_top_mem DUT (
    .clk_i(clk_s),
    .rst_i(rst_s),
    .tck_i(tck_s),
    .trst_i(trst_s),
    .tms_i(tms_s),
    .tdi_i(tdi_s),
    .tdo_o(tdo_s),
    .gpio_o(gpio_o_s), .gpio_oe_o(gpio_oe_s), .gpio_i(gpio_s),
    .cs_o(cs_s),
    .uart0_tx_o(),
    .uart0_rx_i(1'b1),
    .clk_core_o(clk_core_o_s),
    .rst_core_o(rst_core_o_s)
  );

  // GPIO pins: the tri-state driver is in the pad ring (cc_chip_top)
  genvar gp;
  generate
    for (gp = 0; gp < nr_gpios; gp++)
    begin : g_gpio_pin
      assign gpio_s[gp] = gpio_oe_s[gp] ? gpio_o_s[gp] : 1'bz;
      pulldown pd (gpio_s[gp]); // board pull-down (spec: Electrical Characteristics)
    end
  endgenerate

  initial $readmemh("riscvtest.mem", iram_s);

  initial begin
    rst_s <= 1; #(10*2*clk_2_t); rst_s <= 0;
  end

  initial begin
    fd = $fopen("./error.txt", "a");
    if (!$value$plusargs("TEST_NAME=%s", test_name)) test_name = "unknown";
    if (!$value$plusargs("EXPECTED=%0d", expected))  expected  = -1;
    cs_count = 0;
  end

  always begin clk_s     <= 1; #clk_2_t;  clk_s     <= 0; #clk_2_t;  end
  always begin clk_core_s <= 1; #clk_80_t; clk_core_s <= 0; #clk_80_t; end

  initial begin
    tck_s  <= 0;
    tms_s  <= 0;
    tdi_s  <= 0;
    trst_s <= 0; // TRST# active-low: assert reset to keep TAP FSM in reset_st
  end

  // Test outputs: rst_core_o stays high until the second rising clk_core_o
  // edge after rst_i is released, and falls only right after such an edge.
  always @(posedge clk_core_o_s) t_clk_core_rise = $realtime;

  initial begin
    @(negedge rst_s); #1;
    if (rst_core_o_s !== 1'b1) rst_out_fail("rst_core_o not high at rst_i release");
    @(posedge clk_core_o_s); #1;
    if (rst_core_o_s !== 1'b1) rst_out_fail("rst_core_o released after one clk_core_o edge");
    @(posedge clk_core_o_s); #1;
    if (rst_core_o_s !== 1'b0) rst_out_fail("rst_core_o not released after two clk_core_o edges");
    else $display("Test outputs: rst_core_o released at %0t, 2nd clk_core_o edge", t_clk_core_rise);
  end

  always @(negedge rst_core_o_s)
    if (rst_s === 1'b0 && $realtime - t_clk_core_rise > 5.0)
      rst_out_fail("rst_core_o fell without a clk_core_o edge");

  always @(negedge clk_core_s)
  begin
    if (cs_s === 1) begin
      cs_count++;
      $display("CS #%0d: gpio=0x%0h  expected=0x%0h", cs_count, gpio_s, expected);
      if (gpio_s == expected) begin
        $display("Simulation %s succeeded", test_name);
        #100; #(1*2*clk_2_t);
        $fdisplay(fd, "%s - %s: Test ok", get_time(), test_name);
        $fclose(fd);
        $stop;
      end else if (cs_count >= 20) begin
        $fdisplay(fd, "%s - %s: Test fail", get_time(), test_name);
        $fclose(fd);
        $stop;
      end
    end
  end

  // A program that prints a wrong value once and then loops would keep
  // the simulation running forever; the longest test needs about 13 ms.
  initial
  begin
    #50ms;
    $display("Simulation %s: timeout after 50 ms, %0d GPIO outputs", test_name, cs_count);
    $fdisplay(fd, "%s - %s: Test fail (timeout)", get_time(), test_name);
    $fclose(fd);
    $stop;
  end

  task automatic rst_out_fail(string msg);
    $display("Simulation %s: %s", test_name, msg);
    $fdisplay(fd, "%s - %s: Test fail (%s)", get_time(), test_name, msg);
    $fclose(fd);
    $stop;
  endtask

  function string get_time();
    int file_pointer;
    void'($system("date +%x > sys_time"));
    file_pointer = $fopen("sys_time", "r");
    void'($fscanf(file_pointer, "%s", get_time));
    $fclose(file_pointer);
    void'($system("rm sys_time"));
  endfunction

endmodule : tb_rv64i
