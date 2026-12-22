# Discovery: integrity of the selected build inputs (F-21, AC-66 detection)
# and of the protected vendor packages (AC-61, O-24).
# shellcheck shell=bash
#
# Everything check finds is pre-existing by definition: it is recorded in
# the pre-operation state (AC-64) so that later phases can tell it apart
# from changes made by a run, of which there must be none. A difference in
# a file the four dependency phases would use (header, pkg-config file,
# CMake metadata, development symlink, library) rejects that input: it is
# never used silently, and an independently verified isolated alternative
# needs the open isolation decision D-11. Nothing is ever repaired,
# reinstalled or re-linked.

readonly CPB_RPMV_LINE_RE='^([.SM5DLUGTP?]{9}|missing)[[:space:]]+([cdglr][[:space:]]+)?(/[^[:space:]].*)$'

# _cpb_input_kind <path>: the four-phase role of a file, or nothing.
_cpb_input_kind() {
    local path="$1" base="${1##*/}"
    case "${path}" in
    *.pc) printf 'pkg-config' ;;
    */cmake/*) printf 'cmake' ;;
    */include/*) printf 'header' ;;
    */lib*/lib*.so) printf 'development symlink' ;;
    */lib*/lib*.so.* | */lib*/lib*.a) printf 'library' ;;
    esac
    : "${base}"
}

