cmake_minimum_required(VERSION 3.20)
project(ip_jtag_sim LANGUAGES NONE)

# cmake -S . -B build [-DSIMULATOR=verilator]; cmake --build build --target simulate
set(SIMULATOR "xsim" CACHE STRING "xsim or verilator")
set(XELAB_COV "" CACHE STRING "extra xelab options (code coverage from run_blocktests.cmake)")
separate_arguments(XELAB_COV_LIST UNIX_COMMAND "${XELAB_COV}")
set(TB_TOP cc_jtag_tb)
set(PROJECT_ROOT ${CMAKE_CURRENT_SOURCE_DIR})

set(SOURCES_SV
    ${PROJECT_ROOT}/src/as_pack.sv
    ${PROJECT_ROOT}/src/tap_fsm.sv
    ${PROJECT_ROOT}/src/ir_cell.sv
    ${PROJECT_ROOT}/src/dr_cell.sv
    ${PROJECT_ROOT}/src/scan_cell.sv
    ${PROJECT_ROOT}/src/by_cell.sv
    ${PROJECT_ROOT}/src/ir_reg.sv
    ${PROJECT_ROOT}/src/dr_reg.sv
    ${PROJECT_ROOT}/src/ir_decode.sv
    ${PROJECT_ROOT}/src/jtag.sv
    ${PROJECT_ROOT}/tb/${TB_TOP}.sv
)

if(SIMULATOR STREQUAL "verilator")
  set(SIM_EXE ${CMAKE_CURRENT_BINARY_DIR}/obj_dir/V${TB_TOP})
  add_custom_command(
      OUTPUT ${SIM_EXE}
      COMMAND verilator --binary --sv --timing -Wno-fatal -Wno-lint -Wno-style
              --Mdir ${CMAKE_CURRENT_BINARY_DIR}/obj_dir -DLOGIC_SV
              --top-module ${TB_TOP} ${SOURCES_SV}
      DEPENDS ${SOURCES_SV}
      COMMENT "Verilating ${TB_TOP}")
  add_custom_target(simulate
      COMMAND ${SIM_EXE}
      DEPENDS ${SIM_EXE}
      WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
else()
  set(SNAPSHOT ${CMAKE_CURRENT_BINARY_DIR}/xsim.dir/${TB_TOP}_snapshot/xsimk)
  add_custom_command(
      OUTPUT ${SNAPSHOT}
      COMMAND xvlog --sv -d LOGIC_SV ${SOURCES_SV}
      COMMAND xelab -debug typical ${XELAB_COV_LIST} -top ${TB_TOP} -snapshot ${TB_TOP}_snapshot
      DEPENDS ${SOURCES_SV}
      WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
      COMMENT "Compiling ${TB_TOP} (xsim)")
  add_custom_target(simulate
      COMMAND xsim ${TB_TOP}_snapshot -R
      DEPENDS ${SNAPSHOT}
      WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
endif()
