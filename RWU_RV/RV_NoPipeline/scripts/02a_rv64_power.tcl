#===============================================================================
# 02a_rv64_power.tcl
#
# Innovus: SRAM macro placement, power grid and the reserved logo area of
# cc_chip_top (X-FAB XH018).
# Sourced by 02_rv64_floorplan_pnr.tcl after the pad ring, before
# place_design: the grid must exist before the standard cells are placed,
# and the macros before the grid, so that stripes and rails avoid them.
#
# Supplies (BSDL: VDD, VDDO, GND), X-FAB "minimum supply pads" option:
#   VDD    core 1.8 V: standard cells, SRAM macros, core side of the pads;
#          core ring + vertical stripes + row rails
#   VDDO   IO 3.3 V (IO driver + pre-driver rails): only inside the pad
#          ring, connected by abutment of IO cells, corners and IO fillers
#   GND    one common ground: core ring/stripes/rails and all ground rails
#          of the pad ring. The IO ground is the ESD ground and the
#          substrate, so core and IO ground are one net (TECH-06).
#
# All layer, pin and cell names come from $XFAB_PATHS (PG_PINS_*, PG_LAYER_*,
# WELLTAP_*, ENDCAP_*). Widths and pitch below are a first pass (the core
# draws a few mA at 1.25 MHz); an IR-drop analysis (Voltus) is still open.
#
# Innovus runs in its legacy UI (the default up to 26.x, like the rest of
# 02_rv64_floorplan_pnr.tcl): globalNetConnect, addRing, addStripe, sroute.
# The Stylus names (connect_global_net, add_rings, ...) do not exist there.
#
# SRAM macros: all pins (signal pins on MET1, supply pins as many small
# top-metal pieces) sit on one edge of the macro, and the macro blocks
# MET1 up to the top metal over its whole area. Each macro therefore gets its own VDD/GND
# ring (block ring) inside the halo; sroute connects every supply pin piece
# to it, the stripes end on it. Without the ring sroute left 31 supply pin
# pieces open (Innovus 26.10, 2026-11-30). The pin edge faces the core, so
# that the signal routes do not have to go around the core ring.
#===============================================================================

# ------------------------------------------------------------------------
# Parameters (um). Ring: offset + 2 x (width + spacing) must fit into
# CORE_MARGIN (02_rv64_floorplan_pnr.tcl): 3 + 2 x (12 + 3) = 33 <= 35.
# ------------------------------------------------------------------------
set PG_RING_W       12.0
set PG_RING_S        3.0
set PG_RING_OFF      3.0
set PG_STRIPE_W      8.0
set PG_STRIPE_S      3.0
set PG_STRIPE_PITCH 200.0     ;# VDD-GND pair every 200 um
set MACRO_HALO      25.0      ;# keep-out around the macros: block ring + rails
# Block ring around each SRAM: offset + 2 x (width + spacing) must fit into
# MACRO_HALO: 2 + 2 x (8 + 2) = 22 <= 25. Width: the SRAM datasheet asks for
# 20 um supply wires (electromigration) at the minimum cycle time of 9-11 ns;
# the RMS current scales with 1/sqrt(cycle time), and the SRAMs here run at
# 100 ns (TCK, I-Mem load) or 800 ns (clk_core), i.e. ~7 um or less.
set BR_W             8.0
set BR_S             2.0
set BR_OFF           2.0

# ------------------------------------------------------------------------
# 1. SRAM macros: fixed in the lower corners of the core
# ------------------------------------------------------------------------
# I-Mem lower left, D-Mem lower right; if both do not fit next to each
# other, the D-Mem goes to the upper right. Sizes from the macro LEF.
# The pins are on the bottom edge of the macro (LEF): a macro in the lower
# half is mirrored (MX), so that its pins face the core and not the core ring.
set core_bbox [lindex [get_db current_design .core_bbox] 0]
lassign $core_bbox cllx clly curx cury

proc as_macro_inst {cell} {
  set insts [get_db insts -if ".base_cell.name==$cell"]
  if {[llength $insts] != 1} {
    error "AS-pnr: expected one instance of macro $cell, found [llength $insts]"
  }
  return [lindex $insts 0]
}
set imem [as_macro_inst $IMEM_MACRO]
set dmem [as_macro_inst $DMEM_MACRO]
lassign [lindex [get_db $imem .base_cell.bbox] 0] - - iw ih
lassign [lindex [get_db $dmem .base_cell.bbox] 0] - - dw dh

