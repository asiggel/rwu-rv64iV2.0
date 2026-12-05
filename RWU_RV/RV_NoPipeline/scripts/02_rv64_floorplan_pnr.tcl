#===============================================================================
# 02_rv64_floorplan_pnr.tcl
#
# Innovus script: floorplan, pad-ring placement, SRAM macro placement, power
# grid, standard-cell placement, CTS and routing with antenna fixing for
# cc_chip_top (X-FAB XH018). Ends with the checkpoint cc_chip_top_routed.db.
# The next Innovus step (post-route optimization, core fillers, metal fill,
# hand-off netlists, GDS) is 02d_rv64_postroute.tcl.
#
# Stages (STOP_AFTER): fp | place | cts | route (default: all)
#   fp     floorplan, pad ring, macros, power grid  (02a_rv64_power.tcl)
#   route  ... routing + antenna fixing
#
# Pad ring (TECH-06, closed 2026-11-30): fixed pad order PAD_ORDER below,
# pads spread evenly over each side. Power grid (ring, stripes, rails) is
# still a first pass: widths and pitch are estimates, no IR-drop analysis.
#
# Die size and IO-ring depth come from spec section 4.1.3:
#   - core ~3.5-4.5 mm^2 / ~2 mm side  (measured synth. area: 3.04 mm^2)
#   - die side ~2.5-2.7 mm, core-limited (28 pads, ring mostly filler)
#   -> die 2600 x 2600 um, IO ring depth = pad cell height (257 um),
#      51 um between IO ring and core rows: core power ring + guard ring
#
# Before running:
#   01b_rv64_syn.tcl must have written innovus/cc_chip_top.db. Libraries,
#   LEF, MMMC and SDC come in with that DB.
#   XFAB_PATHS = local X-FAB path file (NDA, not in git): this script takes
#                the site, pad, corner and IO filler cell names from it
#                (template: scripts/xh018_paths_template.tcl)
#
# Usage (run directory with a link innovus -> build_genus/innovus):
#   innovus -batch -files <asgithub>/RWU_RV/RV_NoPipeline/scripts/02_rv64_floorplan_pnr.tcl
# or with GUI / step by step / DRC + antenna summary:
#   scripts/innovus/innovus_pnr.sh  (see its --help)
#===============================================================================

set DESIGN_TOP cc_chip_top

if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
  error "XFAB_PATHS must point to the local X-FAB path file (see scripts/xh018_paths_template.tcl)"
}
source $::env(XFAB_PATHS)

# Optional stop point for step-by-step runs (scripts/innovus/innovus_pnr.sh
# -s): fp | place | cts | route. Not set = full flow.
if {![info exists STOP_AFTER]} { set STOP_AFTER route }
proc as_stop_here {stage} {
  global STOP_AFTER
  if {$STOP_AFTER eq $stage} {
    puts "AS-pnr: stopped after stage '$stage' (STOP_AFTER)."
    return 1
  }
  return 0
}

# ------------------------------------------------------------------------
# 1. Read the common DB checkpoint written by Genus (01b_rv64_syn.tcl)
# ------------------------------------------------------------------------
read_db innovus/${DESIGN_TOP}.db

# Placement, CTS and the router use several threads. One Innovus_Impl_System
# license allows 8 (Innovus 26.10); without this line the flow runs on one.
# PNR_CPUS (environment) lowers it on a shared machine.
set PNR_CPUS 8
if {[info exists ::env(PNR_CPUS)]} { set PNR_CPUS $::env(PNR_CPUS) }
setMultiCpuUsage -localCpu $PNR_CPUS

# ------------------------------------------------------------------------
# 2. Floorplan: die 2600x2600um, IO ring depth 257um on all sides
# ------------------------------------------------------------------------
set DIE_W       2600.0
set DIE_H       2600.0
set IO_RING     257.0
# Space between the IO ring and the core rows: core power ring and the
# double latch-up guard ring under it (02a_rv64_power.tcl). The X-FAB
# ESD/latch-up guideline (3.3 V IO, 1.8 V core) asks for a minimum distance
# from the IO cells to the core circuits (GUARD_CHECK in $XFAB_PATHS);
# 35 um until 2026-12-03
set CORE_MARGIN 51.0
set CORE_SIZE   [expr {$DIE_W - 2*$IO_RING - 2*$CORE_MARGIN}]
set PAD_W       60.0
set CORNER_CELL $PAD_CORNER

