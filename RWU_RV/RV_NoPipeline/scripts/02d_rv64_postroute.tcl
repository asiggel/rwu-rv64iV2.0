#===============================================================================
# 02d_rv64_postroute.tcl
#
# Innovus, second step: post-route optimization and finishing of cc_chip_top
# (X-FAB XH018). Starts from cc_chip_top_routed.db (02_rv64_floorplan_pnr.tcl)
# and writes the final layout:
#
#   opt     timing with post-route extraction, setup/hold/DRV optimization
#   finish  core fillers, metal fill, final checkpoint, hand-off netlists
#           and DEF (02b_rv64_export.tcl)
#   gds     merged GDS with pad labels (02c_rv64_gds.tcl)
#
# Why a separate step: the optimization inserts and resizes cells, so it
# must come after routing but before the fillers and the metal fill, and
# the hand-off files must show the optimized layout.
#
# Hold views: Genus/Innovus have no scan mode (xh018_mmmc.tcl). Here the
# hold views of the sign-off STA for SCANTEST shift and capture are added
# (as_top_mem_scan*.sdc, as in xh018_mmmc_sta.tcl): hold in scan shift is
# the classic post-CTS problem and must be fixed in the layout. Setup in
# scan mode has more than 90 ns slack and stays out.
#
# Variables (set before sourcing, normally by scripts/innovus/innovus_post.sh):
#   STOP_AFTER       opt | finish | gds (default gds)
#   EXTRACT_EFFORT   medium (built-in extractor, default) | high | signoff
#                    (high/signoff run the Quantus engine, needs a licence)
#
# Outputs (run directory build_innovus/):
#   cc_chip_top_post_{setup,hold}_pre.rpt   worst paths before optimization
#   cc_chip_top_final_{timing,hold}.rpt     worst paths after optimization
#   cc_chip_top_postopt.db                  checkpoint after optimization
#   cc_chip_top_final.db                    final layout (fillers, fill)
#   cc_chip_top_density.rpt, _final_area.rpt, _connectivity.rpt, ...
#   cc_chip_top_routed.v/.def, _lvs.v, cc_chip_top.gds  (02b, 02c)
#
# Innovus 26.10 runs in its legacy UI, like 02_rv64_floorplan_pnr.tcl:
# timeDesign, optDesign, addFiller, addMetalFill, verifyMetalDensity. The
# Stylus names (time_design, opt_design, add_fillers, ...) do not exist
# there; the set_db attributes and the MMMC commands do.
#===============================================================================

set DESIGN_TOP cc_chip_top
set SCRIPT_DIR [file dirname [file normalize [info script]]]

if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
  error "XFAB_PATHS must point to the local X-FAB path file (see $SCRIPT_DIR/xh018_paths_template.tcl)"
}
source $::env(XFAB_PATHS)

if {![info exists STOP_AFTER]}     { set STOP_AFTER gds }
if {![info exists EXTRACT_EFFORT]} { set EXTRACT_EFFORT medium }
proc as_stop_here {stage} {
  global STOP_AFTER
  if {$STOP_AFTER eq $stage} {
    puts "AS-post: stopped after stage '$stage' (STOP_AFTER)."
    return 1
  }
  return 0
}

# ------------------------------------------------------------------------
# 1. Routed design from 02_rv64_floorplan_pnr.tcl
# ------------------------------------------------------------------------
read_db ${DESIGN_TOP}_routed.db

# As in 02_rv64_floorplan_pnr.tcl: 8 threads per license, PNR_CPUS lowers it
set PNR_CPUS 8
if {[info exists ::env(PNR_CPUS)]} { set PNR_CPUS $::env(PNR_CPUS) }
setMultiCpuUsage -localCpu $PNR_CPUS

# ------------------------------------------------------------------------
# 2. Views: add the scan hold views
# ------------------------------------------------------------------------
create_constraint_mode -name scan_shift \
  -sdc_files [list $SCRIPT_DIR/as_top_mem.sdc $SCRIPT_DIR/as_top_mem_scan.sdc \
                   $SCRIPT_DIR/as_top_mem_scan_shift.sdc]
create_constraint_mode -name scan_capture \
  -sdc_files [list $SCRIPT_DIR/as_top_mem.sdc $SCRIPT_DIR/as_top_mem_scan.sdc \
                   $SCRIPT_DIR/as_top_mem_scan_capture.sdc]
create_analysis_view -name av_shift_fast -constraint_mode scan_shift   -delay_corner dc_fast
create_analysis_view -name av_capt_fast  -constraint_mode scan_capture -delay_corner dc_fast
set_analysis_view -setup {av_slow av_typ av_jtag_slow} \
                  -hold  {av_fast av_jtag_fast av_shift_fast av_capt_fast}

