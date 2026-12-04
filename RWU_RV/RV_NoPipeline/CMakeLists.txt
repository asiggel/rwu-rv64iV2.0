cmake_minimum_required(VERSION 3.20)
project(rv64i_regression LANGUAGES NONE)

# -------------------------------------------------
# Globale Roots
# -------------------------------------------------
set(PROJECT_ROOT ${CMAKE_SOURCE_DIR})
set(IP_ROOT ${PROJECT_ROOT}/../../ CACHE PATH "Root directory for shared IPs")

# -------------------------------------------------
# Simulator-Auswahl
#   cmake -B build -DSIMULATOR=xsim       (Default)
#   cmake -B build -DSIMULATOR=verilator
# -------------------------------------------------
set(SIMULATOR "xsim" CACHE STRING "Simulator-Backend: xsim | verilator")
set_property(CACHE SIMULATOR PROPERTY STRINGS xsim verilator)

# -------------------------------------------------
# Waveform-GUI  (nur Einzeltest sinnvoll!)
#   cmake -B build -DWAVES=ON
#   cmake --build build --target sim_<test>
#
#   NICHT für --target regression verwenden!
# -------------------------------------------------
option(WAVES "Waveform-Viewer öffnen (nur Einzeltest, nicht für Regression)" OFF)

if(WAVES)
    set(SIM_TARGET "waves")
    message(STATUS "AS-TOP: WAVES=ON: Waveform GUI aktiv — nicht mit 'regression' kombinieren!")
else()
    set(SIM_TARGET "simulate")
endif()

# -------------------------------------------------
# Code-Coverage (nur xsim): Statement/Branch/Condition/Toggle
#   cmake -B build -DCOVERAGE=ON
#   cmake --build build --target coverage_report
# Report: build/coverage/report/dashboard.html
# -------------------------------------------------
option(COVERAGE "xsim Code-Coverage (sbct) je Test sammeln" OFF)
set(COV_DIR ${CMAKE_BINARY_DIR}/coverage)

message(STATUS "AS-TOP: SIMULATOR = ${SIMULATOR}")
message(STATUS "AS-TOP: SIM_TARGET = ${SIM_TARGET}")

# -------------------------------------------------
# Test-Liste
# -------------------------------------------------
set(ASM_TESTS
    instr99scantest
    instr99bscan
    instr99loadimem
    readgpioid
    readcguid
    uart_tx
    uart_rx
    uart_rx_aluaddr
    instr01loadbyte
    instr02loadhalf
    instr03loadword
    instr04loadbyteu
    instr05loadhalfu
    instr06addi
    instr07slli
    instr08slti
    instr09sltiu
    instr10xori
    instr11srli
    instr12srai
    instr13ori
    instr14andi
    instr15auipc
    instr16sb
    instr17sh
    instr18sw
    instr19add
    instr20sub
    instr21sll
    instr22slt
    instr23sltu
    instr24xor
    instr25srl
    instr26sra
    instr27or
    instr28and
    instr29lui
    instr30beq
    instr31bne
    instr32blt
    instr33bge
    instr34bltu
    instr35bgeu
    instr36jalr
    instr37jal
    instr38ld
    instr39lwu
    instr40addiw
    instr41slliw
    instr42srliw
    instr43sraiw
    instr44sd
    instr45addw
    instr46subw
    instr47sllw
    instr48srlw
    instr49sraw
    instr51csrrw
    instr52csrrs
    instr53csrrc
    instr54csrrwi
    instr55csrrsi
    instr56csrrci
    instr57mret
    instr58fence
    instr59ecall
    instr60ebreak
)

