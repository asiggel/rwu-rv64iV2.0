#===============================================================================
# as_top_mem_scan_shift.sdc -- constraint mode "scan_shift", RV_NoPipeline
#
# Read after as_top_mem.sdc and as_top_mem_scan.sdc, only by the sign-off STA
# (xh018_mmmc_sta.tcl). Shift-DR in SCANTEST: scan enable 1, every scan
# flip-flop takes the Q of its neighbour on each TCK edge -- single cycle.
# Hold is the critical check (no logic between the flip-flops).
#===============================================================================
set_case_analysis 1 [get_pins core/as_jtag/sc01_shift_o]

# The SRAM macros are not in the scan chain, but get the scan clock on every
# shift edge while the CPU flip-flops around them shift random patterns: the
# D-Mem then writes random data (setup violated on data/write enable, about
# 112 ns of CPU logic in 100 ns). Their content is don't-care in SCANTEST,
# the next program load overwrites the I-Mem and the software initialises the
# D-Mem. Instance names only: the macro pin names are X-FAB names.
set_false_path -to [get_cells {core/imem/spram core/DMem_dmem_asDMem/spram}]
