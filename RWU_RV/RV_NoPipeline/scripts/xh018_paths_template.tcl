#===============================================================================
# xh018_paths_template.tcl
#
# Template for the local X-FAB XH018 path file. The real file holds X-FAB
# file names and directory structure, which are covered by the X-FAB NDA:
# keep it OUTSIDE this repository and point $XFAB_PATHS at it, e.g.
#
#   setenv XFAB_PATHS /path/to/X-FAB/xh018_paths.tcl     (csh)
#   export XFAB_PATHS=/path/to/X-FAB/xh018_paths.tcl     (bash)
#
# The scripts in scripts/ only use the variables below.
#
# Process variant for Variant A: 4 metal layers (MET1..MET3 + top metal),
# module LPMOS -- must match the SPRAM macros.
# Corners (common to standard cells, I/O cells and SPRAM macros):
#   slow 1.62 V / 125 C (setup), typ 1.80 V / 25 C, fast 1.98 V / -40 C (hold)
#===============================================================================

# Liberty files per corner: standard cells, I/O cells, I-Mem macro, D-Mem macro
set LIBS_SLOW [list <std_slow.lib> <io_slow.lib> <imem_slow.lib> <dmem_slow.lib>]
set LIBS_TYP  [list <std_typ.lib>  <io_typ.lib>  <imem_typ.lib>  <dmem_typ.lib>]
set LIBS_FAST [list <std_fast.lib> <io_fast.lib> <imem_fast.lib> <dmem_fast.lib>]

# LEF: technology LEF first (4-metal stack, HD site), then cells and macros
set LEF_FILES [list <tech.lef> <std_cells.lef> <io_cells.lef> <imem.lef> <dmem.lef>]

# RC: capacitance tables and QRC tech files (max / typ / min)
set CAPTBL_MAX <max.capTbl>
set CAPTBL_TYP <typ.capTbl>
set CAPTBL_MIN <min.capTbl>
set QRC_MAX    <QRC-Max/qrcTechFile>
set QRC_TYP    <QRC-Typ/qrcTechFile>
set QRC_MIN    <QRC-Min/qrcTechFile>
# Standalone Quantus (03a_rv64_quantus.tcl) only: pairs "LEF layer" "QRC
# layer" when the names in the technology LEF and the qrcTechFile differ;
# empty when they match (Innovus maps them itself)
set QRC_LAYERMAP [list]

# SPRAM macro cell names (I-Mem 8192x32, D-Mem 1024x64 with bit write mask)
set IMEM_MACRO <imem_macro_name>
set DMEM_MACRO <dmem_macro_name>

# IO_CELLS_3V cell names for the pad ring (cc_pad_*, cc_chip_top)
set PAD_IN    <cmos_input_cell>          ;# pins PAD Y PI PO
set PAD_IN_ST <schmitt_input_cell>       ;# pins PAD Y PI PO
set PAD_OUT   <tristate_output_cell>     ;# pins A EN PAD, EN active low
set PAD_BIDIR <bidirectional_cell>       ;# pins A EN PAD Y PI PO, EN active low
# Supply pads, X-FAB "minimum supply pads" option (TECH-06): three nets
set PAD_VDD   <core_supply_pad>          ;# 1.8 V, feeds the VDD rail + core
set PAD_GND   <common_ground_pad>        ;# joins IO, pre-driver and core ground
set PAD_VDDO  <io_supply_pad>            ;# 3.3 V, IO driver + pre-driver rails

# D_CELLS_HD clock cells for cc_clk_mux2 / cc_clk_gate (ip_clkcells), with
# their pin names: the RTL instantiates them by these names
set CLKMUX     <clock_mux2_cell>            ;# 2:1 clock multiplexer
set CLKMUX_I0  <pin_input_sel0>
set CLKMUX_I1  <pin_input_sel1>
set CLKMUX_S   <pin_select>
set CLKMUX_Q   <pin_output>
set ICG        <integrated_clock_gate_cell> ;# latch + AND, enable + test enable
set ICG_CK     <pin_clock>
set ICG_E      <pin_enable>
set ICG_TE     <pin_test_enable>
set ICG_Q      <pin_gated_clock>

# Physical-only cells and the standard-cell site for Innovus
# (02_rv64_floorplan_pnr.tcl, fillers after routing)
set CORE_SITE   <std_cell_site>              ;# row site of the HD standard cells
set PAD_CORNER  <io_corner_cell>
set PAD_FILLERS [list <io_filler_widest> ... <io_filler_narrowest>]  ;# widest first
set CORE_FILLERS [list <core_filler_widest> ... <core_filler_narrowest>] ;# D_CELLS_HD fillers, widest first
set ANTENNA_CELL <antenna_diode_cell>         ;# D_CELLS_HD antenna diode (router inserts it)
set FILL_LAYERS  [list <metal1> <metal2> <metal3> <top_metal>] ;# layers with density rules

# Power grid (02a_rv64_power.tcl). Supply pin names of ALL cells per net
# VDD / GND / VDDO: standard cells, IO cells (all their ground rails go to
# GND), supply pad bond pins, SPRAM macros
set PG_PINS_VDD  [list <std_power_pin> <io_core_power_pin> <sram_power_pin>]
set PG_PINS_GND  [list <std_ground_pin> <io_ground_pins...> <sram_ground_pin>]
set PG_PINS_VDDO [list <io_io_power_pins...>]
set PG_LAYER_H   <metal_for_horizontal_ring>  ;# e.g. the third metal
set PG_LAYER_V   <top_metal>                  ;# vertical ring sides + stripes
# Well taps / end caps: only if the library needs them, otherwise empty
set WELLTAP_CELL     ""
set WELLTAP_INTERVAL 50.0                     ;# um, from the design rules
set ENDCAP_CELL      ""