# -------------------------------------------------
# Konfiguration der einheitlichen Instruktions-Testbench
# Format pro Eintrag: TEST_ID NAME EXPECTED_GPIO
# Alle hier gelisteten Tests verwenden tb_rv64i_instr.sv.
# Alle anderen Tests behalten ihre eigene Testbench.
# -------------------------------------------------
set(INSTR_TB_CONFIG
  # Table B.1 (RV32I)
  "instr01loadbyte"  "load_byte"   "128"
  "instr02loadhalf"  "load_half"   "7"
  "instr03loadword"  "load_word"   "5"
  "instr04loadbyteu" "load_byteu"  "128"
  "instr05loadhalfu" "load_halfu"  "7"
  "instr06addi"      "addi"        "255"
  "instr07slli"      "slli"        "1"
  "instr08slti"      "slti"        "8"
  "instr09sltiu"     "sltiu"       "9"
  "instr10xori"      "xori"        "10"
  "instr11srli"      "srli"        "11"
  "instr12srai"      "srai"        "12"
  "instr13ori"       "ori"         "13"
  "instr14andi"      "andi"        "14"
  "instr15auipc"     "auipc"       "15"
  "instr16sb"        "sb"          "16"
  "instr17sh"        "sh"          "17"
  "instr18sw"        "sw"          "18"
  "instr19add"       "add"         "254"
  "instr20sub"       "sub"         "20"
  "instr21sll"       "sll"         "21"
  "instr22slt"       "slt"         "22"
  "instr23sltu"      "sltu"        "23"
  "instr24xor"       "xor"         "24"
  "instr25srl"       "srl"         "25"
  "instr26sra"       "sra"         "26"
  "instr27or"        "or"          "27"
  "instr28and"       "and"         "28"
  "instr29lui"       "lui"         "29"
  "instr30beq"       "beq"         "30"
  "instr31bne"       "bne"         "31"
  "instr32blt"       "blt"         "32"
  "instr33bge"       "bge"         "33"
  "instr34bltu"      "bltu"        "34"
  "instr35bgeu"      "bgeu"        "35"
  "instr36jalr"      "jalr"        "36"
  "instr37jal"       "jal"         "37"
  # Table B.2 (RV64I extras)
  "instr38ld"        "ld"          "38"
  "instr39lwu"       "lwu"         "39"
  "instr40addiw"     "addiw"       "40"
  "instr41slliw"     "slliw"       "32"
  "instr42srliw"     "srliw"       "42"
  "instr43sraiw"     "sraiw"       "43"
  "instr44sd"        "sd"          "44"
  "instr45addw"      "addw"        "45"
  "instr46subw"      "subw"        "46"
  "instr47sllw"      "sllw"        "47"
  "instr48srlw"      "srlw"        "48"
  "instr49sraw"      "sraw"        "49"
  # System (rows 51-57)
  "instr51csrrw"     "csrrw"       "29"
  "instr52csrrs"     "csrrs"       "52"
  "instr53csrrc"     "csrrc"       "53"
  "instr54csrrwi"    "csrrwi"      "22"
  "instr55csrrsi"    "csrrsi"      "25"
  "instr56csrrci"    "csrrci"      "20"
  "instr57mret"      "mret"        "57"
  "instr58fence"     "fence"       "58"
  "instr59ecall"     "ecall"       "59"
  "instr60ebreak"    "ebreak"      "60"
  # Peripherals on the data bus
  "readcguid"        "readcguid"   "67"
)

list(LENGTH INSTR_TB_CONFIG _cfg_len)
set(_i 0)
while(_i LESS _cfg_len)
    list(GET INSTR_TB_CONFIG ${_i}             _tid)
    math(EXPR _ni "${_i} + 1")
    math(EXPR _ei "${_i} + 2")
    list(GET INSTR_TB_CONFIG ${_ni}            _tname)
    list(GET INSTR_TB_CONFIG ${_ei}            _texp)
    set(INSTR_TB_NAME_${_tid}     "${_tname}")
    set(INSTR_TB_EXPECTED_${_tid} "${_texp}")
    math(EXPR _i "${_i} + 3")
endwhile()

add_custom_target(regression)

