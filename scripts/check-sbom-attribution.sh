#!/usr/bin/env bash
#
# A template CMake describes rather than refuses says why it installs no SBOM:
# the document reaches targets the project never installs, and gives every one
# of them the project's own homepage and whatever license the project passed.
# This adds export(SBOM) to a copy of the template, which writes the document
# at generate time, and requires it to say that - having checked that the CMake
# version the comment names is the one running.
#
#   ./scripts/check-sbom-attribution.sh templates/cli templates/daemon
#
# Run it with the pinned CMake. This is a monorepo check: a published
# repository has no templates to read. A template install(SBOM) refuses is
# measured by check-sbom-refusal.sh.

set -euo pipefail

[ $# -ge 1 ] || { echo "usage: $0 <template-directory>..." >&2; exit 1; }

readonly marker="the rules this check adds were reached"

# A license expression nothing but this check would write. A dependency that
# carries it is carrying what the project said rather than its own licence.
readonly license="LicenseRef-passed-by-this-check"

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

cmake_version=$(cmake --version | head -1 | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' || true)
[ -n "$cmake_version" ] || { echo "error: cmake --version names no version" >&2; exit 1; }

# Every value a key is given in the document, once each.
values() { grep -oP "\"$1\"\\s*:\\s*\"\\K[^\"]+" "$2" | sort -u; }

check() {
    local template=${1%/}
    local lists="${template}/CMakeLists.txt"
    [ -f "$lists" ] || { echo "error: no ${lists}" >&2; return 1; }

    local measured
    measured=$(grep -oiP 'measured with cmake \K[0-9]+\.[0-9]+\.[0-9]+' "$lists" | head -1 || true)
    [ -n "$measured" ] || { echo "error: ${lists} names no CMake version it was measured with" >&2; return 1; }

    if [ "$measured" != "$cmake_version" ]; then
        echo "error: ${lists} quotes CMake ${measured}, and this is ${cmake_version}" >&2
        echo "Run it with the pinned CMake, or measure it again and write down what it answers." >&2
        return 1
    fi

    local target testing installing homepage
    target=$(grep -oP '^install\(TARGETS \K[A-Za-z0-9_]+' "$lists" | head -1 || true)
    [ -n "$target" ] || { echo "error: ${lists} installs no target to ask for an SBOM of" >&2; return 1; }
    testing=$(grep -oP '^option\(\K[A-Z0-9_]+_BUILD_TESTING' "$lists" | head -1 || true)
    [ -n "$testing" ] || { echo "error: ${lists} declares no *_BUILD_TESTING option" >&2; return 1; }
    installing=$(grep -oP '^option\(\K[A-Z0-9_]+_INSTALL' "$lists" | head -1 || true)
    [ -n "$installing" ] || { echo "error: ${lists} declares no *_INSTALL option" >&2; return 1; }
    homepage=$(grep -oP '^\s+HOMEPAGE_URL "\K[^"]+' "$lists" | head -1 || true)
    [ -n "$homepage" ] || { echo "error: ${lists} gives project() no HOMEPAGE_URL to attribute anything to" >&2; return 1; }

    local work="${root}/${template##*/}"
    mkdir -p "$work/src"

    # Tracked files only, like this repository's other checks, and with the
    # symlinked cmake/modules resolved. The copy is read as root in the pinned
    # image, where the checkout belongs to somebody else.
    if ! git -c safe.directory='*' -C "$template" ls-files -z \
        | tar -C "$template" -ch --null -T - -f - \
        | tar -C "$work/src" -xf -; then
        echo "error: could not copy ${template}" >&2
        return 1
    fi

    cat >> "$work/src/CMakeLists.txt" << RULES

message(STATUS "${marker}")
install(TARGETS ${target} EXPORT ${target}-targets RUNTIME DESTINATION bin)
export(SBOM ${target} EXPORTS ${target}-targets DEFAULT_LICENSE "${license}")
RULES

    local log="$work/configure.log" configured=0
    cmake -S "$work/src" -B "$work/build" -G Ninja \
        "-D${testing}=OFF" "-D${installing}=ON" \
        "-DFETCHCONTENT_BASE_DIR=${root}/fetched" > "$log" 2>&1 && configured=1

    # The template returns early when it installs nothing, which would skip the
    # rules above and read as CMake writing nothing to look at.
    if ! grep -qF -- "$marker" "$log"; then
        echo "error: the export(SBOM) added to ${template} was never reached" >&2
        tail -20 "$log" >&2
        return 1
    fi

    if [ "$configured" -eq 0 ]; then
        echo "error: ${template} refuses the export(SBOM) added to it; the comment in ${lists} says CMake describes it" >&2
        echo "Measure it again, and check-sbom-refusal.sh is the check for a template that is refused." >&2
        grep -A8 'CMake Error' "$log" >&2 || true
        return 1
    fi

    local document
    document=$(find "$work/build/sbom" -name '*.spdx.json' 2> /dev/null | head -1)
    [ -n "$document" ] || { echo "error: ${template} configures with export(SBOM) added and writes no document" >&2; return 1; }

    local -a described homepages licenses
    mapfile -t described < <(values name "$document" | grep -vxF "$target" || true)
    if [ ${#described[@]} -eq 0 ]; then
        echo "error: the document for ${template} describes nothing but ${target}, which it installs" >&2
        return 1
    fi

    mapfile -t homepages < <(values software_homePage "$document")
    if [ ${#homepages[@]} -ne 1 ] || [ "${homepages[0]}" != "$homepage" ]; then
        echo "error: the document for ${template} gives homepages this project did not: ${homepages[*]}" >&2
        echo "The comment in ${lists} says every package in it carries ${homepage}." >&2
        return 1
    fi

    mapfile -t licenses < <(values simplelicensing_licenseExpression "$document")
    if [ ${#licenses[@]} -ne 1 ] || [ "${licenses[0]}" != "$license" ]; then
        echo "error: the document for ${template} declares licenses this check did not pass: ${licenses[*]}" >&2
        echo "The comment in ${lists} says every package in it is given the license the project passed." >&2
        return 1
    fi

    printf '%s: export(SBOM) describes %d packages beside %s (%s), and the document carries one homepage, %s, and one license, the one the project passed. Measured with CMake %s.\n' \
        "$template" "${#described[@]}" "$target" "${described[*]}" "$homepage" "$cmake_version"
}

# Every template is looked at, so that one of them does not hide the next.
status=0
for template in "$@"; do
    check "$template" || status=1
done
exit "$status"