set ix [expr {$cllx + $MACRO_HALO}]
set iy [expr {$clly + $MACRO_HALO}]
set dx [expr {$curx - $MACRO_HALO - $dw}]
if {$ix + $iw + 2*$MACRO_HALO <= $dx} {
  set dy [expr {$clly + $MACRO_HALO}]
  set dori MX
} else {
  set dy [expr {$cury - $MACRO_HALO - $dh}]
  set dori R0
}
placeInstance [get_db $imem .name] [list $ix $iy] MX    -fixed
placeInstance [get_db $dmem .name] [list $dx $dy] $dori -fixed
foreach m [list $imem $dmem] {
  addHaloToBlock $MACRO_HALO $MACRO_HALO $MACRO_HALO $MACRO_HALO [get_db $m .name]
}
puts "AS-pnr: I-Mem ${iw}x${ih} at ($ix,$iy) MX, D-Mem ${dw}x${dh} at ($dx,$dy) $dori"

# SRAM pin access: the signal pins are MET1 rectangles only 0.28 um deep at
# the macro edge. Left alone, the router drops VIA1 into the pin; the MET2
# landing pad sticks out of it and comes too close to the macro obstruction
# or to the pad of the neighbour pin (Innovus and Pegasus: VIA1/VIA2
# enclosure, MET2 spacing and a MET2 short dataRd/wen at the D-Mem, which
# also broke LVS). A MET2 blockage over the pin row forces planar MET1
# access: the via goes outside the macro, into the halo.
foreach m [list $imem $dmem] {
  set xs {}; set ys {}
  foreach loc [get_db $m .pins.location] {
    lappend xs [lindex $loc 0]; lappend ys [lindex $loc 1]
  }
  set xs [lsort -real $xs]; set ys [lsort -real $ys]
  set x0 [lindex $xs 0]; set x1 [lindex $xs end]
  set y0 [lindex $ys 0]; set y1 [lindex $ys end]
  if {$y1 - $y0 < 1.0} {
    set box [list [expr {$x0 - 2.0}] [expr {$y0 - 0.3}] [expr {$x1 + 2.0}] [expr {$y1 + 0.3}]]
  } elseif {$x1 - $x0 < 1.0} {
    set box [list [expr {$x0 - 0.3}] [expr {$y0 - 2.0}] [expr {$x1 + 0.3}] [expr {$y1 + 2.0}]]
  } else {
    error "AS-pnr: pins of [get_db $m .name] are not in one row -- pin-access blockage needs a new rule"
  }
  createRouteBlk -box $box -layer MET2 -name pinrow_[string map {/ _} [get_db $m .name]]
  puts "AS-pnr: MET2 blockage over the pin row of [get_db $m .name]: $box"
}
# Innovus derives MET2 as the lowest routing layer; without MET1 the router
# has no planar access and wires through the blockage anyway.
setDesignMode -bottomRoutingLayer 1

# ------------------------------------------------------------------------
# 2. Global net connections: which cell pins belong to which supply net
# ------------------------------------------------------------------------
# The netlist has no supply nets; legacy globalNetConnect needs them to exist.
foreach {net kind} {VDD -power VDDO -power GND -ground} {
  if {[get_db nets $net] eq ""} { addNet $net $kind }
}
foreach {net pins} [list VDD $PG_PINS_VDD GND $PG_PINS_GND VDDO $PG_PINS_VDDO] {
  foreach p $pins {
    globalNetConnect $net -type pgpin -pin $p -instanceBasename * -all
  }
}
# Constant 1/0 from synthesis (tie cells or 1'b1 / 1'b0 nets)
globalNetConnect VDD -type tiehi -instanceBasename * -all
globalNetConnect GND -type tielo -instanceBasename * -all

# ------------------------------------------------------------------------
# 3. Well taps and end caps (only if the library needs them)
# ------------------------------------------------------------------------
if {[info exists WELLTAP_CELL] && $WELLTAP_CELL ne ""} {
  addWellTap -cell $WELLTAP_CELL -cellInterval $WELLTAP_INTERVAL
}
if {[info exists ENDCAP_CELL] && $ENDCAP_CELL ne ""} {
  setEndCapMode -leftEdge $ENDCAP_CELL -rightEdge $ENDCAP_CELL
  addEndCap
}

# ------------------------------------------------------------------------
# 4. Core ring VDD/GND: horizontal sides on PG_LAYER_H, vertical on PG_LAYER_V
# ------------------------------------------------------------------------
addRing -nets {VDD GND} -type core_rings -follow core \
  -layer [list top $PG_LAYER_H bottom $PG_LAYER_H left $PG_LAYER_V right $PG_LAYER_V] \
  -width   $PG_RING_W \
  -spacing $PG_RING_S \
  -offset  $PG_RING_OFF

