#===============================================================================
# as_top_mem_scan_capture.sdc -- constraint mode "scan_capture", RV_NoPipeline
#
# Read after as_top_mem.sdc and as_top_mem_scan.sdc, only by the sign-off STA
# (xh018_mmmc_sta.tcl). Capture in SCANTEST: scan enable 0, the functional
# logic between the scan flip-flops is captured once.
#
# scan_ckgate passes TCK only in Capture-DR and Shift-DR. From the last shift
# edge (Shift-DR -> Exit1-DR) to the capture edge (Capture-DR -> Shift-DR)
# the TAP passes at least Exit1-DR, Update-DR, Select-DR-Scan and Capture-DR
# with the scan clock gated off: launch and capture are >= 4 TCK periods
# apart. The single-cycle CPU (instruction register -> ALU -> register file
# or D-Mem) needs about 109 ns in the slow corner, more than one 100 ns TCK
# period but far less than four.
#
# Hold stays at the launch edge (setup 4, hold 3). The capture edge itself
# launches nothing that is captured through D: the next edge is a shift.
#===============================================================================
set_case_analysis 0 [get_pins core/as_jtag/sc01_shift_o]

set_multicycle_path -setup 4 -from [get_clocks tck_scan] -to [get_clocks tck_scan]
set_multicycle_path -hold  3 -from [get_clocks tck_scan] -to [get_clocks tck_scan]
