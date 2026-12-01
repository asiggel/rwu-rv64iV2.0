#===============================================================================
# 07_rv64_power.tcl
#
# Voltus script (Stylus common UI): static power, IR drop and power-grid
# electromigration (EM) of the routed cc_chip_top (X-FAB XH018), core supply
# VDD (1.8 V) and the common ground GND.
#
# Inputs (variables may be set before sourcing; defaults = build directories
# of the wrapper scripts, relative to the run directory build_power/):
#   NETLIST     routed netlist from Innovus (../build_innovus/cc_chip_top_routed.v)
#   DEF         routed DEF with the power grid (../build_innovus/cc_chip_top_routed.def)
#   SPEF        Quantus SPEF of the power view's RC corner
#               (../build_quantus/cc_chip_top_rc_typ.spef)
#   POWER_VIEW  analysis view for power and rail analysis (av_typ)
#   RC_CORNER   RC corner of that view, the SPEF is read for it (rc_typ)
#   ACTIVITY    default toggle rate of inputs and flip-flops (0.2)
#   XFAB_PATHS  (environment) LEF, Liberty, QRC files, PG_PINS_*, PAD_*
#
# Steps:
#   1. design: MMMC, LEF, netlist, DEF (wires incl. special nets), SPEF
#   2. power-grid library, tech only: every cell is reduced to its LEF power
#      pins with the current spread evenly over them. Enough for the grid
#      (rings, stripes, rails); the cell-internal metal is not modelled.
#   3. static power: average current per instance from the Liberty power
#      tables and the switching activity (clocks from the SDC)
#   4. static rail analysis per net, voltage sources at the supply pads
#
# Outputs in the run directory:
#   pgv_tech/techonly.cl          power-grid library (tech views)
#   power/power.rpt               power per group, per supply net
#   power/static_<net>.ptiavg     current files for the rail analysis
#   rail/<net>_*/                 rail results per net (IR drop, EM,
#                                 resistance), Reports/ with text reports
#
# Usage: scripts/power/power.sh (see its --help), or in build_power/:
#   voltus -stylus -files <asgithub>/RWU_RV/RV_NoPipeline/scripts/07_rv64_power.tcl
#===============================================================================

set DESIGN_TOP cc_chip_top
set SCRIPT_DIR [file dirname [file normalize [info script]]]

if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
  error "XFAB_PATHS must point to the local X-FAB path file (see $SCRIPT_DIR/xh018_paths_template.tcl)"
}
source $::env(XFAB_PATHS)

if {![info exists NETLIST]}    { set NETLIST    ../build_innovus/${DESIGN_TOP}_routed.v }
if {![info exists DEF]}        { set DEF        ../build_innovus/${DESIGN_TOP}_routed.def }
if {![info exists SPEF]}       { set SPEF       ../build_quantus/${DESIGN_TOP}_rc_typ.spef }
if {![info exists POWER_VIEW]} { set POWER_VIEW av_typ }
if {![info exists RC_CORNER]}  { set RC_CORNER  rc_typ }
if {![info exists ACTIVITY]}   { set ACTIVITY   0.2 }

# Nominal core supply and the drop limit for the summary: 5 % of VDD is the
# usual sign-off target for a static drop (the library characterises its
# corners at +-10 %, the rest is left for dynamic drop and the board).
set VDD_NOM    1.8
set VDDO_NOM   3.3
set DROP_LIMIT 0.090

# ------------------------------------------------------------------------
# 1. Design
# ------------------------------------------------------------------------
read_mmmc     $SCRIPT_DIR/xh018_mmmc.tcl
read_physical -lefs $LEF_FILES
read_netlist  $NETLIST -top $DESIGN_TOP
init_design
# Only the power view is active: otherwise Voltus calculates the delays (and
# with them the slews for the internal power) in the first setup view of
# the MMMC file and asks for its SPEF.
set_analysis_view -setup [list $POWER_VIEW] -hold [list $POWER_VIEW]
read_def      $DEF
read_spef -rc_corner $RC_CORNER $SPEF

# Without CPF/UPF the supply nets are declared here. Threshold = voltage at
# which an instance is reported as violating.
set_pg_nets -net VDD -voltage $VDD_NOM -threshold [expr {$VDD_NOM - $DROP_LIMIT}] -force
set_pg_nets -net GND -voltage 0.0      -threshold $DROP_LIMIT                     -force

