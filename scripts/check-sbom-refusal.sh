#!/usr/bin/env bash
#
# A template that install(SBOM) refuses quotes the message it is refused with,
# and the CMake version that answered. This adds install(SBOM) to a copy of the
# template and requires the comment to quote what CMake says, having checked
# that it is that version. A template CMake describes instead of refusing is
# measured by check-sbom-attribution.sh.
#
#   ./scripts/check-sbom-refusal.sh templates/qt
#
# Run it with the pinned CMake, and run the qt template where Qt is. This is a
# monorepo check: a published repository has no templates to read.

set -euo pipefail

[ $# -ge 1 ] || { echo "usage: $0 <template-directory>..." >&2; exit 1; }

readonly marker="the rules this check adds were reached"

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

cmake_version=$(cmake --version | head -1 | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' || true)
[ -n "$cmake_version" ] || { echo "error: cmake --version names no version" >&2; exit 1; }

# CMake wraps what it prints, and the comments quote its target names without
# the quotes it puts around them.
normalise() { tr -s '[:space:]' ' ' | tr -d '"' | sed 's/^ //; s/ $//'; }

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

    local target testing installing
    target=$(grep -oP '^install\(TARGETS \K[A-Za-z0-9_]+' "$lists" | head -1 || true)
    [ -n "$target" ] || { echo "error: ${lists} installs no target to ask for an SBOM of" >&2; return 1; }
    testing=$(grep -oP '^option\(\K[A-Z0-9_]+_BUILD_TESTING' "$lists" | head -1 || true)
    [ -n "$testing" ] || { echo "error: ${lists} declares no *_BUILD_TESTING option" >&2; return 1; }
    installing=$(grep -oP '^option\(\K[A-Z0-9_]+_INSTALL' "$lists" | head -1 || true)
    [ -n "$installing" ] || { echo "error: ${lists} declares no *_INSTALL option" >&2; return 1; }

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
install(SBOM ${target} EXPORTS ${target}-targets DEFAULT_LICENSE "0BSD")
RULES

    local log="$work/configure.log" configured=0
    cmake -S "$work/src" -B "$work/build" -G Ninja \
        "-D${testing}=OFF" "-D${installing}=ON" \
        "-DFETCHCONTENT_BASE_DIR=${root}/fetched" > "$log" 2>&1 && configured=1

    # The template returns early when it installs nothing, which would skip the
    # rules above and read as CMake accepting them.
    if ! grep -qF -- "$marker" "$log"; then
        echo "error: the install(SBOM) added to ${template} was never reached" >&2
        tail -20 "$log" >&2
        return 1
    fi

    if [ "$configured" -eq 1 ]; then
        echo "error: ${template} configures with install(SBOM) added; CMake accepts what the comment says it refuses" >&2
        echo "Measure it again and rewrite the comment in ${lists}." >&2
        return 1
    fi

    # The comment is compared against what CMake said rather than the other way
    # round: the error names a file and a line that the comment has no business
    # repeating, so the first error's body is read out of the log.
    local said
    said=$(awk '/^CMake Error/ { if (seen) exit; seen = 1; next }
                seen && NF == 0 { exit }
                seen' "$log" | normalise)
    if [ -z "$said" ]; then
        echo "error: ${template} fails to configure with no CMake Error to read" >&2
        tail -20 "$log" >&2
        return 1
    fi

    if ! sed -n 's/^#[[:space:]]\?//p' "$lists" | normalise | grep -qF -- "$said"; then
        echo "error: ${template} refuses install(SBOM) in words ${lists} does not quote" >&2
        echo "--- what CMake said ---" >&2
        printf '%s\n' "$said" >&2
        return 1
    fi

    printf '%s: install(SBOM) refuses %s in the words its comment quotes, measured with CMake %s.\n' \
        "$template" "$target" "$cmake_version"
}

# Every template is looked at, so that one of them does not hide the next.
status=0
for template in "$@"; do
    check "$template" || status=1
done
exit "$status"