# Die, IO and core box are given explicitly (-b) with -noSnapToGrid. Without
# it Innovus snaps the core margin to the site grid and the die becomes
# 2599.44 um: the IO ring between the corners is then 2085.44 um long, and
# the 0.44 um cannot be closed with the 1 um IO fillers (broken pad ring
# supply rails). Instead the die and the IO ring stay on whole um, and the
# core origin is rounded down to the site grid, which is also the pitch of
# the routing tracks (start 0.28 um): cell pins stay on the tracks. The
# upper/right core edge is rounded up to whole rows/sites: the rows (and
# the rings that follow them) end there, not at CORE_SIZE.
# Result (Innovus 26.10, CORE_MARGIN 35): die 0..2600, IO box 257..2343,
# core 291.76..2307.76 = 3600 sites x 450 rows.
# CORE_MARGIN 51: core 308..2292.08 x 308..2292.64 = 3543 sites x 443 rows.
lassign [lindex [get_db [get_db sites $CORE_SITE] .size] 0] SITE_W ROW_H
set CORE_LL  [expr {floor(($IO_RING + $CORE_MARGIN) / $SITE_W + 1e-6) * $SITE_W}]
set CORE_LL  [expr {round($CORE_LL * 1000) / 1000.0}]
set CORE_URX [expr {round(($CORE_LL + ceil($CORE_SIZE / $SITE_W - 1e-6) * $SITE_W) * 1000) / 1000.0}]
set CORE_URY [expr {round(($CORE_LL + ceil($CORE_SIZE / $ROW_H  - 1e-6) * $ROW_H)  * 1000) / 1000.0}]
floorPlan -site $CORE_SITE -noSnapToGrid -b [list \
  0 0 $DIE_W $DIE_H \
  $IO_RING $IO_RING [expr {$DIE_W-$IO_RING}] [expr {$DIE_H-$IO_RING}] \
  $CORE_LL $CORE_LL $CORE_URX $CORE_URY]
puts "AS-pnr: die  bbox [get_db current_design .bbox] (expected 0 0 $DIE_W $DIE_H)"
puts "AS-pnr: core bbox [get_db current_design .core_bbox], [llength [get_db rows]] rows"

# ------------------------------------------------------------------------
# 3. Pad-ring placement (TECH-06, spec section "Pad Ring")
# ------------------------------------------------------------------------
# Pad numbers 1..28 run counter-clockwise from the lower left corner:
# bottom left->right, right bottom->top, top right->left, left top->bottom.
# Each side has one supply pair in its middle, never next to a corner
# (bond-wire inductance). The two VDDO/GND pairs sit among the outputs
# (GPIO, CS, test outputs), the two VDD/GND pairs next to the asynchronous inputs
# clk_i, rst_i and the JTAG pins. Entries are the top-level instance
# names in cc_chip_top; the BSDL PIN_MAP uses the same numbers.
set PAD_ORDER {
  bottom {g_gpio[0].pad g_gpio[1].pad g_gpio[2].pad pad_vddo_0 pad_gnd_0
          g_gpio[3].pad g_gpio[4].pad}
  right  {g_gpio[5].pad g_gpio[6].pad pad_clk_core pad_vddo_1 pad_gnd_1
          pad_rst_core g_gpio[7].pad pad_cs}
  top    {pad_uart_tx pad_uart_rx pad_rst pad_vdd_0 pad_gnd_2 pad_clk}
  left   {pad_tck pad_trst pad_tms pad_vdd_1 pad_gnd_3 pad_tdi pad_tdo}
}

set padCellNames [list $PAD_IN $PAD_IN_ST $PAD_OUT $PAD_BIDIR \
                        $PAD_VDD $PAD_GND $PAD_VDDO]
set padInsts {}
foreach pc $padCellNames {
  foreach i [get_db insts -if ".base_cell.name==$pc"] {
    lappend padInsts [get_db $i .name]
  }
}

# Signal pad cells sit one level down in the cc_pad_* wrapper
# ("pad_clk/g_cmos.pad"), supply pads are top-level instances.
proc as_find_pad {tok padInsts} {
  set hits {}
  foreach n $padInsts {
    if {$n eq $tok || [string first "$tok/" $n] == 0} { lappend hits $n }
  }
  if {[llength $hits] != 1} {
    error "AS-pnr: PAD_ORDER entry '$tok' matches [llength $hits] pad cells: $hits"
  }
  return [lindex $hits 0]
}

array set sideInsts {}
set used {}
foreach {side toks} $PAD_ORDER {
  set sideInsts($side) {}
  foreach t $toks {
    set n [as_find_pad $t $padInsts]
    lappend sideInsts($side) $n
    lappend used $n
  }
}
if {[llength $used] != [llength $padInsts] || [llength [lsort -unique $used]] != [llength $used]} {
  error "AS-pnr: PAD_ORDER lists [llength $used] pads, the netlist has [llength $padInsts]"
}
puts "AS-pnr: [llength $used] pad instances placed by PAD_ORDER."

# Even spread along the side on a 1 um grid (IO_CELLS_3V placement grid;
# the IO fillers close the gaps). Top and left are listed in ring order,
# i.e. against the coordinate direction.
proc as_place_side {side insts dieW dieH ioRing padW} {
  set n [llength $insts]
  if {$n == 0} { return }
  if {$side in {top left}} { set insts [lreverse $insts] }
  switch $side {
    bottom { set y 0.0;                    set ori R0;   set len $dieW }
    top    { set y [expr {$dieH-$ioRing}]; set ori R180; set len $dieW }
    left   { set x 0.0;                    set ori R270; set len $dieH }
    right  { set x [expr {$dieW-$ioRing}]; set ori R90;  set len $dieH }
  }
  set free [expr {int($len - 2*$ioRing - $n*$padW)}]
  set gap  [expr {$free / ($n + 1)}]
  set pos  [expr {$ioRing + $gap + ($free - ($n + 1)*$gap) / 2}]
  foreach inst $insts {
    if {$side in {bottom top}} {
      placeInstance $inst [list $pos $y] $ori -fixed
    } else {
      placeInstance $inst [list $x $pos] $ori -fixed
    }
    set pos [expr {$pos + $padW + $gap}]
  }
  puts "AS-pnr: placed $n pad(s) on side '$side', gap $gap um."
}