# _cpb_rpmv_digest <rpm -V output>: "clean" or "<n> differences sha256:<x>"
_cpb_rpmv_digest() {
    local -a diffs=()
    local line
    while IFS= read -r line; do
        [[ "${line}" =~ ${CPB_RPMV_LINE_RE} ]] && diffs+=("${line}")
    done <<<"$1"
    if ((${#diffs[@]} == 0)); then
        printf 'clean'
    else
        printf '%d differences sha256:%s' "${#diffs[@]}" \
            "$(printf '%s\n' "${diffs[@]}" | LC_ALL=C sort | sha256sum | cut -c1-64)"
    fi
}

# _cpb_rpmv_scan <rpm -V output>: sets RPMV_USED (list), RPMV_OTHER,
# RPMV_DENIED and RPMV_MALFORMED counts.
_cpb_rpmv_scan() {
    local line flags path kind
    RPMV_USED=() RPMV_OTHER=0 RPMV_DENIED=0 RPMV_MALFORMED=0
    while IFS= read -r line; do
        [[ -z "${line}" || "${line}" == 'Unsatisfied dependencies'* || "${line}" =~ ^[[:space:]] ]] && continue
        if [[ ! "${line}" =~ ${CPB_RPMV_LINE_RE} ]]; then
            RPMV_MALFORMED=$((RPMV_MALFORMED + 1))
            continue
        fi
        flags="${BASH_REMATCH[1]}" path="${BASH_REMATCH[3]}"
        if [[ "${path}" == *' (Permission denied)' ]]; then
            RPMV_DENIED=$((RPMV_DENIED + 1))
            continue
        fi
        kind="$(_cpb_input_kind "${path}")"
        if [[ -n "${kind}" ]]; then
            if [[ "${flags}" == missing ]]; then
                RPMV_USED+=("${kind} ${path} (missing)")
            else
                RPMV_USED+=("${kind} ${path} (${flags})")
            fi
        else
            RPMV_OTHER=$((RPMV_OTHER + 1))
        fi
    done <<<"$1"
}

cpb_integrity_inputs() {
    local record name out ev used
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r _ name _ <<<"${record}"
        case "${CPB_PKG_STATE[${name}]:-unknown}" in
        missing)
            cpb_find PENDING "integrity.${name}" pending 'not installed: verified with rpm -V once the build phase installs it (P05)'
            continue
            ;;
        unknown) continue ;;
        esac
        if [[ -z "${CPB_RPMV_EV[${name}]+set}" ]]; then
            cpb_capture rpm -V --noscript -- "${name}" || true
            # shellcheck disable=SC2004 # associative arrays declared in lib/packages.sh
            CPB_RPMV_OUT[${name}]="${CPB_OUT}" CPB_RPMV_EV[${name}]="${CPB_EV}"
        fi
        out="${CPB_RPMV_OUT[${name}]}" ev="${CPB_RPMV_EV[${name}]}"
        if [[ "${ev}" == tool-missing || "${ev}" == timeout || ("${ev}" == denied && -z "${out}") ]]; then
            cpb_find UNVERIFIED "integrity.${name}" "$([[ "${ev}" == timeout ]] && echo insufficient || echo "${ev}")" 'rpm -V could not run'
            continue
        fi
        cpb_state "integrity.${name}.rpmv" "$(_cpb_rpmv_digest "${out}")"
        _cpb_rpmv_scan "${out}"
        if ((${#RPMV_USED[@]} > 0)); then
            used="$(printf '%s; ' "${RPMV_USED[@]}")"
            cpb_find FAIL "integrity.${name}" incompatible "build input contamination (pre-existing, F-21): ${used%; }; rejected, never used silently; an independently verified isolated alternative needs the open decision D-11; never repaired"
        elif ((RPMV_MALFORMED > 0)); then
            cpb_find UNVERIFIED "integrity.${name}" malformed "rpm -V output has ${RPMV_MALFORMED} unrecognized lines"
        elif ((RPMV_DENIED > 0)); then
            cpb_find UNVERIFIED "integrity.${name}" denied "${RPMV_DENIED} files could not be verified (permission denied)"
        elif ((RPMV_OTHER > 0)); then
            cpb_find INFO "integrity.${name}" present "${RPMV_OTHER} pre-existing differences in files not used by the build (recorded)"
        else
            cpb_find PASS "integrity.${name}" ok 'rpm -V clean'
        fi
    done
}

cpb_integrity_protected() {
    local record name line evr='' path hashed=0 unreadable=0 digest diffs
    for record in "${CPB_PROTECTED[@]}"; do
        name="${record%%|*}" evr=''
        cpb_capture rpm -q --qf "${CPB_RPM_QF}" -- "${name}" || true
        if [[ "${CPB_EV}" == tool-missing || "${CPB_EV}" == denied ]]; then
            cpb_find UNVERIFIED "integrity.protected:${name}" "${CPB_EV}" 'protected vendor package state cannot be queried'
            continue
        fi
        while IFS= read -r line; do
            [[ "${line}" =~ ${CPB_PKG_LINE_RE} ]] && evr="${BASH_REMATCH[2]} ${BASH_REMATCH[3]}"
        done <<<"${CPB_OUT}"
        if [[ -z "${evr}" ]]; then
            cpb_state "protected.${name}.version" absent
            cpb_find INFO "integrity.protected:${name}" absent 'not installed (protected vendor package; never installed by the builder)'
            continue
        fi
        cpb_state "protected.${name}.version" "${evr}"
        cpb_capture rpm -V --noscript -- "${name}" || true
        digest="$(_cpb_rpmv_digest "${CPB_OUT}")"
        cpb_state "protected.${name}.rpmv" "${digest}"
        hashed=0 unreadable=0
        if cpb_capture rpm -ql -- "${name}"; then
            while IFS= read -r path; do
                [[ "${path}" == /* && -f "$(cpb_host_path "${path}")" && ! -L "$(cpb_host_path "${path}")" ]] || continue
                if cpb_capture sha256sum -- "${path}" && [[ "${CPB_OUT}" =~ ^([0-9a-f]{64})[[:space:]] ]]; then
                    cpb_state "protected.${name}.file:${path}" "sha256:${BASH_REMATCH[1]}"
                    hashed=$((hashed + 1))
                else
                    unreadable=$((unreadable + 1))
                fi
            done <<<"${CPB_OUT}"
        fi
        local files
        files="${hashed} file$( ((hashed == 1)) || echo s) hashed"
        ((unreadable == 0)) || files+=", ${unreadable} unreadable"
        if [[ "${digest}" == clean ]]; then
            if ((unreadable > 0)); then
                cpb_find UNVERIFIED "integrity.protected:${name}" denied "${evr}, rpm -V clean, ${files}"
            else
                cpb_find PASS "integrity.protected:${name}" present "${evr}, rpm -V clean, ${files}"
            fi
        else
            diffs="${digest%% *}"
            cpb_find WARN "integrity.protected:${name}" present "${evr}: ${diffs} pre-existing differences recorded in the pre-operation state (not attributed to this run; never repaired, reinstalled or re-linked); ${files}"
        fi
    done
}
