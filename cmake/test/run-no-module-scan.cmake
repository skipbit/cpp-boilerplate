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
# has nothing to take away, so those rows stop below and read Skipped.

foreach(required IN ITEMS SOURCE_DIR WORK_DIR GENERATOR BUILD_TYPE
                          CXX_COMPILER COMPILER_ID TARGET)
    if(NOT DEFINED ${required})
        message(FATAL_ERROR "${required} was not passed to this script")
    endif()
endforeach()

# Clang is handed a scanner as a program of its own, which is the one the
# configures below take away. Elsewhere the two behave the same with the
# project's setting removed, so this row measures nothing and says so: ctest
# reads the phrase and marks the test skipped, and NoModuleScan.cmake carries
# the property that reads it.
if(NOT COMPILER_ID MATCHES "Clang")
    message(STATUS
        "${COMPILER_ID} is handed no scanner of its own, so there is nothing"
        " here to take away.")
    return()
endif()

set(scanner "${WORK_DIR}/no-such-scanner")

# Wiped, so the configures below start from nothing: a build left from the run
# before passes cmake --build without compiling, and measures nothing.
file(REMOVE_RECURSE "${WORK_DIR}")
file(MAKE_DIRECTORY "${WORK_DIR}")

# Handed on where this build has one, so the configures below read the manifest
# this build resolved. run-feature-gate.cmake has why 4.5 guards it.
set(manifest "")
if(STDLIB_MODULES_JSON AND CMAKE_VERSION VERSION_GREATER_EQUAL 4.5)
    set(manifest "-DCMAKE_CXX_STDLIB_MODULES_JSON=${STDLIB_MODULES_JSON}")
endif()

# The sources this build fetched, handed on one at a time so the configures
# below only read them. FETCHCONTENT_BASE_DIR would instead have each of them
# run a dependency's subbuild and write into this build's _deps, which is where
# two of these tests under ctest -j collided.
set(sources "")
file(GLOB fetched "${DEPS_DIR}/*-src")
foreach(src IN LISTS fetched)
    get_filename_component(name "${src}" NAME)
    string(REGEX REPLACE "-src$" "" name "${name}")
    string(TOUPPER "${name}" name)
    list(APPEND sources "-DFETCHCONTENT_SOURCE_DIR_${name}=${src}")
endforeach()

set(make "")
if(MAKE_PROGRAM)
    set(make "-DCMAKE_MAKE_PROGRAM=${MAKE_PROGRAM}")
endif()

set(prefix "")
if(PREFIX_PATH)
    # Escaped, because a list separator left as it is ends the argument and
    # starts another.
    string(REPLACE ";" "\\;" escaped "${PREFIX_PATH}")
    set(prefix "-DCMAKE_PREFIX_PATH=${escaped}")
endif()

# Configures and builds TARGET on its own, and hands back the exit status with
# the output of both steps. A failing configure ends the attempt.
function(attempt name result_var text_var)
    set(build "${WORK_DIR}/${name}")
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -S "${SOURCE_DIR}" -B "${build}" -G "${GENERATOR}"
                "-DCMAKE_BUILD_TYPE=${BUILD_TYPE}"
                "-DCMAKE_CXX_COMPILER=${CXX_COMPILER}"
                "-DCMAKE_CXX_FLAGS=${CXX_FLAGS}"
                "-DCMAKE_CXX_COMPILER_CLANG_SCAN_DEPS=${scanner}"
                ${sources} ${make} ${prefix}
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
        "this project imports no modules, and ${TARGET} did not configure and"
        " build with the module scanner taken away.\n${text}")
endif()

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
