#!/usr/bin/env bash
#
# What install(SBOM) does to a template, asked of CMake rather than read out of
# a comment. The application templates install no document, and not for the
# same reason: CMake refuses the qt template outright, and describes the other
# two while giving every package it describes this project's attribution. This
# adds install(SBOM) to a copy of a template and requires the comment to be
# right - having checked that the CMake version the comment names is the one
# running.
#
#   ./scripts/check-sbom.sh refuses templates/qt
#   ./scripts/check-sbom.sh describes templates/cli templates/daemon
#
# Run it with the pinned CMake, and run the qt template where Qt is. This is a
# monorepo check: a published repository has no templates to read.

set -euo pipefail

mode=${1:-}
case "$mode" in
    refuses | describes) shift ;;
    *)
        echo "usage: $0 <refuses|describes> <template-directory>..." >&2
        exit 2
        ;;
esac

[ $# -ge 1 ] || { echo "usage: $0 ${mode} <template-directory>..." >&2; exit 2; }

readonly marker="the rules this check adds were reached"

# A license expression nothing but this check would write. A package that
# carries it is carrying what the install rules passed rather than its own.
readonly license="LicenseRef-passed-by-this-check"

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

cmake_version=$(cmake --version | head -1 | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' || true)
[ -n "$cmake_version" ] || { echo "error: cmake --version names no version" >&2; exit 1; }

# CMake wraps what it prints, and the comments quote its target names without
# the quotes it puts around them.
normalise() { tr -s '[:space:]' ' ' | tr -d '"' | sed 's/^ //; s/ $//'; }

# The packages, read out of the identifier CMake gives each one. Not out of
# every "name" in the document: the organization a package came from carries
# one too, and it would read as a package nobody installs.
packages() { grep -oP '"spdxId"\s*:\s*"urn:\K[^"]+(?=#Package")' "$1" | sort -u; }

# Every value a key is given, once each, and the number of times a key appears.
values() { grep -oP "\"$1\"\\s*:\\s*\"\\K[^\"]+" "$2" | sort -u; }
occurrences() { grep -oF "\"$1\"" "$2" | wc -l || true; }

# What the rules below need out of the template, in lists, target, testing and
# installing. A comment measured with another CMake says nothing about this
# one, so the version is compared first.
read_template() {
    lists="${1}/CMakeLists.txt"
    [ -f "$lists" ] || { echo "error: no ${lists}" >&2; return 1; }

    local measured
    measured=$(grep -oiP 'measured with cmake \K[0-9]+\.[0-9]+\.[0-9]+' "$lists" | head -1 || true)
    [ -n "$measured" ] || { echo "error: ${lists} names no CMake version it was measured with" >&2; return 1; }

    if [ "$measured" != "$cmake_version" ]; then
        echo "error: ${lists} quotes CMake ${measured}, and this is ${cmake_version}" >&2
        echo "Run it with the pinned CMake, or measure it again and write down what it answers." >&2
        return 1
    fi

    target=$(grep -oP '^install\(TARGETS \K[A-Za-z0-9_]+' "$lists" | head -1 || true)
    [ -n "$target" ] || { echo "error: ${lists} installs no target to ask for an SBOM of" >&2; return 1; }
    testing=$(grep -oP '^option\(\K[A-Z0-9_]+_BUILD_TESTING' "$lists" | head -1 || true)
    [ -n "$testing" ] || { echo "error: ${lists} declares no *_BUILD_TESTING option" >&2; return 1; }
    installing=$(grep -oP '^option\(\K[A-Z0-9_]+_INSTALL' "$lists" | head -1 || true)
    [ -n "$installing" ] || { echo "error: ${lists} declares no *_INSTALL option" >&2; return 1; }
}

# A copy of the template with install(SBOM) added, configured. Leaves the tree
# in work, what CMake said in log, and configured at 1 where it accepted the
# rules. Both questions are asked of this one answer.
probe() {
    local template=$1
    work="${root}/${template##*/}"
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
install(SBOM ${target} EXPORTS ${target}-targets DEFAULT_LICENSE "${license}")
RULES

    log="$work/configure.log"
    configured=0
    # The build type reaches the document's file name, which carries -noconfig
    # where there is none.
    cmake -S "$work/src" -B "$work/build" -G Ninja \
        "-DCMAKE_BUILD_TYPE=Release" \
        "-D${testing}=OFF" "-D${installing}=ON" \
        "-DFETCHCONTENT_BASE_DIR=${root}/fetched" > "$log" 2>&1 && configured=1

    # The template returns early when it installs nothing, which would skip the
    # rules above and read as an answer from CMake.
    if ! grep -qF -- "$marker" "$log"; then
        echo "error: the install(SBOM) added to ${template} was never reached" >&2
        tail -20 "$log" >&2
        return 1
    fi
}

# The template quotes the message it is refused with. CMake has to refuse it,
# in those words.
refuses() {
    local template=$1
    read_template "$template" || return 1
    probe "$template" || return 1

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

# The template says the document would reach targets it never installs and
# attribute them to this project. The installed document has to say that.
describes() {
    local template=$1
    read_template "$template" || return 1

    local homepage
    homepage=$(grep -oP '^\s+HOMEPAGE_URL "\K[^"]+' "$lists" | head -1 || true)
    [ -n "$homepage" ] || { echo "error: ${lists} gives project() no HOMEPAGE_URL to attribute anything to" >&2; return 1; }

    probe "$template" || return 1

    if [ "$configured" -eq 0 ]; then
        echo "error: ${template} refuses the install(SBOM) added to it; the comment in ${lists} says CMake describes it" >&2
        echo "Measure it again; refuses is the mode for a template CMake refuses." >&2
        grep -A8 'CMake Error' "$log" >&2 || true
        return 1
    fi

    # Installed rather than exported, because install(SBOM) is what the comment
    # names and what writes from the install rules.
    if ! cmake --build "$work/build" >> "$log" 2>&1 \
        || ! cmake --install "$work/build" --prefix "$work/prefix" >> "$log" 2>&1; then
        echo "error: ${template} does not build and install with install(SBOM) added" >&2
        tail -20 "$log" >&2
        return 1
    fi

    local document
    document=$(find "$work/prefix" -name '*.spdx.json' 2> /dev/null | head -1)
    [ -n "$document" ] || { echo "error: ${template} installs no document with install(SBOM) added" >&2; return 1; }

    local total
    total=$(occurrences software_Package "$document")

    local -a named foreign
    mapfile -t named < <(packages "$document")
    if [ ${#named[@]} -ne "$total" ]; then
        echo "error: the document for ${template} holds ${total} packages and names ${#named[@]} of them in an identifier this check can read" >&2
        echo "It reads them out of the spdxId CMake gives each package, which this CMake writes differently." >&2
        return 1
    fi

    mapfile -t foreign < <(printf '%s\n' "${named[@]}" | grep -v "^${target}" || true)
    if [ ${#foreign[@]} -eq 0 ]; then
        echo "error: every one of the ${total} packages in the document for ${template} is ${target}'s own: ${named[*]}" >&2
        echo "The comment in ${lists} says the document reaches what the project does not install." >&2
        return 1
    fi

    # A package CMake was given by find_package() carries where it came from
    # instead of this project's homepage, and is the one exception the comments
    # name. Every other package is described out of this build, and the counts
    # say so one package at a time: a document that left one of them without a
    # homepage would hold fewer homepages than packages it described.
    local external described
    external=$(occurrences externalRef "$document")
    described=$((total - external))

    local key found
    for key in software_homePage software_packageVersion simplelicensing_licenseExpression; do
        found=$(occurrences "$key" "$document")
        if [ "$found" -ne "$described" ]; then
            echo "error: the document for ${template} describes ${described} packages out of this build and gives ${found} of them a ${key}" >&2
            echo "The comment in ${lists} says each one carries this project's." >&2
            return 1
        fi
    done

    local -a homepages licenses
    mapfile -t homepages < <(values software_homePage "$document")
    if [ ${#homepages[@]} -ne 1 ] || [ "${homepages[0]}" != "$homepage" ]; then
        echo "error: the document for ${template} carries ${#homepages[@]} homepages: ${homepages[*]}" >&2
        echo "The comment in ${lists} says one, ${homepage}, for every package in it." >&2
        return 1
    fi

    mapfile -t licenses < <(values simplelicensing_licenseExpression "$document")
    if [ ${#licenses[@]} -ne 1 ] || [ "${licenses[0]}" != "$license" ]; then
        echo "error: the document for ${template} carries ${#licenses[@]} licenses: ${licenses[*]}" >&2
        echo "This check passed one, ${license}, and the comment in ${lists} says every package in it is given the license the rules pass." >&2
        return 1
    fi

    printf '%s: install(SBOM) describes %d packages, %s among them, and gives each of the %d it describes out of this build %s, a version and the license the rules passed. Measured with CMake %s.\n' \
        "$template" "$total" "${foreign[*]}" "$described" "$homepage" "$cmake_version"
}

# Every template is looked at, so that one of them does not hide the next. The
# mode was read at the top, where anything but these two is a usage error.
status=0
for template in "$@"; do
    case "$mode" in
        refuses) refuses "${template%/}" || status=1 ;;
        describes) describes "${template%/}" || status=1 ;;
    esac
done
exit "$status"