# ------------------------------------------------------------------------
# 2. Power-grid library (tech only)
# ------------------------------------------------------------------------
# The wire resistances come from the qrcTechFile. Should the layer names of
# the technology LEF and the QRC file ever differ, Voltus needs
# -lef_layer_map (QRC_LAYERMAP pairs).
set pg_pins_pwr {}
foreach p [lsort -unique $PG_PINS_VDD]  { lappend pg_pins_pwr $p $VDD_NOM }
# The 3.3 V pins of the pad cells are not analysed, but the library needs a
# voltage for every power pin.
foreach p [lsort -unique $PG_PINS_VDDO] { lappend pg_pins_pwr $p $VDDO_NOM }
set_pg_library_mode \
  -cell_type            techonly \
  -extraction_tech_file $QRC_TYP \
  -power_pins           $pg_pins_pwr \
  -ground_pins          [lsort -unique $PG_PINS_GND] \
  -temperature          25
write_pg_library -out_dir pgv_tech

# ------------------------------------------------------------------------
# 3. Static power
# ------------------------------------------------------------------------
# No simulation activity (VCD/TCF) yet: default toggle rate on inputs and
# flip-flops, propagated through the logic. The clocks toggle at their SDC
# frequency. clk_i runs at 100 MHz into the CGU dividers only; the core
# runs on clk_core (clk_i/80).
set_default_switching_activity -input_activity $ACTIVITY -sequential_activity $ACTIVITY
set_db power_method                static
set_db power_view                  $POWER_VIEW
set_db power_write_static_currents true
set_db power_write_db              true
set_db power_db_name               static_power.db
set_power_output_dir power
report_power -out_file power.rpt

# ------------------------------------------------------------------------
# 4. Static rail analysis: IR drop and EM
# ------------------------------------------------------------------------
# EM limits would come from the QRC tech file (-process_techgen_em_rules);
# the X-FAB file has none (VOLTUS_RAIL-1241), so EM is not checked yet.
set_rail_analysis_config \
  -method                     static \
  -accuracy                   xd \
  -analysis_view              $POWER_VIEW \
  -power_grid_libraries       [list pgv_tech/techonly.cl] \
  -extraction_tech_file       $QRC_TYP \
  -process_techgen_em_rules   true \
  -enable_rlrp_analysis       true \
  -temperature                25

set_power_data -reset
set_power_data -format current [glob -nocomplain power/static_*.ptiavg]

# Voltage sources: where the pad cells feed the core grid. sroute connects
# the core-side pin of each supply pad (PAD_VDD for VDD; PAD_GND, the one
# common ground) to the core ring with an IOWIRE; its end inside the pad is
# the source. A source on the pad cell itself (-format padcell) lands on the
# bond pad, which the tech view does not connect to the core-side pin: the
# whole grid was then floating (2026-12-01). The bond wire (spec: at most
# 0.2 Ohm) is outside the chip and not part of this analysis.
proc iowire_sources {def net cell} {
  set boxes [get_db [get_db insts -if ".base_cell.name == $cell"] .bbox]
  set srcs {}
  set fd [open $def r]
  set in_sn 0; set cur ""
  while {[gets $fd line] >= 0} {
    if {!$in_sn} { if {[string match "SPECIALNETS *" $line]} { set in_sn 1 }; continue }
    if {[string match "END SPECIALNETS*" $line]} break
    if {[regexp {^- (\S+)} $line -> n]} { set cur $n }
    if {$cur ne $net} continue
    if {![regexp {(\S+) \d+ \+ SHAPE IOWIRE \( (\S+) (\S+) \) \( (\S+) (\S+) \)} $line -> lay x1 y1 x2 y2]} continue
    if {$x2 eq "*"} { set x2 $x1 }
    if {$y2 eq "*"} { set y2 $y1 }
    foreach {x y} [list $x1 $y1 $x2 $y2] {
      set x [expr {$x / 1000.0}]; set y [expr {$y / 1000.0}]
      foreach b $boxes {
        lassign $b bx1 by1 bx2 by2
        if {$x >= $bx1 - 0.01 && $x <= $bx2 + 0.01 && $y >= $by1 - 0.01 && $y <= $by2 + 0.01} {
          lappend srcs [list $x $y $lay]
        }
      }
    }
  }
  close $fd
  return $srcs
}

set_power_pads -reset
foreach {net cell} [list VDD $PAD_VDD GND $PAD_GND] {
  set srcs [iowire_sources $DEF $net $cell]
  if {[llength $srcs] == 0} { error "07_rv64_power: no IOWIRE of $net ends in a $net supply pad" }
  set fd [open pads_$net.pp w]
  set k 0
  foreach s $srcs {
    lassign $s x y lay
    puts $fd [format "%s_src%d %.3f %.3f %s %s" $net [incr k] $x $y $lay $net]
  }
  close $fd
  puts "07_rv64_power: [llength $srcs] voltage source(s) for $net (pads_$net.pp)"
  set_power_pads -net $net -format xy -file pads_$net.pp
}

foreach net {VDD GND} {
  report_rail -type net -output_dir rail $net
}
