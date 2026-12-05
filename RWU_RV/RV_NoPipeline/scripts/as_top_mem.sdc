#===============================================================================
# as_top_mem.sdc -- timing constraints common to all modes, RV_NoPipeline
#
# Constraint modes (xh018_mmmc.tcl) = this file + one mode file:
#   func      as_top_mem_func.sdc   CPU runs, I-Mem clocked by clk_div_s
#   jtag_load as_top_mem_jtag.sdc   JTAG loads the I-Mem, macro clocked by tck_i
#   scan      as_top_mem_scan.sdc   SCANTEST, core clocked by tck_i (STA only,
#                                   xh018_mmmc_sta.tcl)
#
# Operating point (spec, Section "Clock Concept", tab:asNoPipelineClk):
#   clk_i       100 MHz external
#   clk_core    clk_i / 80 = 1.25 MHz, CGU counter divider (clk_core_div = 80)
#   tck_i       10 MHz JTAG (100 ns), asynchronous to clk_i
#
# Design top: cc_chip_top (pad ring); the ports are the bond pads and carry
# the as_top_mem port names. Hierarchical pin names follow src/cc_chip_top.sv,
# src/asTopMem.sv and ip_cgu/src/asCguTop.sv (instances core, core/cgu/CGUCore,
# core/as_jtag). Keep those hierarchies ungrouped until after synthesis, or
# update the names here.
#===============================================================================

# ---- Clocks ------------------------------------------------------------------
create_clock -name clk_i -period 10.000 [get_ports clk_i]
# TCK 10 MHz instead of 25 MHz: TDO changes on the falling TCK edge, so pad
# path plus board budget must fit into half a period. At 25 MHz the routed
# design missed that by 89 ps (slow corner: TAP flip-flop 1.9 ns, output pad
# with 10 pF 4.9 ns); 10 MHz is a common JTAG adapter speed.
set _tck_period 100.000
create_clock -name tck_i -period $_tck_period [get_ports tck_i]

# The CGU divides clk_i by a counter; clk_core_o comes from a flip-flop.
create_generated_clock -name clk_core -source [get_ports clk_i] -divide_by 80 \
  [get_pins core/cgu/CGUCore/clk_core_o]

# Test output clk_core_o (pad pad_clk_core) carries clk_div_s off chip: a
# clock at the port, not a data path, so it gets no output delay. The
# generated clock lets the tester relate rst_core_o to it (STA report).
create_generated_clock -name clk_core_out -source [get_pins core/cgu/CGUCore/clk_core_o] \
  -divide_by 1 [get_ports clk_core_o]

# The scan clock mux core_ckmux (cc_clk_mux2) selects clk_core, with JTAG
# SCANTEST (sc01_mode_o = 1) tck_i gated by scan_ckgate. sc01_mode_o and the
# I-Mem clock mux (core/as_jtag/im_mode_o) are fixed per mode in the mode file.

# Boundary scan (core/bscan, cc_bscan): transparent in both modes. EXTEST and
# INTEST switch the pin and core-input muxes to the TCK-clocked update
# flip-flops; that path is only used in board/boundary-scan test.
set_case_analysis 0 [get_pins core/as_jtag/bs_mode_o]
set_case_analysis 0 [get_pins core/as_jtag/bs_intest_o]

# JTAG writes the I-Mem with tck_i, the core reads it with clk_core; the
# software only runs after loading (rst_i = 1 while loading), so there is no
# functional crossing in either mode.
set_clock_groups -asynchronous -group {clk_i clk_core clk_core_out} -group {tck_i}

# The CGU bus side (BPI, constant ID) runs on clk_div_s like the other
# Wishbone slaves, so CPU accesses to the CGU stay inside clk_core.

set_clock_uncertainty -setup 0.300 [all_clocks]
set_clock_uncertainty -hold  0.100 [all_clocks]
set_clock_transition 0.200 [all_clocks]

# ---- Resets (asynchronous, active high) ----------------------------------
# rst_i only reaches the reset synchronizers (cc_rst_sync, one on clk_i for
# the CGU dividers, one on clk_div_s for the core) and the observe-only
# boundary-scan cell. The release from each synchronizer to its flip-flops
# is a normal timed path within one clock domain (recovery/removal).
set_false_path -from [get_ports {rst_i trst_i}]

# ---- I/O ---------------------------------------------------------------------
# GPIO and UART pins are asynchronous to the core (UART RX is oversampled,
# GPIO polled by software); budget 20 % of the core period for the pad path.
set _core_period 800.000
set _func_in  [remove_from_collection [all_inputs] [get_ports {clk_i rst_i tck_i trst_i tms_i tdi_i}]]
# rst_core_o (test output) comes from the core reset synchronizer, launched
# by clk_core like the other functional outputs.
set _func_out [remove_from_collection [all_outputs] [get_ports {tdo_o clk_core_o}]]
set_input_delay  -clock clk_core [expr {0.2 * $_core_period}] $_func_in
set_output_delay -clock clk_core [expr {0.2 * $_core_period}] $_func_out

# JTAG pins, relative to TCK (25 % of the TCK period).
set_input_delay  -clock tck_i [expr {0.25 * $_tck_period}] [get_ports {tms_i tdi_i}]
set_output_delay -clock tck_i [expr {0.25 * $_tck_period}] [get_ports tdo_o]

# ---- Environment: board at the bond pads ------------------------------------
# 10 pF board and probe load per output, 1 ns edges from the board drivers.
set_load 10.000 [all_outputs]
set_input_transition 1.000 [all_inputs]
