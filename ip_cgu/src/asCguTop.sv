
// asCguTop.sv
`timescale 1ns/1ps

import as_pack::*;

module as_cgu_top #(parameter cguaddr_width = 64,
  // "WB": Wishbone slave BPI (Variant A), "AXIL": AXI4-Lite slave BPI (Variant B)
  parameter string BPI_TYPE = "WB"
)
              (input  logic clk_i,    // external clock (Zybo: 125 MHz), drives the dividers only
               // Clock of the Wishbone master (the CPU, clk_div_s). The bus side
               // runs on it so that a CPU write does not cross into clk_i.
               input  logic clk_wb_i,
               input  logic rst_i,      // dividers, released synchronously to clk_i
               // Bus side (BPI, id_reg_r): released synchronously to clk_wb_i.
               // One reset for both would either hold the dividers until
               // clk_wb_i (= the divided clock) runs, or release the bus side
               // with only one clk_i period of recovery budget.
               input  logic rst_wb_i,
               // wishbone side
               input  logic [cguaddr_width-1:0] wbdAddr_i, // 4 Bit (=> 16 register)
               input  logic [reg_width-1:0]   wbdDat_i,  // 64 Bit
               output logic [reg_width-1:0]   wbdDat_o,  // internal register
               input  logic                   wbdWe_i,   // write enable
               input  logic [wbdSel-1:0]      wbdSel_i,  // which byte is valid
               input  logic                   wbdStb_i,  // valid cycle
               output logic                   wbdAck_o,  // normal transaction
               input  logic                   wbdCyc_i,  // high for complete bus cycle
               // AXI4-Lite slave side (BPI_TYPE = "AXIL"); unused with "WB"
               input  logic [cguaddr_width-1:0] s_awaddr_i,
               input  logic                 s_awvalid_i,
               output logic                 s_awready_o,
               input  logic [reg_width-1:0] s_wdata_i,
               input  logic [wbdSel-1:0]    s_wstrb_i,
               input  logic                 s_wvalid_i,
               output logic                 s_wready_o,
               output logic [1:0]           s_bresp_o,
               output logic                 s_bvalid_o,
               input  logic                 s_bready_i,
               input  logic [cguaddr_width-1:0] s_araddr_i,
               input  logic                 s_arvalid_i,
               output logic                 s_arready_o,
               output logic [reg_width-1:0] s_rdata_o,
               output logic [1:0]           s_rresp_o,
               output logic                 s_rvalid_o,
               input  logic                 s_rready_i,
	       // I/O
	       output logic clk_bus1_o,
               output logic clk_bus2_o,
               output logic clk_qspi_o,
               output logic clk_core_o);

  // registers
  logic [reg_width-1:0]      id_reg_r;      // CGU peripheral ID-register;                    address=00

  logic                      en_s;
  logic [cguaddr_width-1:0]  addr_s;
  logic [reg_width-1:0]      data_s;    // data from bus/BPI to kernel
  logic [reg_width-1:0]      dataob_s;  // data from BPI to bus
  
  //--------------------------------------------
  // Slave BPI for the CGU
  //--------------------------------------------
  // Bus change only in the BPI: both BPIs drive the same kernel-side signals.
  generate
    if (BPI_TYPE == "AXIL") begin : g_axil_bpi
      cc_axil_slave_bpi #(.AW(cguaddr_width)) sGpioBpi (
        .rst_i          (rst_wb_i),
        .clk_i          (clk_wb_i),
        .addr_o         (addr_s),
        .dat_from_core_i(dataob_s),
        .dat_to_core_o  (data_s),
        .wr_o           (en_s),
        .rd_o           (),
        .s_awaddr_i     (s_awaddr_i),
        .s_awvalid_i    (s_awvalid_i),
        .s_awready_o    (s_awready_o),
        .s_wdata_i      (s_wdata_i),
        .s_wstrb_i      (s_wstrb_i),
        .s_wvalid_i     (s_wvalid_i),
        .s_wready_o     (s_wready_o),
        .s_bresp_o      (s_bresp_o),
        .s_bvalid_o     (s_bvalid_o),
        .s_bready_i     (s_bready_i),
        .s_araddr_i     (s_araddr_i),
        .s_arvalid_i    (s_arvalid_i),
        .s_arready_o    (s_arready_o),
        .s_rdata_o      (s_rdata_o),
        .s_rresp_o      (s_rresp_o),
        .s_rvalid_o     (s_rvalid_o),
        .s_rready_i     (s_rready_i)
      );
      assign wbdDat_o = '0;
      assign wbdAck_o = 1'b0;
    end else begin : g_wb_bpi
    as_slave_bpi #(cguaddr_width, reg_width) 
                              sGpioBpi(.rst_i(rst_wb_i),            // bus-side reset
                                       .clk_i(clk_wb_i),            // bus clock
                                       .addr_o(addr_s),             // address to CGU kernel
                                       .dat_from_core_i(dataob_s),  // data from CGU kernel
                                       .dat_to_core_o(data_s),      // data to CGU kernel
                                       .wr_o(en_s),                 // we to CGU kernel
                                       .rd_o(),                     // read enable not used in this context
                                       .wb_s_addr_i(wbdAddr_i),     // WB
                                       .wb_s_dat_i(wbdDat_i),       // WB
                                       .wb_s_dat_o(wbdDat_o),       // WB
                                       .wb_s_we_i(wbdWe_i),         // WB
                                       .wb_s_sel_i(wbdSel_i),       // WB
                                       .wb_s_stb_i(wbdStb_i),       // WB
                                       .wb_s_ack_o(wbdAck_o),       // WB
                                       .wb_s_cyc_i(wbdCyc_i)        // WB
                                      );
      assign s_awready_o = 1'b0;
      assign s_wready_o  = 1'b0;
      assign s_bresp_o   = 2'b00;
      assign s_bvalid_o  = 1'b0;
      assign s_arready_o = 1'b0;
      assign s_rdata_o   = '0;
      assign s_rresp_o   = 2'b00;
      assign s_rvalid_o  = 1'b0;
    end
  endgenerate

  
  //--------------------------------------------
  // CGU
  //--------------------------------------------
  as_cgucore CGUCore (.clk_i(clk_i),
                      .rst_i(rst_i),
                      .clk_bus1_o(clk_bus1_o),
                      .clk_bus2_o(clk_bus2_o),
                      .clk_qspi_o(clk_qspi_o),
                      .clk_core_o(clk_core_o)
                     );

  //--------------------------------------------
  // SFR: all other registers
  //--------------------------------------------
  // Peripheral ID: 64 bit, rw
  always_ff @(posedge clk_wb_i, posedge rst_wb_i)
  begin
    if(rst_wb_i == 1)
      id_reg_r        <= cgu_id_reg_addr_rst_c;
    else
      if ( (en_s == 1) & (addr_s == cgu_id_reg_addr_offs_c[cguaddr_width-1:0]) )
        id_reg_r      <= data_s;
  end

  // read internal (BPI) register or data from core
  always_comb
  begin
    case(addr_s)
      cgu_id_reg_addr_offs_c[cguaddr_width-1:0]         : dataob_s = id_reg_r;
      default                                           : dataob_s = 0; // should not happen
    endcase
  end
  
endmodule : as_cgu_top