foreach(TEST ${ASM_TESTS})

    set(TEST_BUILD_DIR ${CMAKE_BINARY_DIR}/${TEST})

    # Testbench-Auswahl: einheitliche TB oder test-spezifische TB
    if(DEFINED INSTR_TB_NAME_${TEST})
        set(_TB_FILE    ${PROJECT_ROOT}/tb/tb_rv64i_instr.sv)
        set(_EXTRA_ARGS
            "-DTB_TEST_NAME=${INSTR_TB_NAME_${TEST}}"
            "-DTB_EXPECTED=${INSTR_TB_EXPECTED_${TEST}}")
    else()
        set(_TB_FILE    ${PROJECT_ROOT}/tb/tb_rv64i_${TEST}.sv)
        set(_EXTRA_ARGS "")
    endif()
    # JTAG load test: I-Mem starts undefined as on silicon
    if("${TEST}" STREQUAL "instr99loadimem")
        list(APPEND _EXTRA_ARGS "-DSIM_DEFINES=IMEM_NO_PRELOAD")
    endif()

    # ---------------- ASM ----------------
    add_custom_command(
        OUTPUT ${TEST_BUILD_DIR}/asm/rv64i.mem
        COMMAND ${CMAKE_COMMAND} -E make_directory ${TEST_BUILD_DIR}/asm   # generates the asm directory under build/instr38ld/
        COMMAND ${CMAKE_COMMAND}
                -DASM_FILE=${PROJECT_ROOT}/rv64Sim/${TEST}.asm             # -D -> points to the assembler source file
                -S ${PROJECT_ROOT}/rv64Sim                                 # -S -> shows where the source directory is, especially the CMakeLists.txt
                -B ${TEST_BUILD_DIR}/asm                                   # -B -> generates the build files into build/instr38ld/asm
        COMMAND ${CMAKE_COMMAND}
                --build ${TEST_BUILD_DIR}/asm --target mem                 # starts the ./rv64Sim/CMakeLists.txt
        DEPENDS ${PROJECT_ROOT}/rv64Sim/${TEST}.asm                        # builds the test by calling rv64Sim/CMakeLists.txt
        COMMENT "AS-TOP: Assembling ${TEST}\n : ${CMAKE_COMMAND} -E make_directory ${TEST_BUILD_DIR}/asm\n : ${CMAKE_COMMAND} -DASM_FILE=${PROJECT_ROOT}/rv64Sim/${TEST}.asm\n -S ${PROJECT_ROOT}/rv64Sim -B ${TEST_BUILD_DIR}/asm\n : ${CMAKE_COMMAND} --build ${TEST_BUILD_DIR}/asm --target mem"
    )

    # ---------------- SIM ----------------
    add_custom_target(sim_${TEST}
        COMMAND ${CMAKE_COMMAND}
                -DPROJECT_ROOT=${PROJECT_ROOT}                                   # sets project root
                -DIP_ROOT=${IP_ROOT}                                             # sets IP root
                -DRV64_MEM=${TEST_BUILD_DIR}/asm/rv64i.mem                       # points to the generated rv64i.mem file
                -DTB_FILE=${_TB_FILE}                                            # points to the test bench
                -DSIMULATOR=${SIMULATOR}                                         # indicates the simulator
                -DCOVERAGE=${COVERAGE}
                -DCOV_DIR=${COV_DIR}
                -DCOV_NAME=${TEST}
                ${_EXTRA_ARGS}                                                   # specifies the test (instr38ld, ld, 38)
                -S ${PROJECT_ROOT}/sim                                           # shows where the source directory is, especially the CMakeLists.txt
                -B ${TEST_BUILD_DIR}/sim                                         # sets and prepares where to build it
        COMMAND ${CMAKE_COMMAND} --build ${TEST_BUILD_DIR}/sim --target ${SIM_TARGET} # starts simulation by calling sim/CMakeLists.txt
        DEPENDS ${TEST_BUILD_DIR}/asm/rv64i.mem
        COMMENT "AS-TOP: Simulating ${TEST} [${SIMULATOR}]\n : ${CMAKE_COMMAND}\n -DPROJECT_ROOT=${PROJECT_ROOT}\n -DIP_ROOT=${IP_ROOT}\n -DRV64_MEM=${TEST_BUILD_DIR}/asm/rv64i.mem\n -DTB_FILE=${_TB_FILE}\n -DSIMULATOR=${SIMULATOR}\n ${_EXTRA_ARGS}\n -S ${PROJECT_ROOT}/sim\n -B ${TEST_BUILD_DIR}/sim\n : ${CMAKE_COMMAND} --build ${TEST_BUILD_DIR}/sim --target ${SIM_TARGET}"
    )

    add_dependencies(regression sim_${TEST})

