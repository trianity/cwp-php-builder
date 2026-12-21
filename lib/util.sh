# Shared helpers: diagnostics and exit codes.
# shellcheck shell=bash

# Exit codes (see build.sh --help and docs/architecture/standalone-builder.md).
# shellcheck disable=SC2034 # used by the files that source this library
readonly CPB_EXIT_OK=0 CPB_EXIT_USAGE=1 CPB_EXIT_RESOLVE=7 CPB_EXIT_PROFILE=8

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