as_place_side bottom $sideInsts(bottom) $DIE_W $DIE_H $IO_RING $PAD_W
as_place_side right  $sideInsts(right)  $DIE_W $DIE_H $IO_RING $PAD_W
as_place_side top    $sideInsts(top)    $DIE_W $DIE_H $IO_RING $PAD_W
as_place_side left   $sideInsts(left)   $DIE_W $DIE_H $IO_RING $PAD_W

# ------------------------------------------------------------------------
# 4. Corner cells (not in the netlist; added here as physical-only)
# ------------------------------------------------------------------------
addInst -cell $CORNER_CELL -inst IOCORNER_BL -physical -place_status fixed \
        -loc [list 0.0 0.0] -ori R0
addInst -cell $CORNER_CELL -inst IOCORNER_BR -physical -place_status fixed \
        -loc [list [expr {$DIE_W-$IO_RING}] 0.0] -ori MY
addInst -cell $CORNER_CELL -inst IOCORNER_TR -physical -place_status fixed \
        -loc [list [expr {$DIE_W-$IO_RING}] [expr {$DIE_H-$IO_RING}]] -ori R180
addInst -cell $CORNER_CELL -inst IOCORNER_TL -physical -place_status fixed \
        -loc [list 0.0 [expr {$DIE_H-$IO_RING}]] -ori MX

# ------------------------------------------------------------------------
# 5. IO-ring fillers (close remaining gaps on all 4 sides)
# ------------------------------------------------------------------------
# No -fillAnyGap: it forces the first (widest) filler into every gap that
# is too small for it, overlapping its neighbour -- Pegasus found 44000
# DRC results in the ring (merged contacts, vias, gates). The pads sit on
# the 1 um grid and the narrowest filler is 1 um wide, so the list closes
# every gap exactly.
set fillerCells $PAD_FILLERS
foreach s {bottom top left right} {
  addIoFiller -cell $fillerCells -side $s
}

# ------------------------------------------------------------------------
# 5a. SRAM macros (fixed) and power grid -- before the standard cells
# ------------------------------------------------------------------------
source [file join [file dirname [file normalize [info script]]] 02a_rv64_power.tcl]

# ------------------------------------------------------------------------
# 6. Checkpoint after floorplan + pad ring + power grid
# ------------------------------------------------------------------------
write_db ${DESIGN_TOP}_fp.db
summaryReport -outfile ${DESIGN_TOP}_fp_summary.rpt
if {[as_stop_here fp]} { return }

# ------------------------------------------------------------------------
# 7. Standard-cell placement (macros are fixed since 02a)
# ------------------------------------------------------------------------
place_design

write_db ${DESIGN_TOP}_placed.db
report_area    > ${DESIGN_TOP}_placed_area.rpt
if {[as_stop_here place]} { return }

# ------------------------------------------------------------------------
# 8. Clock tree synthesis
# ------------------------------------------------------------------------
create_ccopt_clock_tree_spec
ccopt_design

write_db ${DESIGN_TOP}_cts.db
report_timing -max_paths 10 > ${DESIGN_TOP}_cts_timing.rpt
if {[as_stop_here cts]} { return }

# ------------------------------------------------------------------------
# 9. Routing with antenna fixing
# ------------------------------------------------------------------------
# Antenna effect: during manufacturing a long metal wire collects charge
# before the upper layer connects it to a diffusion; the charge can break the
# thin gate oxide it ends on. The router first changes layers near the gate
# (the wire is cut into short pieces), and where that is not enough it puts
# an antenna diode (ANTENNA_CELL) next to the gate to drain the charge.
# These Common UI attributes also exist in the legacy UI of Innovus 26.10.
set_db route_design_detail_fix_antenna      true
set_db route_design_antenna_diode_insertion true
set_db route_design_antenna_cell_name       $ANTENNA_CELL
routeDesign
# A second repair pass on the remaining DRC violations only. The SRAM pin
# row used to leave 25-90 violations here (via inside the 0.28 um MET1 pin,
# MET2 pad too close to the macro obstruction); since the MET2 blockage over
# the pin row and MET1 as routing layer (02a) the route is DRC-clean.
ecoRoute -fix_drc

# ------------------------------------------------------------------------
# 10. Reports + checkpoint (input of 02d_rv64_postroute.tcl)
# ------------------------------------------------------------------------
summaryReport -outfile ${DESIGN_TOP}_route_summary.rpt
verify_connectivity -type all > ${DESIGN_TOP}_connectivity.rpt
report_area                   > ${DESIGN_TOP}_route_area.rpt
report_timing -max_paths 20   > ${DESIGN_TOP}_route_timing.rpt
write_db ${DESIGN_TOP}_routed.db