endforeach()

# -------------------------------------------------
# sailtest: riscv-arch-test + eigene Tests gegen Sail (sailtest/README.txt)
# Nur mit xsim (run_sailtest.py baut tb_rv64i_sailtest mit xsim).
#   cmake -B build -DSAILTEST=OFF   -> ohne sailtest
# Ergebnis wie bei den anderen Tests in build/sailtest/sim/error.txt;
# execute_process, damit ein Abbruch des Skripts die Regression nicht
# anhaelt (fehlendes error.txt meldet collect_errors als Fehler).
# -------------------------------------------------
option(SAILTEST "sailtest (Sail-Referenztests) in der Regression" ON)
if(SAILTEST AND SIMULATOR STREQUAL "xsim" AND NOT WAVES)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(SAILTEST_OUT ${CMAKE_BINARY_DIR}/sailtest/sim)
    set(SAILTEST_SCRIPT ${CMAKE_BINARY_DIR}/run_sailtest.cmake)
    set(_SAIL_COV_ARG "")
    if(COVERAGE)
        set(_SAIL_COV_ARG "--cov-report \"${COV_DIR}/report_sail\"")
    endif()
    file(WRITE ${SAILTEST_SCRIPT}
        "file(REMOVE_RECURSE \"${SAILTEST_OUT}\")\n"
        "file(MAKE_DIRECTORY \"${SAILTEST_OUT}\")\n"
        "execute_process(COMMAND \"${Python3_EXECUTABLE}\"\n"
        "    \"${PROJECT_ROOT}/sailtest/run_sailtest.py\"\n"
        "    --out \"${SAILTEST_OUT}\" --report \"${SAILTEST_OUT}/error.txt\"\n"
        "    ${_SAIL_COV_ARG}\n"
        "    OUTPUT_FILE \"${SAILTEST_OUT}/../sailtest.log\"\n"
        "    ERROR_FILE \"${SAILTEST_OUT}/../sailtest.log\")\n")
    add_custom_target(sim_sailtest
        COMMAND ${CMAKE_COMMAND} -P ${SAILTEST_SCRIPT}
        COMMENT "AS-TOP: sailtest against Sail (log: ${CMAKE_BINARY_DIR}/sailtest/sailtest.log)"
    )
    add_dependencies(regression sim_sailtest)
    endif()

# -------------------------------------------------
# Block tests of the IPs (ip_*/tb, own CMakeLists.txt, target simulate)
#   cmake -B build -DBLOCKTESTS=OFF   -> ohne Blocktests
# Ergebnis in build/blocktests/sim/error.txt, Logs je IP daneben.
# -------------------------------------------------
option(BLOCKTESTS "Blocktests der IPs in der Regression" ON)
set(BLOCKTEST_IPS ip_jtag ip_gpio ip_cgu ip_icu ip_dmem ip_imem ip_instrdec ip_regfile ip_fifo ip_uart_v2 ip_trapcsr)
if(BLOCKTESTS AND NOT WAVES)
    list(JOIN BLOCKTEST_IPS "," BLOCKTEST_CSV)
    add_custom_target(sim_blocktests
        COMMAND ${CMAKE_COMMAND}
                -DIP_ROOT=${IP_ROOT}
                -DOUT_DIR=${CMAKE_BINARY_DIR}/blocktests/sim
                -DSIMULATOR=${SIMULATOR}
                -DBLOCKTESTS=${BLOCKTEST_CSV}
                -DCOV_DIR=$<$<BOOL:${COVERAGE}>:${COV_DIR}>
                -P ${PROJECT_ROOT}/scripts/run_blocktests.cmake
        COMMENT "AS-TOP: block tests ${BLOCKTEST_CSV} [${SIMULATOR}]"
    )
    add_dependencies(regression sim_blocktests)
