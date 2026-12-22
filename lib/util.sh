# Shared helpers: diagnostics and exit codes.
# shellcheck shell=bash

# Exit codes (see build.sh --help and docs/architecture/standalone-builder.md).
# shellcheck disable=SC2034 # used by the files that source this library
readonly CPB_EXIT_OK=0 CPB_EXIT_USAGE=1 CPB_EXIT_PREFLIGHT=2 CPB_EXIT_LOCK=6 \
    CPB_EXIT_RESOLVE=7 CPB_EXIT_PROFILE=8 CPB_EXIT_MANUAL=10

# Trusted program directories. build.sh sets PATH to exactly this list, so
# no program is taken from a directory inherited through the environment.
readonly CPB_TRUSTED_PATH=/usr/sbin:/usr/bin:/sbin:/bin

# Explicit ASCII character lists for regular expressions. Ranges such as
# [0-9] or [a-z] follow the caller's locale in Bash (in hu_HU.UTF-8, [0-9]
# matches U+0668 and [a-z] matches U+00E1), so validation never uses ranges.
readonly CPB_DIGIT='0123456789'
readonly CPB_LOWER='abcdefghijklmnopqrstuvwxyz'
readonly CPB_UPPER='ABCDEFGHIJKLMNOPQRSTUVWXYZ'
readonly CPB_ALNUM="${CPB_UPPER}${CPB_LOWER}${CPB_DIGIT}"

# cpb_err <message...>: print a diagnostic to stderr.
cpb_err() {
    printf 'build.sh: error: %s\n' "$*" >&2
}

# cpb_hint <message...>: print a follow-up hint to stderr.
cpb_hint() {
    printf 'build.sh: hint: %s\n' "$*" >&2
}

# cpb_die <exit-code> <message...>: print a diagnostic and exit.
cpb_die() {
    local code="$1"
    shift
    cpb_err "$@"
    exit "${code}"
}
