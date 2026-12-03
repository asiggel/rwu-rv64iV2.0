#===============================================================================
# 08_rv64_tapeout.tcl
#
# Tape-out GDS of cc_chip_top (X-FAB XH018): a new top cell around the
# layout of Innovus with the seal ring of the PDK and the logo. Runs in
# tclsh, normally through scripts/tapeout/tapeout.sh; writes into the
# current directory (build_tapeout/, never in git: X-FAB layout).
#
#   <TAPEOUT_TOP>                  new top cell
#     cc_chip_top        at (0,0)  die of Innovus (02c_rv64_gds.tcl), with
#                                  pad ring, core and pad labels
#     <SEALRING_CELL>    at SEALRING_ORIGIN
#                                  seal ring cell of the PDK, around the die
#     <TAPEOUT_TOP>_LOGO in the logo box of 02a_rv64_power.tcl
#                                  LOGO_TEXT as pixel font on the top metal
#
# The die itself stays 2600 um x 2600 um (pad ring, pin plan of the spec);
# the seal ring lies outside of it, the chip grows by its width.
#
# Usage: tclsh 08_rv64_tapeout.tcl <cc_chip_top.gds> <cc_chip_top_tapeout_geom.txt>
#                                  <cc_chip_top_labels.txt>
#
# Outputs:
#   <TAPEOUT_TOP>.gds        the GDS for X-FAB
#   tapeout.rpt              top cell, units, die, seal ring and logo boxes
#   cc_chip_top_pins.txt     pad list for the bond plan, counter-clockwise
#                            from the lower left corner
#
# From $XFAB_PATHS: SEALRING_GDS, SEALRING_CELL, SEALRING_ORIGIN, STREAM_MAP,
# PG_LAYER_V; optional TAPEOUT_TOP, LOGO_TEXT, LOGO_PIXEL, LOGO_GDS_LAYER.
# Env SEALRING_GDS + SEALRING_CELL (tapeout.sh, PCell of the PDK via
# tapeout/sealring_pcell.sh) take precedence over $XFAB_PATHS.
# Without SEALRING_GDS but with SEALRING_SPEC the ring is drawn by
# 08a_rv64_sealring.tcl into sealring.gds (cell default <TAPEOUT_TOP>_SEAL,
# origin default 0 0) -- for a PDK whose seal ring exists only as PCell.
# VERIFY-LAB: never run with the real seal ring cell; DRC of the result
# (tapeout.sh) shows whether the ring sits where X-FAB wants it.
#===============================================================================

set DESIGN_TOP cc_chip_top

if {$argc != 3} {
  puts stderr "usage: tclsh 08_rv64_tapeout.tcl <gds> <tapeout_geom.txt> <labels.txt>"
  exit 2
}
lassign $argv GDS GEOM LABELS
if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
  puts stderr "XFAB_PATHS must point to the local X-FAB path file (see xh018_paths_template.tcl)"
  exit 2
}
source $::env(XFAB_PATHS)

