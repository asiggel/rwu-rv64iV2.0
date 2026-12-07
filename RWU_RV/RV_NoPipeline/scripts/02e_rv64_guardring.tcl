#===============================================================================
# 02e_rv64_guardring.tcl
#
# Latch-up guard ring between the IO ring and the core of cc_chip_top: the
# layers Innovus cannot draw (well, diffusion, implant, contacts) under the
# two MET1 guard rings of 02a_rv64_power.tcl. Runs in tclsh after the GDS
# stage of the post-route step (scripts/innovus/innovus_post.sh):
#
#   tclsh 02e_rv64_guardring.tcl <cc_chip_top.gds> <cc_chip_top_tapeout_geom.txt>
#
# Adds the cell cc_chip_top_GUARD (at 0,0) to cc_chip_top in the GDS, in
# place; the GDS without it is kept as cc_chip_top_noguard.gds. DRC and LVS
# (pv.sh) and the tape-out GDS then contain the guard ring.
#
# Geometry: 02a writes the MET1 rings as drawn by Innovus (they follow the
# rows, not core_bbox) into the geom file, in um:
#   guard VDD <x0 y0 x1 y1> <w>   outer box and width (N+ in N-well)
#   guard GND <x0 y0 x1 y1> <w>   (P+ on the substrate)
# GUARD_SPEC (local $XFAB_PATHS, NDA: layers and rule values): per net a
# list of
#   {layer datatype inset}          closed ring = MET1 band shrunk by inset
#                                   on both edges (negative: grown)
#   {layer datatype contacts size space margin}
#                                   square contacts, size x size, space
#                                   apart, margin from both band edges
# The process allows contact stripes only in special devices: one contact
# cell, placed as array (AREF) per side; the bottom/top arrays run over the
# full ring width, the left/right ones between them.
#===============================================================================

set DESIGN_TOP cc_chip_top
set GUARD_CELL ${DESIGN_TOP}_GUARD

if {$argc != 2} {
  puts stderr "usage: tclsh 02e_rv64_guardring.tcl <gds> <tapeout_geom.txt>"
  exit 2
}
lassign $argv GDS GEOM
if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
  puts stderr "XFAB_PATHS must point to the local X-FAB path file"
  exit 2
}
source $::env(XFAB_PATHS)
# GDS record helpers sr_rec, sr_str, sr_box
source [file join [file dirname [file normalize [info script]]] 08a_rv64_sealring.tcl]

if {![info exists GUARD_SPEC]} {
  puts "02e_rv64_guardring: no GUARD_SPEC in \$XFAB_PATHS -- GDS unchanged"
  exit 0
}
set fh [open $GEOM r]
set bands [dict create]
foreach line [split [read $fh] "\n"] {
  if {[lindex $line 0] eq "guard"} { dict set bands [lindex $line 1] [lrange $line 2 6] }
}
close $fh
if {[dict size $bands] == 0} {
  puts "02e_rv64_guardring: no guard ring in $GEOM (GUARD_RING 0 in 02a) -- GDS unchanged"
  exit 0
}

# ------------------------------------------------------------------------
# Read the GDS: header, structures, UNITS
# ------------------------------------------------------------------------
set fh [open $GDS r]
fconfigure $fh -translation binary
set data [read $fh]
close $fh
set n [string length $data]
set pos 0; set first -1; set units ""; set name ""; set start -1
set structs [list]
while {$pos + 4 <= $n} {
  binary scan $data @${pos}Sucu len type
  if {$len < 4} { break }
  switch -- $type {
    3 { set units [string range $data [expr {$pos + 4}] [expr {$pos + 19}]] }
    5 { set start $pos; if {$first < 0} { set first $pos } }
    6 { set name [string trimright [string range $data [expr {$pos + 4}] [expr {$pos + $len - 1}]] "\0"] }
    7 { lappend structs $name $start [expr {$pos + $len}] }
    4 { break }
  }
  incr pos $len
}
if {$first < 0 || $units eq ""} { error "$GDS: no structure or no UNITS record" }
# structs holds triples {name start end}, not a dict
set structNames [lmap {sn s e} $structs {set sn}]
if {$GUARD_CELL in $structNames} {
  error "$GDS already holds $GUARD_CELL -- run on the GDS of 02c only"
}
if {$DESIGN_TOP ni $structNames} { error "$GDS has no cell $DESIGN_TOP" }
binary scan $units a8a8 - mu
binary scan $mu Wu v
set e [expr {($v >> 56) & 0x7f}]
set m [expr {$v & 0x00ffffffffffffff}]
set DBU [expr {round(1e-6 / (double($m) / pow(2, 56) * pow(16, $e - 64)))}]
set t [clock seconds]
set dl [list]
foreach f {%Y %m %d %H %M %S} { lappend dl [scan [clock format $t -format $f] %d] }
set date [binary format S12 [concat $dl $dl]]

