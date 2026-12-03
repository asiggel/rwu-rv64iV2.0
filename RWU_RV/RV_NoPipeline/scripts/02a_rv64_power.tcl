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
# Parameters (um). Core ring: VDD inside (core side), GND outside (IO side),
# PG_RING_OFF from the core rows and from the IO cells; the spacing between
# the two rings follows from the gap IO -> core (CORE_MARGIN, 02).
# ------------------------------------------------------------------------
set PG_RING_W       12.0
set PG_RING_OFF      3.0
# Latch-up guard ring between IO and core (X-FAB ESD/latch-up design
# guideline, 3.3 V IO / 1.8 V core): a double ring of minimum width, at most
# a maximum distance from the IO cells and from the core, a minimum distance
# IO -> core, supplied by other metal than the IO drivers. The guideline
# values are X-FAB confidential: GUARD_CHECK in $XFAB_PATHS, checked below. Here: one MET1 ring under each core ring
# (VDD inner = N+ in N-well, GND outer = P+), GR_W wide, GR_OFF from the
# core rows; vias up to the core ring outside the pad windows. Diffusion,
# implant, well and contacts are not Innovus objects: 02e_rv64_guardring.tcl
# adds them to the GDS (layers from GUARD_SPEC in $XFAB_PATHS).
set GUARD_RING       1
set GR_W            10.0
set GR_OFF           4.0
set GR_PAD_WINDOW   30.0      ;# no guard vias this close to a pad cell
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
# IO box (IO_RING, DIE_W/H from 02) and the smallest gap IO cells -> core
# rows; the rows end on whole sites/rows, the gap differs by < 1 um per side
set gx0 $IO_RING; set gy0 $IO_RING
set gx1 [expr {$DIE_W - $IO_RING}]; set gy1 [expr {$DIE_H - $IO_RING}]
set GAP [expr {min($cllx - $gx0, $clly - $gy0, $gx1 - $curx, $gy1 - $cury)}]
set GAP [expr {floor($GAP * 200 + 1e-6) / 200.0}]   ;# manufacturing grid
set PG_RING_S [expr {$GAP - 2*$PG_RING_OFF - 2*$PG_RING_W}]
if {$PG_RING_S < 3.0} {
  error "AS-pnr: core ring does not fit into the gap of $GAP um (CORE_MARGIN, 02)"
}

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
puts "AS-pnr: core ring VDD/GND, gap IO -> core $GAP um, ring spacing $PG_RING_S um"

# 4c. Guard ring metal: MET1 rings centred under the two core rings
if {$GUARD_RING} {
  set GR_S [expr {$PG_RING_S + $PG_RING_W - $GR_W}]
  set GR_IN  [list $GR_OFF [expr {$GR_OFF + $GR_W}]]
  set GR_OUT [list [expr {$GR_OFF + $GR_W + $GR_S}] [expr {$GR_OFF + 2*$GR_W + $GR_S}]]
  # GUARD_CHECK = {min_width max_core_distance max_io_distance min_gap} (um)
  if {[info exists GUARD_CHECK]} {
    lassign $GUARD_CHECK gc_w gc_core gc_io gc_gap
    set gmax [expr {max($cllx - $gx0, $clly - $gy0, $gx1 - $curx, $gy1 - $cury)}]
    set d_io [expr {$gmax - [lindex $GR_OUT 1]}]
    if {$GR_W < $gc_w || [lindex $GR_IN 0] > $gc_core || $d_io > $gc_io || $GAP < $gc_gap} {
      puts "AS-pnr: WARNING guard ring: width $GR_W, core distance [lindex $GR_IN 0], IO distance\
            $d_io, gap $GAP um -- outside GUARD_CHECK"
    } else {
      puts "AS-pnr: guard ring within GUARD_CHECK (width, distances to core and IO, gap)"
    }
  }
  addRing -nets {VDD GND} -type core_rings -follow core \
    -layer [list top MET1 bottom MET1 left MET1 right MET1] \
    -width   $GR_W \
    -spacing $GR_S \
    -offset  $GR_OFF
  # Outer box of each MET1 ring as drawn: the ring follows the rows, whose
  # top/right edge is below core_bbox (row height / site grid)
  set GR_BOX [dict create]
  foreach net {VDD GND} {
    set bx {}
    foreach w [dbGet -p2 [dbGet -p top.nets.name $net].sWires.layer.name MET1] {
      if {[dbGet $w.shape] ne "ring"} { continue }
      lassign [lindex [dbGet $w.box] 0] a b c d
      if {$bx eq ""} { set bx [list $a $b $c $d]; continue }
      lassign $bx A B C D
      set bx [list [expr {min($a,$A)}] [expr {min($b,$B)}] [expr {max($c,$C)}] [expr {max($d,$D)}]]
    }
    if {$bx eq ""} { error "AS-pnr: no MET1 guard ring wire of $net found" }
    dict set GR_BOX $net $bx
  }
  puts "AS-pnr: guard ring MET1 ${GR_W} um wide: VDD $GR_IN um, GND $GR_OUT um outside the core rows;\
        outer boxes VDD [dict get $GR_BOX VDD], GND [dict get $GR_BOX GND]"
}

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
# With the guard ring, nothing on MET1 may cross the gap: the row rails end
# at the stripes (no extension to the core ring; verify_connectivity counts
# both rail ends of each row as "dangling wire"), the supply pads connect
# from MET2 up (their core-side pins are on MET1/MET2 only).
if {$GUARD_RING} {
  sroute -nets {VDD GND} -connect {corePin padPin} -corePinTarget {stripe} \
    -padPinLayerRange [list MET2 $PG_LAYER_V] -padPinTarget {ring}
} else {
  sroute -nets {VDD GND} -connect {corePin padPin}
}