endif()

set(ASM_TESTS_ALL ${ASM_TESTS})
if(TARGET sim_sailtest)
    list(APPEND ASM_TESTS_ALL sailtest)
endif()
if(TARGET sim_blocktests)
    list(APPEND ASM_TESTS_ALL blocktests)
endif()

# -------------------------------------------------
# Regression-Fehler sammeln
# Semicolons in CMake lists werden von der Shell als Befehlstrenner
# interpretiert → kommagetrennte Liste verwenden
# -------------------------------------------------
list(JOIN ASM_TESTS_ALL "," TESTS_CSV)
add_custom_target(collect_errors
    COMMAND ${CMAKE_COMMAND}
        -DPROJECT_ROOT=${PROJECT_ROOT}
        -DBUILD_ROOT=${CMAKE_BINARY_DIR}
        -DTESTS=${TESTS_CSV}
        -P ${PROJECT_ROOT}/collect_errors.cmake
    COMMENT "Collecting regression error files"
)

add_dependencies(collect_errors regression)

# -------------------------------------------------
# Coverage-Report: ein xcrg-Report pro Test, dann Merge per Skript
# (xcrg 2024.2 stuerzt beim Mergen mehrerer Code-Coverage-DBs ab)
# Ergebnis: build/coverage/uncovered.txt
# -------------------------------------------------
if(COVERAGE)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(_XCRG_CMDS "")
    foreach(TEST ${ASM_TESTS})
        list(APPEND _XCRG_CMDS
             COMMAND ${CMAKE_COMMAND} -E make_directory ${COV_DIR}/report/${TEST}
             COMMAND xcrg -cc_dir ${COV_DIR} -cc_db ${TEST}
                          -cc_report ${COV_DIR}/report/${TEST}
                          -log ${COV_DIR}/report/${TEST}.log > /dev/null)
    endforeach()
    # sailtest writes one xcrg report per test (run_sailtest.py --cov-report)
    # block tests: one xcrg report per IP (run_blocktests.cmake with COV_DIR)
    set(_SAIL_COV_CMD "")
    if(TARGET sim_sailtest)
        set(_SAIL_COV_CMD COMMAND ${CMAKE_COMMAND} -E copy_directory
                          ${COV_DIR}/report_sail ${COV_DIR}/report)
    endif()
    if(TARGET sim_blocktests)
        list(APPEND _SAIL_COV_CMD COMMAND ${CMAKE_COMMAND} -E copy_directory
                          ${COV_DIR}/report_block ${COV_DIR}/report)
    endif()
    add_custom_target(coverage_report
        COMMAND ${CMAKE_COMMAND} -E rm -rf ${COV_DIR}/report
        COMMAND ${CMAKE_COMMAND} -E make_directory ${COV_DIR}/report
        ${_XCRG_CMDS}
        ${_SAIL_COV_CMD}
        COMMAND ${Python3_EXECUTABLE} ${PROJECT_ROOT}/scripts/cov_merge.py
                ${COV_DIR}/report ${COV_DIR}/uncovered.txt
                /src/
        WORKING_DIRECTORY ${COV_DIR}
        COMMENT "AS-TOP: Code coverage report per test (xcrg) and merge"
    )
    add_dependencies(coverage_report regression)
endif()
