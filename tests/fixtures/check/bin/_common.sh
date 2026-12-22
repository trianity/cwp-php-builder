# Shared by the fake host tools of the check fixtures (sourced, never run).
# shellcheck shell=bash
#
# A fake tool lives in <root>/bin and reads its answers from <root>/data.
# <root>/data/fail/<tool> (if present) makes every call print its content to
# stderr and exit 1, which simulates permission denials and broken tools.

R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D="${R}/data"
TOOL="$(basename "$0")"
if [[ -f "${D}/fail/${TOOL}" ]]; then
    cat "${D}/fail/${TOOL}" >&2
    exit 1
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
