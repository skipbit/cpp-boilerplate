# Driver for the no-module-scanner test. Runs in CMake script mode.
#
# Two configures of the project in a scratch directory, each handed a scanner
# that is not there:
#
#   as it stands                    builds, because no target asks for a scan
#   CMAKE_CXX_SCAN_FOR_MODULES=ON   fails on the scanner it then needs
#
# The second is what keeps the first from passing for the wrong reason. A CMake
# that scanned nothing by default, or a generator that scanned nothing, would
# leave the first green with nothing measured. Clang answers it alone: there the
# scanner is a program of its own, and a compiler CMake hands no such program
# has nothing to take away.

set(scanner "${WORK_DIR}/no-such-scanner")
file(REMOVE_RECURSE "${WORK_DIR}")
file(MAKE_DIRECTORY "${WORK_DIR}")

if(EXISTS "${scanner}")
    message(FATAL_ERROR
        "${scanner} exists, so the configures below are handed a scanner and"
        " this test asks nothing.")
endif()

# Handed on where this build has one and the cmake below reads it: the manifest
# clang reports is not always the one whose module sources resolve, and a
# configure that reads the wrong one fails for a reason this test is not about.
set(manifest "")
if(STDLIB_MODULES_JSON AND CMAKE_VERSION VERSION_GREATER_EQUAL 4.5)
    set(manifest "-DCMAKE_CXX_STDLIB_MODULES_JSON=${STDLIB_MODULES_JSON}")
endif()

# Configures and builds TARGET under its own name, and hands back what happened
# with the output of both steps. A configure that fails ends the attempt: there
# is nothing to build. Arguments after the three go to the configure, where the
# last -D for an entry wins.
function(attempt name result_var text_var)
    set(build "${WORK_DIR}/${name}")
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -S "${SOURCE_DIR}" -B "${build}" -G "${GENERATOR}"
                "-DCMAKE_BUILD_TYPE=${BUILD_TYPE}"
                "-DCMAKE_C_COMPILER=${C_COMPILER}"
                "-DCMAKE_CXX_COMPILER=${CXX_COMPILER}"
                "-DCMAKE_CXX_FLAGS=${CXX_FLAGS}"
                "-DCMAKE_CXX_COMPILER_CLANG_SCAN_DEPS=${scanner}"
                "-DFETCHCONTENT_BASE_DIR=${DEPS_DIR}"
                ${manifest} ${OPTIONS} ${ARGN}
        RESULT_VARIABLE result OUTPUT_VARIABLE out ERROR_VARIABLE err)
    set(text "--- configuring ---\n${out}${err}")

    if(result EQUAL 0)
        execute_process(
            COMMAND "${CMAKE_COMMAND}" --build "${build}" --config "${BUILD_TYPE}"
                    --target "${TARGET}"
            RESULT_VARIABLE result OUTPUT_VARIABLE out ERROR_VARIABLE err)
        string(APPEND text "--- building ---\n${out}${err}")
    endif()

    set(${result_var} "${result}" PARENT_SCOPE)
    set(${text_var} "${text}" PARENT_SCOPE)
endfunction()

attempt(as-it-stands result text)
if(NOT result EQUAL 0)
    message(FATAL_ERROR
        "this project imports no modules, and ${TARGET} did not build with the"
        " module scanner taken away.\n${text}")
endif()

if(COMPILER_ID MATCHES "Clang")
    attempt(scanning result text "-DCMAKE_CXX_SCAN_FOR_MODULES=ON")
    if(result EQUAL 0)
        message(FATAL_ERROR
            "asked for a module scan with no scanner to run, ${TARGET} built"
            " anyway, so the build above measured nothing.\n${text}")
    endif()
    if(NOT text MATCHES "no-such-scanner")
        message(FATAL_ERROR
            "the scanning build failed without naming the scanner it was handed,"
            " so it failed for another reason.\n${text}")
    endif()
else()
    message(STATUS
        "${COMPILER_ID} is handed no scanner of its own, so there is nothing to"
        " take away and the second configure is left to the clang rows.")
endif()