# Merged GDS (02c_rv64_gds.tcl): Innovus stream layer map of the PDK and
# the GDS of standard cells, IO cells, I-Mem macro, D-Mem macro
set STREAM_MAP <innovus_stream_out.map>
set GDS_FILES  [list <D_CELLS_HD.gds> <IO_CELLS_3V.gds> <imem.gds> <dmem.gds>]
set GDS_UNIT   1000                           ;# database units per um
set LABEL_LAYER <top_metal>                   ;# pad labels for LVS (02c)
set PAD_PIN     PAD                           ;# bond pin of the IO cells

# Tape-out GDS (08_rv64_tapeout.tcl, scripts/tapeout/tapeout.sh): seal ring
# cell of the PDK, placed around the 2600 um die, and the name of the new
# top cell. SEALRING_ORIGIN = where the origin of the seal ring cell goes in
# die coordinates (um); the ring must lie outside the die.
set SEALRING_GDS    <sealring.gds>
set SEALRING_CELL   <sealring_cell>
set SEALRING_ORIGIN [list <x> <y>]            ;# e.g. minus the ring width
# OR, when the PDK has the seal ring only as PCell (no GDS): leave
# SEALRING_GDS unset and give the cross-section; 08a_rv64_sealring.tcl
# draws it (cell default <TAPEOUT_TOP>_SEAL, origin default 0 0). One entry
# per band {layer datatype d0 d1 ?n space?}, d = um outward from the die
# edge, n parallel rings `space` apart; d0 = box: solid rectangle grown by
# d1 (chip definition layer). Values from the seal ring rules of the PDK.
# set SEALRING_SPEC [list {<layer> <dt> box <w>} {<layer> <dt> <d0> <d1>} \
#                         {<layer> <dt> <d0> <d1> 2 <space>} ...]
# Seal ring rule deck (Pegasus), run by tapeout.sh on the tape-out GDS:
# set SEALRING_DRC  <ChipPeriphery_DRC.rul>
# Preferred: the seal ring PCell of the PDK add-on, placed by Virtuoso in
# batch (tapeout/sealring_pcell.sh); takes precedence over both above.
# set SEALRING_PCELL [list <pcell_library> <pcell_cell>]
# set XKIT_TECH      <technology>               ;# xkit -t
# set XKIT_MODULE    <module_code>              ;# xkit -m (metal stack)
# set XKIT_ADDON     <addon_name>               ;# xkit --addon
#
# Latch-up guard ring between IO and core (02e_rv64_guardring.tcl, under the
# MET1 guard ring of 02a): per net a list of {<layer> <dt> <inset>} (ring =
# MET1 band shrunk by inset) and {<layer> <dt> contacts <size> <space>
# <margin>} (square contact arrays). Without GUARD_SPEC the GDS keeps only the MET1 rings.
# set GUARD_SPEC [dict create \
#   VDD { {<well> <dt> <inset>} {<diff> <dt> <inset>} {<nimp> <dt> <inset>} \
#         {<cont> <dt> contacts <size> <space> <margin>} } \
#   GND { {<diff> <dt> <inset>} {<pimp> <dt> <inset>} \
#         {<cont> <dt> contacts <size> <space> <margin>} } ]
# Guideline values the guard ring is checked against in 02a (um):
# set GUARD_CHECK [list <min_width> <max_core_dist> <max_io_dist> <min_gap>]
# Optional (defaults in 08_rv64_tapeout.tcl):
# set TAPEOUT_TOP    cc_chip_top_tapeout      ;# top cell name X-FAB gets
# set LOGO_TEXT      [list "RWU" "RV64I" "2026"]  ;# A-Z 0-9 - . space
# set LOGO_PIXEL     4.0                      ;# um, >= top metal min width/space
# set LOGO_GDS_LAYER [list <layer> <datatype>] ;# default: NET line of PG_LAYER_V in STREAM_MAP

# Physical verification (05_rv64_pv.tcl, scripts/pv/pv.sh): rule decks of
# the PDK for ONE tool, their #DEFINE switches (metal stack, options), the
# CDL netlists of the cells for LVS
set PV_TOOL     pegasus                       ;# pegasus | calibre
set DRC_RULES   [list <drc_rule_deck>]         ;# one run each (antenna in the main deck)
set LVS_RULES   <lvs_rule_deck>               ;# LVS incl. ERC checks
set PV_SWITCHES [list]                        ;# e.g. metal-stack switch
# No CDL for the SRAM macros (XIP): LVS treats them as black boxes, their
# pins come from the LEF (xip_phantom.gds, see 05_rv64_pv.tcl)
set CDL_FILES   [list <D_CELLS_HD.cdl> <IO_CELLS_3V.cdl>]
# Library cells Pegasus cannot extract with the PVS LVS deck ("Malformed
# device ... too many pins" in build_pv/lvs.rep): compared by pins only
set LVS_BOX_CELLS [list <cell> ...]

# Verilog simulation models for the gate-level simulation (scripts/gatesim):
# standard cells, I/O cells, I-Mem macro, D-Mem macro. Plain file paths, no
# Tcl expressions: gatesim.sh also reads this file without tclsh.
set VLOG_MODELS  [list <D_CELLS_HD.v> <IO_CELLS_3V.v> <imem_macro.v> <dmem_macro.v>]
# Defines the cell models need (e.g. functional model, no notifier); may be empty
set VLOG_DEFINES [list]
