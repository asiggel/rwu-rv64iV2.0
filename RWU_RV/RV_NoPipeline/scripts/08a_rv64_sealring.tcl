#===============================================================================
# 08a_rv64_sealring.tcl
#
# Seal ring (peripheral ring) of cc_chip_top as a GDS cell, drawn from a
# cross-section in $XFAB_PATHS. Used when the PDK seal ring PCell is not
# available as GDS: 08_rv64_tapeout.tcl sources this file and calls
# sealring_write when SEALRING_SPEC is set and SEALRING_GDS is not.
#
# Standalone (tclsh), e.g. to check the ring alone with the ChipPeriphery
# deck:
#   tclsh 08a_rv64_sealring.tcl <x0> <y0> <x1> <y1> <out.gds> <cell>
#     x0..y1 = die box in um (cc_chip_top: 0 0 2600 2600)
#
# SEALRING_SPEC (local $XFAB_PATHS, NDA: layers and rule values of the
# PDK): list of {layer datatype d0 d1 ?n space?}
#   d0, d1   distance outward from the die edge in um: the band d0..d1
#            becomes a closed rectangular ring around the die
#   n space  n parallel rings of width d1-d0, space um apart (via and
#            contact rings), default 1
#   d0 = box a solid rectangle = die grown by d1 (chip definition layer)
# The cell origin is the die origin: the ring lies at negative
# coordinates on the left/bottom side, SEALRING_ORIGIN = 0 0.
# Rings are four rectangles each; the corners overlap, DRC merges them.
#===============================================================================

proc sr_rec {type dtype {data ""}} {
  return [binary format SccA* [expr {4 + [string length $data]}] $type $dtype $data]
}
proc sr_str {s} { if {[string length $s] % 2} { append s "\0" }; return $s }
# GDSII excess-64 base-16 real
proc sr_real8 {v} {
  if {$v == 0} { return [binary format W 0] }
  set e 64
  while {$v >= 1.0}    { set v [expr {$v / 16.0}]; incr e }
  while {$v < 1.0/16}  { set v [expr {$v * 16.0}]; incr e -1 }
  set m [expr {wide(round($v * pow(2, 56)))}]
  return [binary format W [expr {($e << 56) | $m}]]
}
proc sr_box {gl gd x0 y0 x1 y1} {
  return "[sr_rec 0x08 0x00][sr_rec 0x0D 0x02 [binary format S $gl]][sr_rec 0x0E 0x02 [binary format S $gd]][sr_rec 0x10 0x03 [binary format I10 [list $x0 $y0 $x1 $y0 $x1 $y1 $x0 $y1 $x0 $y0]]][sr_rec 0x11 0x00]"
}

# die = {x0 y0 x1 y1} in um, dbu = database units per um.
# Returns the number of rectangles written.
proc sealring_write {file cell die dbu spec} {
  lassign $die x0 y0 x1 y1
  foreach v {x0 y0 x1 y1} { set $v [expr {round([set $v] * $dbu)}] }
  set body ""
  set nrect 0
  foreach e $spec {
    if {[llength $e] < 4} { error "SEALRING_SPEC entry '$e': needs layer datatype d0 d1" }
    lassign $e gl gd d0 d1 n sp
    if {$n eq ""} { set n 1; set sp 0 }
    if {$d0 eq "box"} {
      set g [expr {round($d1 * $dbu)}]
      append body [sr_box $gl $gd [expr {$x0 - $g}] [expr {$y0 - $g}] [expr {$x1 + $g}] [expr {$y1 + $g}]]
      incr nrect
      continue
    }
    if {$d1 <= $d0} { error "SEALRING_SPEC entry '$e': d1 must be larger than d0" }
    for {set k 0} {$k < $n} {incr k} {
      set off [expr {$k * ($d1 - $d0 + $sp)}]
      set a [expr {round(($d0 + $off) * $dbu)}]   ;# inner edge
      set b [expr {round(($d1 + $off) * $dbu)}]   ;# outer edge
      # bottom, top: full width; left, right: between them
      append body [sr_box $gl $gd [expr {$x0 - $b}] [expr {$y0 - $b}] [expr {$x1 + $b}] [expr {$y0 - $a}]]
      append body [sr_box $gl $gd [expr {$x0 - $b}] [expr {$y1 + $a}] [expr {$x1 + $b}] [expr {$y1 + $b}]]
      append body [sr_box $gl $gd [expr {$x0 - $b}] [expr {$y0 - $a}] [expr {$x0 - $a}] [expr {$y1 + $a}]]
      append body [sr_box $gl $gd [expr {$x1 + $a}] [expr {$y0 - $a}] [expr {$x1 + $b}] [expr {$y1 + $a}]]
      incr nrect 4
    }
  }
  set t [clock seconds]
  set d [list]
  foreach f {%Y %m %d %H %M %S} { lappend d [scan [clock format $t -format $f] %d] }
  set date [binary format S12 [concat $d $d]]
  set fh [open $file w]
  fconfigure $fh -translation binary
  puts -nonewline $fh [sr_rec 0x00 0x02 [binary format S 600]]
  puts -nonewline $fh [sr_rec 0x01 0x02 $date]
  puts -nonewline $fh [sr_rec 0x02 0x06 [sr_str SEALRING]]
  puts -nonewline $fh [sr_rec 0x03 0x05 "[sr_real8 [expr {1.0 / $dbu}]][sr_real8 [expr {1e-6 / $dbu}]]"]
  puts -nonewline $fh "[sr_rec 0x05 0x02 $date][sr_rec 0x06 0x06 [sr_str $cell]]$body[sr_rec 0x07 0x00]"
  puts -nonewline $fh [sr_rec 0x04 0x00]
  close $fh
  return $nrect
}

if {[info exists argv0] && [file tail $argv0] eq [file tail [info script]]} {
  if {$argc != 6} {
    puts stderr "usage: tclsh 08a_rv64_sealring.tcl <x0> <y0> <x1> <y1> <out.gds> <cell>"
    exit 2
  }
  if {![info exists ::env(XFAB_PATHS)] || ![file readable $::env(XFAB_PATHS)]} {
    puts stderr "XFAB_PATHS must point to the local X-FAB path file"
    exit 2
  }
  source $::env(XFAB_PATHS)
  if {![info exists SEALRING_SPEC]} {
    puts stderr "\$XFAB_PATHS does not set SEALRING_SPEC (see xh018_paths_template.tcl)"
    exit 2
  }
  if {![info exists GDS_UNIT]} { set GDS_UNIT 1000 }
  set n [sealring_write [lindex $argv 4] [lindex $argv 5] [lrange $argv 0 3] $GDS_UNIT $SEALRING_SPEC]
  puts "08a_rv64_sealring: [lindex $argv 4], cell [lindex $argv 5], $n rectangles"
}
