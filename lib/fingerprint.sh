# Discovery: environment fingerprint elements (architecture §17).
# shellcheck shell=bash
#
# Records, as stable state, what a build relies on and an unattended CWP
# update may change: panel executables and mapped libraries (contents),
# runtime package versions, the global linker configuration, unit files
# and drop-ins, the application FPM configuration and user pools. Panel
# identity, protected vendor packages and mount identity are recorded by
# their own discovery steps. The state fingerprint covers all of them;
# PIDs and free space are volatile and excluded. Comparison between build
# and activation, and revalidation, are P11A.

CPB_FP_UNVERIFIED=0

# _cpb_fp_hash <key prefix> <path...>: one "env.<prefix>:<path>" record per
# path: sha256, absent, or unverified (<evidence>).
_cpb_fp_hash() {
    local prefix="$1" path line
    shift
    local -a present=()
    local -A got=()
    for path in "$@"; do
        if [[ ! "${path}" =~ ${CPB_ID_PART_RE} ]]; then
            # never a state key; the fingerprint is incomplete (CR-P04-005)
            CPB_FP_UNVERIFIED=$((CPB_FP_UNVERIFIED + 1))
            cpb_state "env.${prefix}" "a path with unusual characters, not fingerprinted"
        elif [[ -e "$(cpb_host_path "${path}")" ]]; then present+=("${path}"); else cpb_state "env.${prefix}:${path}" absent; fi
    done
    ((${#present[@]} > 0)) || return 0
    cpb_capture sha256sum -- "${present[@]}" || true
    while IFS= read -r line; do
        [[ "${line}" =~ ^([0-9a-f]{64})\ \ (/.+)$ ]] && got[${BASH_REMATCH[2]}]="${BASH_REMATCH[1]}"
    done <<<"${CPB_OUT}"
    local ev="${CPB_EV}"
    [[ "${ev}" != ok ]] || ev=denied
    for path in "${present[@]}"; do
        if [[ -n "${got[${path}]:-}" ]]; then
            cpb_state "env.${prefix}:${path}" "sha256:${got[${path}]}"
        else
            CPB_FP_UNVERIFIED=$((CPB_FP_UNVERIFIED + 1))
            cpb_state "env.${prefix}:${path}" "unverified (${ev})"
        fi
    done
}

# _cpb_fp_unit <unit>: fragment and drop-ins of a loaded unit.
_cpb_fp_unit() {
    local unit="$1" line frag='' drops='' d h
    local -a list=()
    cpb_capture systemctl show -p LoadState,FragmentPath,DropInPaths -- "${unit}" || return 0
    [[ "${CPB_OUT}" != *LoadState=not-found* ]] || return 0
    while IFS= read -r line; do
        case "${line}" in
        FragmentPath=*) frag="${line#*=}" ;;
        DropInPaths=*) drops="${line#*=}" ;;
        esac
    done <<<"${CPB_OUT}"
    if [[ -n "${frag}" ]]; then
        h="$(_cpb_fp_one "${frag}")"
        cpb_state "env.unit:${unit}.fragment" "${frag} ${h}"
    fi
    # split on blanks only, never glob-expanded (CR-P04-005)
    read -r -a list <<<"${drops}"
    for d in "${list[@]}"; do
        if [[ "${d}" =~ ${CPB_ID_PART_RE} ]]; then
            cpb_state "env.unit:${unit}.dropin:${d}" "$(_cpb_fp_one "${d}")"
        else
            cpb_state "env.unit:${unit}.dropin" "unusual name, not fingerprinted"
        fi
    done
}

# _cpb_fp_one <path>: print sha256:<hex>, absent or unverified (<ev>).
_cpb_fp_one() {
    if [[ ! -e "$(cpb_host_path "$1")" ]]; then
        echo absent
    elif cpb_capture sha256sum -- "$1" && [[ "${CPB_OUT}" =~ ^([0-9a-f]{64}) ]]; then
        echo "sha256:${BASH_REMATCH[1]}"
    else
        echo "unverified (${CPB_EV/#ok/malformed})"
    fi
}

# cpb_fingerprint_discover: after every other discovery step.
cpb_fingerprint_discover() {
    local record rt unit f
    local -a units=() libs=()
    local -A seen=()
    CPB_FP_UNVERIFIED=0
    for record in "${CPB_RUNTIME[@]}"; do
        rt="${record%%|*}"
        cpb_state "env.runtime.${rt}" "${CPB_PKG_INSTALLED_EVR[${rt}]:-absent}"
    done
    for f in "${CPB_PANEL_LIBS[@]}"; do
        [[ -z "${seen[${f}]+set}" ]] || continue
        seen[${f}]=1
        libs+=("${f}")
    done
    _cpb_fp_hash lib "${libs[@]}"
    _cpb_fp_hash ldconf "${CPB_LOADER_FILES[@]}"
    units=("${CPB_PANEL_UNITS[@]}" "$(cpb_get PHP_SERVICE).service")
    for unit in "${units[@]}"; do
        _cpb_fp_unit "${unit}"
        [[ "${CPB_EV}" == ok || "${CPB_EV}" == tool-missing ]] || CPB_FP_UNVERIFIED=$((CPB_FP_UNVERIFIED + 1))
    done
    local -a existing=()
    for f in "$(cpb_host_path "$(cpb_get PHP_FPM_CONF)")" "$(cpb_host_path "$(cpb_get PHP_FPM_POOL_DIR)")"/*.conf \
        "$(cpb_host_path "$(cpb_get PHP_FPM_USERS_DIR)")"/*.conf; do
        [[ -f "${f}" ]] && existing+=("${f#"${CPB_TEST_ROOT}"}")
    done
    _cpb_fp_hash fpmconf "${existing[@]}"
    if ((CPB_FP_UNVERIFIED > 0)); then
        cpb_find UNVERIFIED fingerprint.environment insufficient "${CPB_FP_UNVERIFIED} elements could not be hashed and are recorded as unverified; the fingerprint below cannot detect their drift"
    else
        cpb_find INFO fingerprint.environment ok "elements recorded: ${#CPB_RUNTIME[@]} runtime packages, ${#libs[@]} panel libraries, ${#CPB_LOADER_FILES[@]} linker configuration files, ${#units[@]} units, ${#existing[@]} FPM configuration files; compared and revalidated at activation (P11A)"
    fi
}