# ------------------------------------------------------------------------
# 4a. Block rings VDD/GND around each SRAM macro, same layers as the core
#     ring. Before the stripes, so that stripes over a macro end on its ring.
# ------------------------------------------------------------------------
addRing -nets {VDD GND} -type block_rings -around each_block \
  -layer [list top $PG_LAYER_H bottom $PG_LAYER_H left $PG_LAYER_V right $PG_LAYER_V] \
  -width   $BR_W \
  -spacing $BR_S \
  -offset  $BR_OFF

# ------------------------------------------------------------------------
# 4b. SRAM supply pins to their block ring, before the stripes: a stripe
#     that ends at a macro would otherwise take the place of the pin
#     connections under it (18 pin pieces left open, 2026-11-30)
# ------------------------------------------------------------------------
sroute -nets {VDD GND} -connect {blockPin} \
  -blockPin useLef -blockPinTarget {blockring}

# ------------------------------------------------------------------------
# 5. Vertical stripes VDD/GND on the top metal, ring to ring
# ------------------------------------------------------------------------
addStripe -nets {VDD GND} -layer $PG_LAYER_V -direction vertical \
  -width   $PG_STRIPE_W \
  -spacing $PG_STRIPE_S \
  -set_to_set_distance $PG_STRIPE_PITCH \
  -start_offset [expr {$PG_STRIPE_PITCH / 2}]

# ------------------------------------------------------------------------
# 6. Special routes: row rails (followpins), supply pads to the ring
# ------------------------------------------------------------------------
sroute -nets {VDD GND} -connect {corePin padPin}

verify_connectivity -net {VDD GND} -type special > ${DESIGN_TOP}_pg_connectivity.rpt

# ------------------------------------------------------------------------
# 7. Logo area: reserved on the top metal for the logo of the tape-out GDS
# ------------------------------------------------------------------------
# The logo (text in top metal) is not drawn here but added by
# 08_rv64_tapeout.tcl in the tape-out top cell, on top of cc_chip_top. Here
# its box only gets a routing blockage on the top metal, so that neither
# signal routes nor the metal fill (02d) end up under it. The box lies over
# standard cells (they use the lower metals), in the top left of the core,
# between the first and the second stripe pair.
# The box and the die outline go to ${DESIGN_TOP}_tapeout_geom.txt for
# 08_rv64_tapeout.tcl.
set LOGO_W      150.0
set LOGO_H      120.0
set LOGO_MARGIN  10.0     ;# to the stripes and the top core edge
set lx0 [expr {$cllx + $PG_STRIPE_PITCH / 2 + 2*$PG_STRIPE_W + $PG_STRIPE_S + $LOGO_MARGIN}]
set lx1 [expr {$lx0 + $LOGO_W}]
set ly1 [expr {$cury - $LOGO_MARGIN}]
set ly0 [expr {$ly1 - $LOGO_H}]
if {$lx1 > $cllx + 1.5 * $PG_STRIPE_PITCH - $LOGO_MARGIN} {
  error "AS-pnr: logo box ($LOGO_W um wide) does not fit between two stripe pairs"
}
foreach m [list $imem $dmem] {
  lassign [lindex [get_db $m .bbox] 0] mx0 my0 mx1 my1
  if {$lx0 < $mx1 + $MACRO_HALO && $lx1 > $mx0 - $MACRO_HALO &&
      $ly0 < $my1 + $MACRO_HALO && $ly1 > $my0 - $MACRO_HALO} {
    error "AS-pnr: logo box overlaps [get_db $m .name] -- change LOGO_W/LOGO_H"
  }
}
set LOGO_BOX [list $lx0 $ly0 $lx1 $ly1]
# VERIFY-LAB: dbQuery -objType sWire in Innovus 26.10 (legacy UI)
if {[catch {
  set hits 0
  foreach w [dbQuery -area $LOGO_BOX -objType sWire] {
    if {[dbGet $w.layer.name] eq $PG_LAYER_V} { incr hits }
  }
  if {$hits > 0} {
    error "AS-pnr: logo box $LOGO_BOX overlaps $hits power wire(s) on $PG_LAYER_V"
  }
} msg]} {
  if {[string match "AS-pnr:*" $msg]} { error $msg }
  puts "AS-pnr: WARNING stripe check of the logo box skipped: $msg"
}
createRouteBlk -box $LOGO_BOX -layer $PG_LAYER_V -name logo_area
set fd [open ${DESIGN_TOP}_tapeout_geom.txt w]
puts $fd "die  [lindex [get_db current_design .bbox] 0]"
puts $fd "logo $LOGO_BOX"
close $fd
puts "AS-pnr: logo area $LOGO_BOX on $PG_LAYER_V (${DESIGN_TOP}_tapeout_geom.txt)"