if {![info exists TAPEOUT_TOP]} { set TAPEOUT_TOP ${DESIGN_TOP}_tapeout }
# Seal ring source, first match: the PCell GDS of tapeout.sh
# (sealring_pcell.sh, passed as env SEALRING_GDS/SEALRING_CELL), a
# SEALRING_GDS of $XFAB_PATHS, or drawn from SEALRING_SPEC (08a)
set SEALRING_SOURCE "SEALRING_GDS"
if {[info exists ::env(SEALRING_GDS)] && $::env(SEALRING_GDS) ne ""} {
  set SEALRING_GDS    $::env(SEALRING_GDS)
  set SEALRING_CELL   $::env(SEALRING_CELL)
  set SEALRING_ORIGIN [list 0 0]
  set SEALRING_SOURCE "PDK PCell (sealring_pcell.sh)"
} elseif {![info exists SEALRING_GDS] && [info exists SEALRING_SPEC]} {
  source [file join [file dirname [info script]] 08a_rv64_sealring.tcl]
  if {![info exists SEALRING_CELL]}   { set SEALRING_CELL ${TAPEOUT_TOP}_SEAL }
  if {![info exists SEALRING_ORIGIN]} { set SEALRING_ORIGIN [list 0 0] }
  if {![info exists GDS_UNIT]}        { set GDS_UNIT 1000 }
  set gfh [open $GEOM r]
  foreach line [split [read $gfh] "\n"] {
    if {[lindex $line 0] eq "die"} { set sdie [lrange $line 1 4] }
  }
  close $gfh
  if {![info exists sdie]} { puts stderr "$GEOM: no 'die' line"; exit 2 }
  set SEALRING_GDS [file normalize sealring.gds]
  sealring_write $SEALRING_GDS $SEALRING_CELL $sdie $GDS_UNIT $SEALRING_SPEC
  set SEALRING_SOURCE "drawn from SEALRING_SPEC (08a)"
}
foreach v {SEALRING_GDS SEALRING_CELL SEALRING_ORIGIN STREAM_MAP PG_LAYER_V} {
  if {![info exists $v]} {
    puts stderr "\$XFAB_PATHS does not set $v (see xh018_paths_template.tcl)"
    exit 2
  }
}
foreach f [list $GDS $GEOM $LABELS $SEALRING_GDS $STREAM_MAP] {
  if {![file readable $f]} { puts stderr "tape-out input not readable: $f"; exit 2 }
}
if {![info exists LOGO_TEXT]}   { set LOGO_TEXT [list "RWU" "RV64I" "2026"] }
# Pixel of the logo font (um): line width and spacing of the letters, so it
# must be at least the minimum width and spacing of the top metal
if {![info exists LOGO_PIXEL]}  { set LOGO_PIXEL 4.0 }

# ------------------------------------------------------------------------
# GDSII records
# ------------------------------------------------------------------------
proc gds_rec {type dtype {data ""}} {
  return [binary format SccA* [expr {4 + [string length $data]}] $type $dtype $data]
}
proc gds_str {s} { if {[string length $s] % 2} { append s "\0" }; return $s }
proc gds_real8_decode {bytes} {
  # GDSII excess-64 base-16 real
  binary scan $bytes Wu v
  if {$v == 0} { return 0.0 }
  set sign [expr {($v >> 63) & 1}]
  set e    [expr {($v >> 56) & 0x7f}]
  set m    [expr {$v & 0x00ffffffffffffff}]
  set r [expr {double($m) / pow(2, 56) * pow(16, $e - 64)}]
  return [expr {$sign ? -$r : $r}]
}
proc gds_date {} {
  set t [clock seconds]
  set d [list]
  foreach f {%Y %m %d %H %M %S} { lappend d [scan [clock format $t -format $f] %d] }
  return [binary format S12 [concat $d $d]]
}

# Reads a GDS file: header bytes up to the first structure, the UNITS
# record and every structure as name -> {start end} (end exclusive)
proc gds_load {file} {
  set fh [open $file r]
  fconfigure $fh -translation binary
  set data [read $fh]
  close $fh
  set n [string length $data]
  set pos 0
  set first -1
  set units ""
  set structs [dict create]
  set start -1
  set name ""
  while {$pos + 4 <= $n} {
    binary scan $data @${pos}Sucu len type
    if {$len < 4} {
      if {$len == 0} { break }      ;# zero padding after ENDLIB
      error "$file: broken record at byte $pos"
    }
    switch -- $type {
      3 { set units [string range $data [expr {$pos + 4}] [expr {$pos + 19}]] }
      5 { set start $pos; if {$first < 0} { set first $pos } }
      6 { set name [string trimright [string range $data [expr {$pos + 4}] [expr {$pos + $len - 1}]] "\0"] }
      7 { dict set structs $name [list $start [expr {$pos + $len}]] }
      4 { break }
    }
    incr pos $len
  }
  if {$first < 0 || $units eq ""} { error "$file: no structure or no UNITS record" }
  return [dict create data $data header [string range $data 0 [expr {$first - 1}]] \
            units $units structs $structs]
}