# ------------------------------------------------------------------------
# 3. Analysis settings: as in the sign-off STA (03b_rv64_sta.tcl)
# ------------------------------------------------------------------------
set_db extract_rc_engine       post_route
set_db extract_rc_effort_level $EXTRACT_EFFORT
set_db extract_rc_coupled      true
set_db timing_analysis_type    ocv
set_db timing_analysis_cppr    both
set_db delaycal_enable_si      true

# ------------------------------------------------------------------------
# 4. Timing before the optimization (reference)
# ------------------------------------------------------------------------
timeDesign -postRoute        -outDir timing_pre -prefix pre
timeDesign -postRoute -hold  -outDir timing_pre -prefix pre_hold
report_timing -late  -max_paths 20 > ${DESIGN_TOP}_post_setup_pre.rpt
report_timing -early -max_paths 20 > ${DESIGN_TOP}_post_hold_pre.rpt

# ------------------------------------------------------------------------
# 5. Post-route optimization: setup, hold, DRV (max transition /
#    capacitance / fanout). Hold fixing inserts delay cells or buffers in
#    the data paths; the router makes the ECO routes itself.
# ------------------------------------------------------------------------
# Hold target 0.1 ns instead of 0: the built-in extraction here and the
# Quantus/Tempus sign-off differ by some 10 ps. With target 0 the I-Mem write
# data in jtag_load came out at +2 ps here and -42 ps in Tempus.
setOptMode -holdTargetSlack 0.100
optDesign -postRoute -setup -hold
optDesign -postRoute -drv

timeDesign -postRoute        -outDir timing_post -prefix post
timeDesign -postRoute -hold  -outDir timing_post -prefix post_hold
report_timing -late  -max_paths 20 > ${DESIGN_TOP}_final_timing.rpt
report_timing -early -max_paths 20 > ${DESIGN_TOP}_final_hold.rpt
write_db ${DESIGN_TOP}_postopt.db
if {[as_stop_here opt]} { return }

# ------------------------------------------------------------------------
# 6. Core fillers and metal fill (after the last cell change)
# ------------------------------------------------------------------------
# Fillers close the gaps in the rows, so the wells, implants and supply rails
# are continuous (DRC). Physical only: not in the STA/GLS netlist.
addFiller -cell $CORE_FILLERS -prefix FILLER

# Metal fill: dummy metal in empty areas, so that every layer reaches the
# minimum density per window that CMP needs (DRC density rules). Before the
# export: Quantus extracts the fill as well (it adds capacitance), and the
# GDS carries it. Floating fill, density targets from the technology LEF.
# VERIFY-LAB: whether X-FAB requires its own fill deck (Pegasus) instead
# -- then remove this step.
addMetalFill -layer $FILL_LAYERS
# The logo box (02a, top metal) must stay empty: 08_rv64_tapeout.tcl puts
# the logo there. VERIFY-LAB: whether addMetalFill already keeps out of the
# routing blockage logo_area; then the deletion below finds nothing.
if {[file readable ${DESIGN_TOP}_tapeout_geom.txt]} {
  set fh [open ${DESIGN_TOP}_tapeout_geom.txt r]
  foreach line [split [read $fh] "\n"] {
    if {[lindex $line 0] eq "logo"} { set logoBox [lrange $line 1 4] }
  }
  close $fh
  if {[info exists logoBox]} {
    if {[catch {deleteMetalFill -layer $PG_LAYER_V -area $logoBox} msg]} {
      puts "AS-post: WARNING metal fill in the logo box not deleted: $msg"
    }
  }
}
verifyMetalDensity -report ${DESIGN_TOP}_density.rpt

summaryReport -outfile ${DESIGN_TOP}_final_summary.rpt
verify_connectivity -type all > ${DESIGN_TOP}_connectivity.rpt
report_area                   > ${DESIGN_TOP}_final_area.rpt
write_db ${DESIGN_TOP}_final.db

# ------------------------------------------------------------------------
# 7. Hand-off: netlists and DEF of the final layout (02b_rv64_export.tcl)
# ------------------------------------------------------------------------
source $SCRIPT_DIR/02b_rv64_export.tcl
if {[as_stop_here finish]} { return }

# ------------------------------------------------------------------------
# 8. Merged GDS for DRC / LVS (02c_rv64_gds.tcl)
# ------------------------------------------------------------------------
source $SCRIPT_DIR/02c_rv64_gds.tcl