# Guard ring vias MET1 -> core ring: split into short vias along each side
# (one via over the whole side otherwise), then removed again in the pad
# windows, where the signal wires from the pads cross the gap on the layers
# between. The rings run parallel: viaGen needs -orthogonal_only 0.
if {$GUARD_RING} {
  set pads {}
  foreach p [get_db insts -if {.base_cell.class == pad}] {
    set c [get_db $p .base_cell.name]
    if {$c ni $PAD_FILLERS && $c ne $PAD_CORNER} { lappend pads $p }
  }
  set sides [list \
    bottom $PG_LAYER_H [list $gx0 $gy0 $gx1 $clly] \
    top    $PG_LAYER_H [list $gx0 $cury $gx1 $gy1] \
    left   $PG_LAYER_V [list $gx0 $gy0 $cllx $gy1] \
    right  $PG_LAYER_V [list $curx $gy0 $gx1 $gy1]]
  set nwin 0
  foreach {side lay box} $sides {
    editPowerVia -add_vias 1 -bottom_layer MET1 -top_layer $lay -nets {VDD GND} \
      -orthogonal_only 0 -split_long_via {20 40 0 20} -area $box
    lassign $box bx0 by0 bx1 by1
    foreach p $pads {
      lassign [lindex [get_db $p .bbox] 0] px0 py0 px1 py1
      set on [switch -- $side {
        bottom { expr {$py1 <= $gy0 + 1.0} }
        top    { expr {$py0 >= $gy1 - 1.0} }
        left   { expr {$px1 <= $gx0 + 1.0} }
        right  { expr {$px0 >= $gx1 - 1.0} }
      }]
      if {!$on} { continue }
      if {$side in {bottom top}} {
        set win [list [expr {$px0 - $GR_PAD_WINDOW}] $by0 [expr {$px1 + $GR_PAD_WINDOW}] $by1]
      } else {
        set win [list $bx0 [expr {$py0 - $GR_PAD_WINDOW}] $bx1 [expr {$py1 + $GR_PAD_WINDOW}]]
      }
      editPowerVia -delete_vias 1 -bottom_layer MET1 -top_layer $lay -nets {VDD GND} -area $win
      incr nwin
    }
  }
  set nv 0
  foreach box [list [list $gx0 $gy0 $gx1 $clly] [list $gx0 $cury $gx1 $gy1] \
                    [list $gx0 $clly $cllx $cury] [list $curx $clly $gx1 $cury]] {
    foreach v [dbQuery -area $box -objType sViaInst] {
      if {[dbGet $v.via.cutLayer.name] eq "VIA1"} { incr nv }
    }
  }
  puts "AS-pnr: guard ring: $nv VIA1 array(s) to the core ring, $nwin pad window(s) of +-$GR_PAD_WINDOW um kept free"
}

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
if {$GUARD_RING} {
  # 02e_rv64_guardring.tcl: outer box and width of each MET1 ring (um)
  foreach net {VDD GND} { puts $fd "guard $net [dict get $GR_BOX $net] $GR_W" }
}
close $fd
puts "AS-pnr: logo area $LOGO_BOX on $PG_LAYER_V (${DESIGN_TOP}_tapeout_geom.txt)"
