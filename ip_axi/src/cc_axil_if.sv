// cc_axil_if.sv - AMBA AXI4-Lite interface (Variant B peripheral bus)
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
//       (AXI4-to-AXI4-Lite Bridge, AXI4-Lite Slave BPI)
`timescale 1ns/1ps

interface cc_axil_if #(
  parameter int ADDR_W = 33,
  parameter int DATA_W = 64
) ();
  // AW channel
  logic [ADDR_W-1:0]   awaddr;
  logic                awvalid;
  logic                awready;
  // W channel
  logic [DATA_W-1:0]   wdata;
  logic [DATA_W/8-1:0] wstrb;
  logic                wvalid;
  logic                wready;
  // B channel
  logic [1:0]          bresp;
  logic                bvalid;
  logic                bready;
  // AR channel
  logic [ADDR_W-1:0]   araddr;
  logic                arvalid;
  logic                arready;
  // R channel
  logic [DATA_W-1:0]   rdata;
  logic [1:0]          rresp;
  logic                rvalid;
  logic                rready;

  modport master (
    output awaddr, awvalid, wdata, wstrb, wvalid, bready,
           araddr, arvalid, rready,
    input  awready, wready, bresp, bvalid,
           arready, rdata, rresp, rvalid
  );
  modport slave (
    input  awaddr, awvalid, wdata, wstrb, wvalid, bready,
           araddr, arvalid, rready,
    output awready, wready, bresp, bvalid,
           arready, rdata, rresp, rvalid
  );
endinterface : cc_axil_if