# ------------------------------------------------------------------------
# Guard ring shapes (database units)
# ------------------------------------------------------------------------
proc dbu {v} { return [expr {round($v * $::DBU)}] }
# Closed ring between the outer box o (x0 y0 x1 y1) and the box shrunk by w
proc ring {gl gd o w} {
  lassign $o X0 Y0 X1 Y1
  set r ""
  append r [sr_box $gl $gd $X0 $Y0 $X1 [expr {$Y0 + $w}]]
  append r [sr_box $gl $gd $X0 [expr {$Y1 - $w}] $X1 $Y1]
  append r [sr_box $gl $gd $X0 [expr {$Y0 + $w}] [expr {$X0 + $w}] [expr {$Y1 - $w}]]
  append r [sr_box $gl $gd [expr {$X1 - $w}] [expr {$Y0 + $w}] $X1 [expr {$Y1 - $w}]]
  return $r
}
# AREF of cell c: n x m contacts of pitch p filling box x0 y0 x1 y1 (size s)
proc aref {c p s x0 y0 x1 y1} {
  set nx [expr {($x1 - $x0 - $s) / $p + 1}]
  set ny [expr {($y1 - $y0 - $s) / $p + 1}]
  if {$nx < 1 || $ny < 1} { return [list "" 0] }
  if {$nx > 32767 || $ny > 32767} { error "contact array $nx x $ny too large for one AREF" }
  set xy [list $x0 $y0 [expr {$x0 + $nx * $p}] $y0 $x0 [expr {$y0 + $ny * $p}]]
  set rec "[sr_rec 0x0B 0x00][sr_rec 0x12 0x06 [sr_str $c]][sr_rec 0x13 0x02 [binary format S2 [list $nx $ny]]]"
  append rec "[sr_rec 0x10 0x03 [binary format I6 $xy]][sr_rec 0x11 0x00]"
  return [list $rec [expr {$nx * $ny}]]
}

set body ""
set cells ""
set report [list]
dict for {net band} $bands {
  if {![dict exists $GUARD_SPEC $net]} { error "GUARD_SPEC has no entry for net $net" }
  lassign $band bx0 by0 bx1 by1 bw
  set O [list [dbu $bx0] [dbu $by0] [dbu $bx1] [dbu $by1]]
  set W [dbu $bw]
  set nct 0
  foreach e [dict get $GUARD_SPEC $net] {
    lassign $e gl gd kind sz sp mg
    if {$kind eq "contacts"} {
      set S [dbu $sz]; set P [expr {$S + [dbu $sp]}]; set M [dbu $mg]
      set c ${GUARD_CELL}_CT$gl$gd
      if {[string first $c $cells] < 0} {
        append cells "[sr_rec 0x05 0x02 $date][sr_rec 0x06 0x06 [sr_str $c]][sr_box $gl $gd 0 0 $S $S][sr_rec 0x07 0x00]"
      }
      lassign $O X0 Y0 X1 Y1
      # contact rows of the band: inner edge at W - M from the outer edge
      set I [expr {$W - $M}]
      set boxes [list \
        [list [expr {$X0 + $M}] [expr {$Y0 + $M}] [expr {$X1 - $M}] [expr {$Y0 + $I}]] \
        [list [expr {$X0 + $M}] [expr {$Y1 - $I}] [expr {$X1 - $M}] [expr {$Y1 - $M}]] \
        [list [expr {$X0 + $M}] [expr {$Y0 + $I + $P - $S}] [expr {$X0 + $I}] [expr {$Y1 - $I - $P + $S}]] \
        [list [expr {$X1 - $I}] [expr {$Y0 + $I + $P - $S}] [expr {$X1 - $M}] [expr {$Y1 - $I - $P + $S}]]]
      foreach b $boxes {
        lassign [aref $c $P $S {*}$b] rec k
        append body $rec; incr nct $k
      }
    } else {
      set d [dbu $kind]
      lassign $O X0 Y0 X1 Y1
      set o [list [expr {$X0 + $d}] [expr {$Y0 + $d}] [expr {$X1 - $d}] [expr {$Y1 - $d}]]
      if {$W - 2*$d <= 0} { error "GUARD_SPEC $net: inset $kind leaves no ring of the $bw um band" }
      append body [ring $gl $gd $o [expr {$W - 2*$d}]]
    }
  }
  lappend report "$net $bx0 $by0 $bx1 $by1 (${bw} um), $nct contact(s)"
}

# ------------------------------------------------------------------------
# Write: cc_chip_top gets an SREF to the guard cell; the old GDS is kept
# ------------------------------------------------------------------------
set sref "[sr_rec 0x0A 0x00][sr_rec 0x12 0x06 [sr_str $GUARD_CELL]][sr_rec 0x10 0x03 [binary format I2 {0 0}]][sr_rec 0x11 0x00]"

set out "[string range $data 0 [expr {$first - 1}]]"
foreach {sn s e} $structs {
  set str [string range $data $s [expr {$e - 1}]]
  if {$sn eq $DESIGN_TOP} {
    # ENDSTR is the last record (4 bytes)
    set str "[string range $str 0 end-4]$sref[string range $str end-3 end]"
  }
  append out $str
}
append out "$cells[sr_rec 0x05 0x02 $date][sr_rec 0x06 0x06 [sr_str $GUARD_CELL]]$body[sr_rec 0x07 0x00]"
append out [sr_rec 0x04 0x00]

set keep [file join [file dirname $GDS] ${DESIGN_TOP}_noguard.gds]
file rename -force $GDS $keep
set fh [open $GDS w]
fconfigure $fh -translation binary
puts -nonewline $fh $out
close $fh
puts "02e_rv64_guardring: $GUARD_CELL added to $DESIGN_TOP in [file tail $GDS]\
      ([file tail $keep] = without); [join $report {; }]"
