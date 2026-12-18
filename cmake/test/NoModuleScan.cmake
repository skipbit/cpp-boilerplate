# Registers the test that builds a project with no module scanner, which is
# what the templates say they do not need.
#
# Included by a template rather than registered beside the tests in this
# directory: what it measures is a statement in a template's own
# CMakeLists.txt, and the project it has to configure is that template.
#
# One target, named by the caller, and the small one: the setting under test is
# project-wide, so any target answers for all of them, while the programs here
# link dependencies a second build would compile again. Arguments after it go
# to the configure, which is where a template turns its own tests off.
function(cppbp_add_no_module_scan_test target)
    if(NOT TARGET ${target})
        message(FATAL_ERROR
            "${target} is not a target of this build, and the test below would"
            " report that as a module scanner failure.")
    endif()

    set(deps "${FETCHCONTENT_BASE_DIR}")
    if(NOT deps)
        set(deps "${CMAKE_BINARY_DIR}/_deps")
    endif()

    set(test ${PROJECT_NAME}.builds-without-a-module-scanner)

    add_test(
        NAME ${test}
        COMMAND "${CMAKE_COMMAND}"
                -D "SOURCE_DIR=${PROJECT_SOURCE_DIR}"
                -D "WORK_DIR=${CMAKE_CURRENT_BINARY_DIR}/no-module-scan"
                -D "GENERATOR=${CMAKE_GENERATOR}"
                -D "BUILD_TYPE=$<CONFIG>"
                -D "CXX_COMPILER=${CMAKE_CXX_COMPILER}"
                # The generator names the build tool, and finds it on PATH. A
                # build whose tool sits elsewhere knows where, so it says.
                -D "MAKE_PROGRAM=${CMAKE_MAKE_PROGRAM}"
                -D "CXX_FLAGS=${CMAKE_CXX_FLAGS}"
                -D "COMPILER_ID=${CMAKE_CXX_COMPILER_ID}"
                -D "STDLIB_MODULES_JSON=${CMAKE_CXX_STDLIB_MODULES_JSON}"
                # Where this build finds packages it did not fetch, which the
                # qt template's find_package needs and a fresh configure lacks.
                -D "PREFIX_PATH=${CMAKE_PREFIX_PATH}"
                # Fetched already by the build this test runs in, so the
                # configures below find the sources instead of downloading
                # them again - and a machine that is offline keeps its ctest.
                -D "DEPS_DIR=${deps}"
                -D "TARGET=${target}"
                -D "OPTIONS=${ARGN}"
                -P "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/run-no-module-scan.cmake")

    # The driver prints this where the compiler is handed no scanner of its own,
    # having measured nothing, and the row then reads Skipped rather than
    # Passed. SKIP_RETURN_CODE would say it directly, and a script sets its exit
    # code from CMake 3.29, one release above this project's floor.
    set_tests_properties(${test} PROPERTIES
        SKIP_REGULAR_EXPRESSION "no scanner of its own")
endfunction()
