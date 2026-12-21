# PHP version argument syntax.
# shellcheck shell=bash

# Exact patch version: three dot-separated decimal numbers without leading
# zeros, e.g. 8.5.14. Pre-release suffixes are not accepted.
readonly CPB_VERSION_RE='^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})$'

# cpb_version_minor <version>: print MAJOR.MINOR of an exact version, or
# return 1 when the version is malformed.
cpb_version_minor() {
    [[ "$1" =~ ${CPB_VERSION_RE} ]] || return 1
    printf '%s.%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}
