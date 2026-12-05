`timescale 1ns/1ps

import as_pack::*;

module tb_rv64i ();
  parameter tclk_2_t = 20; // 10 ns; given by timescale
  parameter clk_2_t = 5;   // 5 ns; given by timescale
  parameter clk_80_t = 400;

  parameter sc01_length_in = 2;
  parameter sc01_length_out = 2;
  parameter im_length_in = im_scan_length;
  parameter im_length_out = im_scan_length;

  logic clk_s, clk_core_s;
  logic	rst_s;
  logic	tck_s, trst_s, tms_s, tdi_s, tdo_s;
  tri [nr_gpios-1:0]	      gpio_s; // gpio
  logic [nr_gpios-1:0] gpio_o_s, gpio_oe_s;
  //logic [gpio_addr_width-1:0] gpioAddr_s;
  logic			      cs_s;

  // initial load I-Mem
  logic [instr_width-1:0]     iram_s[imemdepth-1:0]; // I-Mem
  logic	[instr_width-1:0]     instr_s;               // one instruction

  logic	[imem_addr_width-1:0] imScanAddr_s;
  logic [instr_width-1:0]     imScanData_s;
  logic			      imScanWe_s;
  logic [im_scan_length-1:0]  imScanTdi_s;
  
  int fd;
  int nwords_s;                               // program length in words
  
  as_top_mem DUT (.clk_i(clk_s),
              .rst_i(rst_s),
              .tck_i(tck_s),
              .trst_i(trst_s),
              .tms_i(tms_s),
              .tdi_i(tdi_s),
              .tdo_o(tdo_s),
              .gpio_o(gpio_o_s), .gpio_oe_o(gpio_oe_s), .gpio_i(gpio_s),
              //.gpioAddr_o(gpioAddr_s),
              .cs_o(cs_s),
              .uart0_tx_o(),
              .uart0_rx_i(1'b1),
              .clk_core_o(),
              .rst_core_o()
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
  // read instructions
  // Zero-filled first: Verilator has no X, the program ends at the last
  // non-zero word.
  initial
  begin
    foreach (iram_s[i]) iram_s[i] = '0;
    $readmemh("riscvtest.mem",iram_s);
  end

  assign instr_s = iram_s[0];

  initial
  begin
    fd = $fopen("./error.txt", "a");
    // Power-up: TRST# active, the TAP starts in Test-Logic-Reset (spec,
    // JTAG in normal operation).
    trst_s <= 0;
    tdi_s  <= 0;
    tms_s  <= 1;
  end
  
  // clock
  always
  begin
    clk_s <= 1; #clk_2_t; clk_s <= 0; #clk_2_t; 
  end

  always
  begin
    clk_core_s <= 1; #clk_80_t; clk_core_s <= 0; #clk_80_t; 
  end
  
  // TCK
  always
  begin
    tck_s <= 0; #tclk_2_t; tck_s <= 1; #tclk_2_t; 
  end

  // Load I-Mem - im_scan_length
  // Built with IMEM_NO_PRELOAD: the I-Mem is undefined as on silicon, the
  // whole program comes through JTAG. Word 6 is patched (addi 0x1E -> 0x1D),
  // so GPIO = 29 proves that the CPU runs the JTAG-loaded code (words 0..3:
  // GPIO_DIR initialisation, words 4..5: GPIO base address).
  initial
  begin
    rst_s = 1;
    #(4*2*tclk_2_t);
    trst_s = 1;
    jtag_sw_rst(tclk_2_t);
    jtag_load_ir(tclk_2_t, 8'h80);   // I_MEM

    nwords_s = 0;
    for (int w = 0; w < imemdepth; w++)
      if (iram_s[w] !== '0 && !$isunknown(iram_s[w]))
        nwords_s = w + 1;
    if (iram_s[6] !== 32'h01E00513)
    begin
      $display("Unexpected program: word 6 = 0x%0h", iram_s[6]);
      $fdisplay(fd,"%s - Load I-Mem: Test fail (program)", get_time());
      $fclose(fd);
      $stop;
    end
    for (int w = 0; w < nwords_s; w++)
    begin
      imScanAddr_s = imem_addr_width'(w*4);
      imScanData_s = (w == 6) ? 32'h01D00513 : iram_s[w];
      jtag_shift_in_imdr_to_rti(tclk_2_t, {imScanAddr_s, imScanData_s, 1'b1});
    end
    // write bit 0 before the IR changes (spec, I-Mem load procedure)
    jtag_shift_in_imdr_to_rti(tclk_2_t, {im_scan_length{1'b0}});
    $display("Loaded %0d words through JTAG", nwords_s);

    // Leave I_MEM before the CPU runs: im_mode_o = 0 switches the I-Mem clock
    // back to clk_i (spec, I-Mem load procedure).
    jtag_load_ir(tclk_2_t, 8'hFF);
    // Normal operation: JTAG held in reset (TRST# = 0, TMS = 1).
    tms_s  = 1;
    trst_s = 0;
    #(2*tclk_2_t);
    rst_s = 0;
  end

  // check results
  always @(negedge clk_core_s)
  begin
    if(cs_s === 1)
    begin
      $display("CS detected");
      case(gpio_s)
          29      : begin $display("Instr 99 - lui - load I-Mem: 0x%0h", gpio_s);  
                          $display("Simulation Load I-Mem succeeded"); #100; #(1*2*clk_2_t); 
                          $fdisplay(fd,"%s - Load I-Mem: Test ok", get_time()); 
                          $fclose(fd); 
                          $stop; end
          default : begin $display("Unexpected GPIO: 0x%0h", gpio_s); 
                          $fdisplay(fd,"%s - Load I-Mem: Test fail", get_time()); 
                          $fclose(fd); 
                          $stop;  end
      endcase
    end // cs_s
  end // negedge

//------------------------------------------
// Functions
//------------------------------------------

  task jtag_sw_rst(int clk_2_t);
  begin
    tms_s = 1; #(5*2*clk_2_t);
  end
  endtask // jtag_sw_rst

  task jtag_load_ir(int clk_2_t, logic [7:0] ir);
  begin
    // from reset
    tms_s = 0; #(2*clk_2_t); // Run-Test-Idle
    tms_s = 1; #(2*clk_2_t); // Select-DR-Scan
    tms_s = 1; #(2*clk_2_t); // Select-IR-Scan
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Capture-IR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Shift-IR (dummy: parallel load absorbs this slot)
    tdi_s = ir[0]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 0
    tdi_s = ir[1]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 1
    tdi_s = ir[2]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 2
    tdi_s = ir[3]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 3
    tdi_s = ir[4]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 4
    tdi_s = ir[5]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 5
    tdi_s = ir[6]; tms_s = 0; #(2*clk_2_t); // Shift-IR bit 6
    tdi_s = ir[7]; tms_s = 1; #(2*clk_2_t); // Exit1-IR bit 7
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Update-IR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Run-Test-Idle
  end
  endtask // jtag_load_ir

  task jtag_shift_in_dr_to_pause(int clk_2_t, logic [sc01_length_in-1:0] dr);
  begin
    // from run-test-idle
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Select-DR-Scan
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Capture-DR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Shift-DR ??
    for (int i = 0; i < sc01_length_in-1; i++)
    begin
      tdi_s = dr[i]; tms_s = 0; #(2*clk_2_t); // Shift-DR
    end
    tdi_s = dr[sc01_length_in-1]; tms_s = 1; #(2*clk_2_t); // Exit1-DR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Pause-DR
  end
  endtask // jtag_shift_in_dr_to_pause

  task jtag_shift_out_dr(int clk_2_t);
  begin
    // from pause
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Exit2-DR;
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Shift-DR; // shift out ??
    for(int i=sc01_length_out-1;i>0;i--)
    begin
      tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Shift-DR; // shift out
    end
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Exit1-DR  // shift out
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Update-DR;
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Run-Test_idle
  end
  endtask // jtag_shift_in_dr_to_pause

  task jtag_shift_in_imdr_to_rti(int clk_2_t, logic [im_length_in-1:0] dr);
  begin
    // from run-test-idle
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Select-DR-Scan
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Capture-DR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Shift-DR ??
    for (int i = 0; i < im_length_in-1; i++)
    begin
      tdi_s = dr[i]; tms_s = 0; #(2*clk_2_t); // Shift-DR
    end
    tdi_s = dr[im_length_in-1]; tms_s = 1; #(2*clk_2_t); // Exit1-DR
    tdi_s = 0; tms_s = 1; #(2*clk_2_t); // Update-DR
    tdi_s = 0; tms_s = 0; #(2*clk_2_t); // Run-Test_idle
  end
  endtask // jtag_shift_in_imdr_to_pause

  function string get_time();
    int    file_pointer;
    
    //Stores time and date to file sys_time
    //void'($system("date +%X--%x > sys_time"));
    void'($system("date +%x > sys_time"));
    //Open the file sys_time with read access
    file_pointer = $fopen("sys_time","r");
    //assin the value from file to variable
    void'($fscanf(file_pointer,"%s",get_time));
    //close the file
    $fclose(file_pointer);
    void'($system("rm sys_time"));
  endfunction

endmodule : tb_rv64i
