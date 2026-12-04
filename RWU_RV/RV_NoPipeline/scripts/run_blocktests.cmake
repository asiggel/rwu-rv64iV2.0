# run_blocktests.cmake - block tests of the IPs (ip_*/tb) for the regression
#
# cmake -DIP_ROOT=<repo> -DOUT_DIR=<dir> -DSIMULATOR=xsim|verilator
#       -DBLOCKTESTS=ip_jtag,ip_gpio,... -P run_blocktests.cmake
# Every IP has a CMakeLists.txt with target "simulate"; its testbench ends
# with "<tb>: <n> PASS, <m> FAIL" and "RESULT: ALL TESTS PASSED".
# Writes OUT_DIR/error.txt in the format of the directed tests and
# OUT_DIR/<ip>.log. ip_trapcsr only builds with Verilator (its own CMake).

foreach(var IP_ROOT OUT_DIR SIMULATOR BLOCKTESTS)
    if(NOT DEFINED ${var})
        message(FATAL_ERROR "${var} not set")
    endif()
endforeach()

string(REPLACE "," ";" IP_LIST "${BLOCKTESTS}")
file(REMOVE_RECURSE ${OUT_DIR})
file(MAKE_DIRECTORY ${OUT_DIR})
string(TIMESTAMP DATE "%m/%d/%y")
set(REPORT "")

foreach(IP ${IP_LIST})
    set(BDIR ${OUT_DIR}/${IP})
    execute_process(
        COMMAND ${CMAKE_COMMAND} -S ${IP_ROOT}/${IP} -B ${BDIR} -DSIMULATOR=${SIMULATOR}
        OUTPUT_VARIABLE CFG_OUT ERROR_VARIABLE CFG_OUT RESULT_VARIABLE CFG_RC)
    set(SIM_OUT "")
    if(CFG_RC EQUAL 0)
        execute_process(
            COMMAND ${CMAKE_COMMAND} --build ${BDIR} --target simulate
            OUTPUT_VARIABLE SIM_OUT ERROR_VARIABLE SIM_OUT
            TIMEOUT 1800)
    endif()
    file(WRITE ${OUT_DIR}/${IP}.log "${CFG_OUT}\n${SIM_OUT}")

    string(REGEX MATCH "([A-Za-z0-9_]+): ([0-9]+) PASS, ([0-9]+) FAIL" COUNTS "${SIM_OUT}")
    set(NPASS "${CMAKE_MATCH_2}")
    set(NFAIL "${CMAKE_MATCH_3}")
    if(COUNTS AND "${SIM_OUT}" MATCHES "RESULT: ALL TESTS PASSED")
        set(LINE "${DATE} - blocktest ${IP} (${NPASS} checks):   Test ok")
    elseif(COUNTS)
        set(LINE "${DATE} - blocktest ${IP} (${NFAIL} of ${NPASS}+${NFAIL} checks failed):   Test fail")
    else()
        set(LINE "${DATE} - blocktest ${IP} (no result, see ${OUT_DIR}/${IP}.log):   Test fail")
    endif()
    message(STATUS "${LINE}")
    string(APPEND REPORT "${LINE}\n")
endforeach()

file(WRITE ${OUT_DIR}/error.txt "${REPORT}")
