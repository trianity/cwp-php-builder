# Shared by the fake host tools of the check fixtures (sourced, never run).
# shellcheck shell=bash
#
# A fake tool lives in <root>/bin and reads its answers from <root>/data.
# Outcome switches, checked in this order before any answer:
#   data/hang/<tool>     every call sleeps (a real timeout of the wrapper)
#                        after creating data/hanging-<tool>
#   data/fail/<tool>     every call prints the content to stderr and exits
#                        1, or the status in data/fail/<tool>.rc (124
#                        simulates a timeout); permission denials and
#                        broken tools
#   data/empty/<tool>    every call prints nothing and exits 0
#   data/garbage/<tool>  every call prints the content and exits 0

R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D="${R}/data"
TOOL="$(basename "$0")"
# data/record-parent: record the environment and the first three words of
# the command line of the parent process (the timeout wrapper), which is
# exactly what the builder passes to every program it runs.
if [[ -f "${D}/record-parent" && -r "/proc/${PPID}/environ" ]]; then
    tr '\0' '\n' <"/proc/${PPID}/environ" >>"${D}/parent-env"
    tr '\0' '\n' <"/proc/${PPID}/cmdline" | head -n3 | paste -sd' ' >>"${D}/parent-cmd"
fi
# data/record-fds: record the targets of every open descriptor of each tool
if [[ -f "${D}/record-fds" ]]; then
    for fd in "/proc/$$/fd"/*; do
        printf '%s %s\n' "${TOOL}" "$(readlink "${fd}")" >>"${D}/fds"
    done
fi
if [[ -f "${D}/hang/${TOOL}" ]]; then
    : >"${D}/hanging-${TOOL}"
    exec sleep 30
fi
if [[ -f "${D}/fail/${TOOL}" ]]; then
    cat "${D}/fail/${TOOL}" >&2
    exit "$(cat "${D}/fail/${TOOL}.rc" 2>/dev/null || echo 1)"
fi
if [[ -f "${D}/empty/${TOOL}" ]]; then
    exit 0
fi
if [[ -f "${D}/garbage/${TOOL}" ]]; then
    cat "${D}/garbage/${TOOL}"
    exit 0
fi

# lookup <file> <key>: print the rest of the first "key|rest" line.
lookup() {
    local line
    [[ -f "$1" ]] || return 1
    while IFS= read -r line; do
        if [[ "${line%%|*}" == "$2" ]]; then
            printf '%s\n' "${line#*|}"
            return 0
        fi
    done <"$1"
    return 1
}
