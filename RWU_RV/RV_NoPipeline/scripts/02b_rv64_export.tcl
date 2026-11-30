#===============================================================================
# 02b_rv64_export.tcl
#
# Innovus: write the routed design for sign-off. Sourced at the end of
# 02d_rv64_postroute.tcl (final layout); scripts/quantus/quantus_rcx.sh also
# runs it on its own on an existing cc_chip_top_final.db (read_db first).
#
#   cc_chip_top_routed.v    netlist without physical-only cells (fillers,
#                           corners), with the CTS buffers: Tempus and the
#                           post-route gate-level simulation
#   cc_chip_top_routed.def  floorplan, netlist and routing: Quantus extracts
#                           the parasitics from it
#   cc_chip_top_lvs.v       netlist for LVS: with supply ports and the
#                           physical-only cells (fillers, corners, taps), so
#                           that it matches the layout device by device
#===============================================================================

set DESIGN_TOP cc_chip_top

# Legacy UI (Innovus 26.10): saveNetlist / defOut; write_netlist and
# write_def do not exist there.
saveNetlist ${DESIGN_TOP}_routed.v
defOut -floorplan -netlist -routing ${DESIGN_TOP}_routed.def
saveNetlist ${DESIGN_TOP}_lvs.v -includePowerGround -includePhysicalInst