# Bounding box (database units) of the shapes of one structure, following
# references (SREF, translation only: the seal ring PCell is placed R0)
proc gds_bbox {lib name} {
  lassign [dict get $lib structs $name] s e
  set data [dict get $lib data]
  set pos $s
  set el 0
  set sref ""
  set box {}
  set pts [list]
  while {$pos < $e} {
    binary scan $data @${pos}Sucu len type
    switch -- $type {
      8 - 9 - 45 { set el 1 }
      10 { set el 2 }
      18 { set sref [string trimright [string range $data [expr {$pos + 4}] [expr {$pos + $len - 1}]] "\0"] }
      11 - 12 - 17 { set el 0 }
      16 {
        binary scan [string range $data [expr {$pos + 4}] [expr {$pos + $len - 1}]] I* xy
        if {$el == 1} {
          foreach {x y} $xy { lappend pts $x $y }
        } elseif {$el == 2 && [dict exists $lib structs $sref]} {
          set sb [gds_bbox $lib $sref]
          if {$sb ne ""} {
            lassign $xy ox oy
            lassign $sb a b c d
            lappend pts [expr {$a + $ox}] [expr {$b + $oy}] [expr {$c + $ox}] [expr {$d + $oy}]
          }
        }
      }
    }
    incr pos $len
  }
  foreach {x y} $pts {
    if {$box eq ""} { set box [list $x $y $x $y]; continue }
    lassign $box x0 y0 x1 y1
    set box [list [expr {min($x0,$x)}] [expr {min($y0,$y)}] [expr {max($x1,$x)}] [expr {max($y1,$y)}]]
  }
  return $box
}

# ------------------------------------------------------------------------
# 1. Inputs: layout of Innovus, seal ring, die and logo box
# ------------------------------------------------------------------------
set main [gds_load $GDS]
set ring [gds_load $SEALRING_GDS]
if {![dict exists $main structs $DESIGN_TOP]} {
  error "$GDS has no top cell $DESIGN_TOP"
}
if {![dict exists $ring structs $SEALRING_CELL]} {
  error "$SEALRING_GDS has no cell $SEALRING_CELL"
}
# Compared as numbers: Virtuoso (strmout) and Innovus round the 8-byte
# reals differently in the last bit
foreach u [list [dict get $main units] [dict get $ring units]] {
  binary scan $u a8a8 a b
  lappend uval [gds_real8_decode $a] [gds_real8_decode $b]
}
lassign $uval mu0 mm0 ru0 rm0
if {abs($mu0 - $ru0) > 1e-9 * $mu0 || abs($mm0 - $rm0) > 1e-9 * $mm0} {
  error "$SEALRING_GDS has other GDS units than $GDS -- no scaling here"
}
binary scan [dict get $main units] a8a8 uu mu
set DBU [expr {round(1e-6 / [gds_real8_decode $mu])}]   ;# database units per um

set fh [open $GEOM r]
foreach line [split [read $fh] "\n"] {
  switch -- [lindex $line 0] {
    die  { set DIE  [lrange $line 1 4] }
    logo { set LOGO [lrange $line 1 4] }
  }
}
close $fh
if {![info exists DIE] || ![info exists LOGO]} {
  error "$GEOM: needs a 'die' and a 'logo' line (written by 02a_rv64_power.tcl)"
}

foreach n [list $TAPEOUT_TOP ${TAPEOUT_TOP}_LOGO] {
  if {[dict exists $main structs $n] || [dict exists $ring structs $n]} {
    error "cell name $n already exists in the input GDS -- set TAPEOUT_TOP"
  }
}

