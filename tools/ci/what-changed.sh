#!/bin/sh
# what-changed.sh: say whether a change touches anything a package is built from or tested with, so that CI can skip the builds for a change to README.md or docs/ alone.
#
#   tools/ci/what-changed.sh <base commit> <head commit>
#
# Prints "build=false" when every file that differs between the two (from
# where they parted) is README.md or under docs/, and "build=true" otherwise:
# also when a commit is missing, when nothing differs, or when git reports a
# name it had to quote. A rename counts as both of its names.
set -u

base=${1:-}
head=${2:-}
build=true
if [ -n "$base" ] && [ -n "$head" ] &&
    files=$(git diff --name-only --no-renames "$base...$head" 2>/dev/null) && [ -n "$files" ]; then
    build=false
    while IFS= read -r file; do
        case "$file" in
            README.md | docs/*) ;;
            *) build=true ;;
        esac
    done <<EOF
$files
EOF
fi
echo "build=$build"
