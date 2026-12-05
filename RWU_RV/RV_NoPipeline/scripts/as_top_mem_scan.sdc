#===============================================================================
# as_top_mem_scan.sdc -- common part of the constraint modes "scan_shift"
#                        and "scan_capture", RV_NoPipeline
#
# Read after as_top_mem.sdc and before as_top_mem_scan_shift.sdc /
# as_top_mem_scan_capture.sdc, only by the sign-off STA (xh018_mmmc_sta.tcl).
# Genus and Innovus do not optimize for it: in SCANTEST the core runs on
# tck_i, and a 100 ns capture budget for the functional logic would make
# Genus upsize paths that only need 800 ns in operation.
#
# JTAG SCANTEST (IR = 129): core_ckmux selects tck_i, gated by scan_ckgate in
# Capture-DR and Shift-DR. All scan flip-flops are clocked by tck_i (posedge),
# the TAP by its negedge. The analysis covers
#   shift    scan flip-flop -> scan flip-flop, TAP sc01_tdi_o -> first FF,
#            last FF -> sc01_tdo_i -> TDO register (negedge)
#   capture  functional logic between the scan flip-flops at TCK speed
# Hold in shift is the critical check: the scan chain has no logic between
# the flip-flops, and the clock tree skew alone can break it.
#
# Shift and capture are separate modes: the scan enable (sc01_shift_o) is
# held at 1 or 0, so each mode only sees its own paths through the scan
# multiplexers. Capture gets a multicycle of 4 (see _scan_capture.sdc).
# GPIO/UART pins: no tester timing yet (ATPG not set up), so the pin paths
# keep their clk_core budgets from as_top_mem.sdc and are asynchronous to
# tck_i here.
#===============================================================================

set_case_analysis 1 [get_pins core/as_jtag/sc01_mode_o]
set_case_analysis 0 [get_pins core/as_jtag/im_mode_o]

# The scan flip-flops run on the gated TCK (scan_ckgate), the TAP on tck_i
# itself. Own clock name, so the capture multicycle below hits only the
# scan flip-flops and not the TAP or the last-FF -> TDO register path.
create_generated_clock -name tck_scan -source [get_ports tck_i] -divide_by 1 \
  [get_pins core/scan_ckgate/gclk_o]
# Like tck_i in as_top_mem.sdc: asynchronous to clk_i/clk_core (the pin
# budgets of GPIO/UART stay on clk_core, see above).
set_clock_groups -asynchronous -group {clk_i clk_core clk_core_out} -group {tck_i tck_scan}