# ------------------------------------------------------------------------
# 2. Logo: pixel font, 5 x 7 per character. Square glyphs: no two pixels
#    touch only at a corner (checked below anyway)
# ------------------------------------------------------------------------
set FONT [dict create \
  A {##### #...# #...# ##### #...# #...# #...#} \
  B {####. #..#. #..#. ##### #...# #...# #####} \
  C {##### #.... #.... #.... #.... #.... #####} \
  D {####. #..## #...# #...# #...# #..## ####.} \
  E {##### #.... #.... ####. #.... #.... #####} \
  F {##### #.... #.... ####. #.... #.... #....} \
  G {##### #.... #.... #.### #...# #...# #####} \
  H {#...# #...# #...# ##### #...# #...# #...#} \
  I {##### ..#.. ..#.. ..#.. ..#.. ..#.. #####} \
  J {##### ...#. ...#. ...#. ...#. #..#. ####.} \
  K {#...# #..## #.##. ###.. #.##. #..## #...#} \
  L {#.... #.... #.... #.... #.... #.... #####} \
  M {##### #.#.# #.#.# #.#.# #...# #...# #...#} \
  N {#...# ##..# ###.# #.### #..## #...# #...#} \
  O {##### #...# #...# #...# #...# #...# #####} \
  P {##### #...# #...# ##### #.... #.... #....} \
  Q {##### #...# #...# #...# #.### #..## #####} \
  R {##### #...# #...# ##### #.##. #..## #...#} \
  S {##### #.... #.... ##### ....# ....# #####} \
  T {##### ..#.. ..#.. ..#.. ..#.. ..#.. ..#..} \
  U {#...# #...# #...# #...# #...# #...# #####} \
  V {#...# #...# #...# #...# ##.## .###. ..#..} \
  W {#...# #...# #...# #.#.# #.#.# #.#.# #####} \
  X {#...# ##.## .###. ..#.. .###. ##.## #...#} \
  Y {#...# ##.## .###. ..#.. ..#.. ..#.. ..#..} \
  Z {##### ...## ..##. .##.. ##... #.... #####} \
  0 {##### #...# #...# #...# #...# #...# #####} \
  1 {..#.. .##.. ..#.. ..#.. ..#.. ..#.. #####} \
  2 {##### ....# ....# ##### #.... #.... #####} \
  3 {##### ....# ....# .#### ....# ....# #####} \
  4 {#...# #...# #...# ##### ....# ....# ....#} \
  5 {##### #.... #.... ##### ....# ....# #####} \
  6 {##### #.... #.... ##### #...# #...# #####} \
  7 {##### ....# ....# ...## ...#. ...#. ...#.} \
  8 {##### #...# #...# ##### #...# #...# #####} \
  9 {##### #...# #...# ##### ....# ....# #####} \
  - {..... ..... ..... ##### ..... ..... .....} \
  . {..... ..... ..... ..... ..... .##.. .##..} \
  { } {..... ..... ..... ..... ..... ..... .....} \
]

# Character grid: 1 pixel between characters, 2 pixel rows between lines,
# every line centred
set lines [list]
foreach l $LOGO_TEXT { lappend lines [string toupper $l] }
set cols 0
foreach l $lines { set cols [expr {max($cols, 6 * [string length $l] - 1)}] }
set nl   [llength $lines]
set rows [expr {7 * $nl + 2 * ($nl - 1)}]
for {set r 0} {$r < $rows} {incr r} {
  for {set c 0} {$c < $cols} {incr c} { set px($r,$c) 0 }
}
set r0 0
foreach l $lines {
  set c0 [expr {($cols - (6 * [string length $l] - 1)) / 2}]
  foreach ch [split $l ""] {
    if {![dict exists $FONT $ch]} { error "LOGO_TEXT: no glyph for '$ch' (A-Z 0-9 - . space)" }
    set gr 0
    foreach row [dict get $FONT $ch] {
      set gc 0
      foreach p [split $row ""] {
        if {$p eq "#"} { set px([expr {$r0 + $gr}],[expr {$c0 + $gc}]) 1 }
        incr gc
      }
      incr gr
    }
    incr c0 6
  }
  incr r0 9
}

# Two pixels touching only at a corner are a DRC error (notch/width at the
# corner point): fill one of the two side pixels until no such pair is left
set changed 1
while {$changed} {
  set changed 0
  for {set r 0} {$r < $rows - 1} {incr r} {
    for {set c 0} {$c < $cols} {incr c} {
      set r1 [expr {$r + 1}]
      foreach dc {1 -1} {
        set c1 [expr {$c + $dc}]
        if {$c1 < 0 || $c1 >= $cols} { continue }
        if {$px($r,$c) && $px($r1,$c1) && !$px($r,$c1) && !$px($r1,$c)} {
          set px($r1,$c) 1
          set changed 1
        }
      }
    }
  }
}

set P  [expr {round($LOGO_PIXEL * $DBU)}]
set LW [expr {$cols * $P}]
set LH [expr {$rows * $P}]
lassign $LOGO lx0 ly0 lx1 ly1
set bw [expr {round(($lx1 - $lx0) * $DBU)}]
set bh [expr {round(($ly1 - $ly0) * $DBU)}]
if {$LW > $bw || $LH > $bh} {
  error "logo [expr {$LW / double($DBU)}] x [expr {$LH / double($DBU)}] um does not fit into the\
         logo box [expr {$lx1 - $lx0}] x [expr {$ly1 - $ly0}] um -- shorter LOGO_TEXT or smaller LOGO_PIXEL"
}
set LOX [expr {round($lx0 * $DBU) + ($bw - $LW) / 2}]
set LOY [expr {round($ly0 * $DBU) + ($bh - $LH) / 2}]

# Logo layer: the top metal drawing layer of the stream map
if {![info exists LOGO_GDS_LAYER]} {
  set fh [open $STREAM_MAP r]
  foreach line [split [read $fh] "\n"] {
    if {[llength $line] >= 4 && [lindex $line 0] eq $PG_LAYER_V &&
        "NET" in [split [lindex $line 1] ","]} {
      set LOGO_GDS_LAYER [lrange $line 2 3]
      break
    }
  }
  close $fh
  if {![info exists LOGO_GDS_LAYER]} {
    error "$STREAM_MAP: no NET line for $PG_LAYER_V -- set LOGO_GDS_LAYER {layer datatype}"
  }
}
lassign $LOGO_GDS_LAYER gl gd

# One rectangle per horizontal pixel run; runs of neighbouring rows touch
# and merge into one shape
set logo ""
set nrect 0
for {set r 0} {$r < $rows} {incr r} {
  set y0 [expr {($rows - 1 - $r) * $P}]
  set y1 [expr {$y0 + $P}]
  set c 0
  while {$c < $cols} {
    if {!$px($r,$c)} { incr c; continue }
    set cs $c
    while {$c < $cols && $px($r,$c)} { incr c }
    set x0 [expr {$cs * $P}]
    set x1 [expr {$c * $P}]
    append logo [gds_rec 0x08 0x00]
    append logo [gds_rec 0x0D 0x02 [binary format S $gl]]
    append logo [gds_rec 0x0E 0x02 [binary format S $gd]]
    append logo [gds_rec 0x10 0x03 [binary format I10 \
      [list $x0 $y0 $x1 $y0 $x1 $y1 $x0 $y1 $x0 $y0]]]
    append logo [gds_rec 0x11 0x00]
    incr nrect
  }
}

# ------------------------------------------------------------------------
# 3. Write the tape-out GDS
# ------------------------------------------------------------------------
proc sref {name x y} {
  return "[gds_rec 0x0A 0x00][gds_rec 0x12 0x06 [gds_str $name]][gds_rec 0x10 0x03 [binary format I2 [list $x $y]]][gds_rec 0x11 0x00]"
}

lassign $SEALRING_ORIGIN sox soy
set SRX [expr {round($sox * $DBU)}]
set SRY [expr {round($soy * $DBU)}]

set out [open $TAPEOUT_TOP.gds w]
fconfigure $out -translation binary
puts -nonewline $out [dict get $main header]
set mdata [dict get $main data]
dict for {n se} [dict get $main structs] {
  lassign $se s e
  puts -nonewline $out [string range $mdata $s [expr {$e - 1}]]
}
# Cells of the seal ring library; a name that is also in the Innovus GDS
# must be the same cell
set rdata [dict get $ring data]
set nring 0
dict for {n se} [dict get $ring structs] {
  lassign $se s e
  set body [string range $rdata $s [expr {$e - 1}]]
  if {[dict exists $main structs $n]} {
    lassign [dict get $main structs $n] ms me
    # skip BGNSTR (28 bytes with its dates) when comparing
    if {[string range $body 28 end] ne [string range $mdata [expr {$ms + 28}] [expr {$me - 1}]]} {
      error "cell $n is in $GDS and in $SEALRING_GDS with different content"
    }
    continue
  }
  puts -nonewline $out $body
  incr nring
}
puts -nonewline $out "[gds_rec 0x05 0x02 [gds_date]][gds_rec 0x06 0x06 [gds_str ${TAPEOUT_TOP}_LOGO]]$logo[gds_rec 0x07 0x00]"
puts -nonewline $out "[gds_rec 0x05 0x02 [gds_date]][gds_rec 0x06 0x06 [gds_str $TAPEOUT_TOP]]"
puts -nonewline $out [sref $DESIGN_TOP 0 0]
puts -nonewline $out [sref $SEALRING_CELL $SRX $SRY]
puts -nonewline $out [sref ${TAPEOUT_TOP}_LOGO $LOX $LOY]
puts -nonewline $out "[gds_rec 0x07 0x00][gds_rec 0x04 0x00]"
close $out

# ------------------------------------------------------------------------
# 4. Checks and reports
# ------------------------------------------------------------------------
set DIE_DBU [list]
foreach v $DIE { lappend DIE_DBU [expr {round($v * $DBU)}] }
lassign $DIE_DBU dx0 dy0 dx1 dy1
set rb [gds_bbox $ring $SEALRING_CELL]
set ringOk "not checked (no shapes in $SEALRING_CELL)"
set RC 0
if {$rb ne ""} {
  lassign $rb rx0 ry0 rx1 ry1
  set rx0 [expr {$rx0 + $SRX}]; set rx1 [expr {$rx1 + $SRX}]
  set ry0 [expr {$ry0 + $SRY}]; set ry1 [expr {$ry1 + $SRY}]
  if {$rx0 <= $dx0 && $ry0 <= $dy0 && $rx1 >= $dx1 && $ry1 >= $dy1} {
    set ringOk "encloses the die"
  } else {
    set ringOk "DOES NOT enclose the die -- check SEALRING_ORIGIN"
    set RC 1
  }
}
proc um {v} { return [format %.3f [expr {$v / double($::DBU)}]] }

set fd [open tapeout.rpt w]
puts $fd "top cell      $TAPEOUT_TOP"
puts $fd "units         $DBU database units per um"
puts $fd "die           [um $dx0] [um $dy0] [um $dx1] [um $dy1] um ($DESIGN_TOP at 0 0)"
puts $fd "seal ring     $SEALRING_CELL at [um $SRX] [um $SRY] um, $nring cell(s) added, $SEALRING_SOURCE"
if {$rb ne ""} {
  puts $fd "seal ring box [um $rx0] [um $ry0] [um $rx1] [um $ry1] um: $ringOk"
  puts $fd "chip size     [um [expr {$rx1 - $rx0}]] x [um [expr {$ry1 - $ry0}]] um (with seal ring)"
} else {
  puts $fd "seal ring box $ringOk"
}
puts $fd "logo          [join $lines { / }], pixel $LOGO_PIXEL um, layer $gl/$gd"
puts $fd "logo box      [um $LOX] [um $LOY] [um [expr {$LOX + $LW}]] [um [expr {$LOY + $LH}]] um, $nrect rectangle(s)"
close $fd

# Pad list for the bond plan: side by the nearest die edge, counter-
# clockwise from the lower left corner like the pin plan of the spec
set pads [list]
set fh [open $LABELS r]
foreach line [split [read $fh] "\n"] {
  if {[llength $line] != 3} { continue }
  lassign $line name x y
  lassign $DIE x0 y0 x1 y1
  set d [dict create bottom [expr {$y - $y0}] right [expr {$x1 - $x}] \
                     top [expr {$y1 - $y}] left [expr {$x - $x0}]]
  set side [lindex [lsort -real -stride 2 -index 1 $d] 0]
  switch -- $side {
    bottom { set k [list 0 $x] }
    right  { set k [list 1 $y] }
    top    { set k [list 2 [expr {-$x}]] }
    left   { set k [list 3 [expr {-$y}]] }
  }
  lappend pads [list {*}$k $side $name $x $y]
}
close $fh
set pads [lsort -real -index 1 $pads]
set pads [lsort -integer -index 0 $pads]
set fd [open ${DESIGN_TOP}_pins.txt w]
puts $fd "# pad list of $TAPEOUT_TOP: coordinates = pad cell centre in um,"
puts $fd "# origin = lower left die corner (seal ring outside), counter-clockwise"
puts $fd "# pad side   net   x   y"
set i 0
foreach p $pads {
  lassign $p - - side name x y
  puts $fd [format "%3d %-6s %-10s %9.3f %9.3f" [incr i] $side $name $x $y]
}
close $fd

puts "08_rv64_tapeout: $TAPEOUT_TOP.gds, seal ring $ringOk, logo [join $lines { / }], $i pads"
exit $RC
