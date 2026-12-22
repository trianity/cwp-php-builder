# Discovery: target installation state and recovery evidence (AC-57, AC-64;
# architecture §13, §21). Read-only: nothing is renamed, removed, promoted
# or recovered here; recovery itself is P11A.
# shellcheck shell=bash
#
# Interim on-disk formats, read here and written by the mutating phases
# (P05 build, P06 activate, P11A recover), which may extend them:
#   <state>/journal/<operation-id>      append-only key=value records; the
#                                       last "state=" line is the last
#                                       confirmed state (§13.1)
#   <state>/manifests/<service>/live    sha256sum-format list of the live
#                                       installation's files
#   <state>/manifests/<service>/last-known-good   one build id
#   <state>/builds/<build-id>/manifest  the artifact manifest of a build

readonly CPB_JOURNAL_STATES=' locked inventoried suspended drained stopped swapped_old swapped_new started verified resumed completed resuming_abort aborted rolling_back rolled_back rollback_failed app_recovery_failed '
readonly CPB_JOURNAL_FINISHED=' completed rolled_back aborted '

CPB_JOURNAL_OPEN=() CPB_JOURNAL_EV=ok CPB_TREES_NEW=()

# _cpb_recovery_journals: unfinished operations are manual work (exit 10).
_cpb_recovery_journals() {
    local dir="${CPB_STATE_DIR}/journal" h f id line op build last finished=0
    h="$(cpb_host_path "${dir}")"
    CPB_JOURNAL_OPEN=() CPB_JOURNAL_EV=ok
    if [[ ! -e "${h}" ]]; then
        if [[ -e "$(cpb_host_path "${CPB_STATE_DIR}")" && ! -x "$(cpb_host_path "${CPB_STATE_DIR}")" ]]; then
            CPB_JOURNAL_EV=denied
            cpb_find UNVERIFIED recovery.journals denied "${CPB_STATE_DIR} cannot be searched: unfinished operations unverified"
        else
            cpb_find INFO recovery.journals absent "no operation journal (${dir} absent)"
        fi
        return 0
    fi
    if [[ ! -r "${h}" || ! -x "${h}" ]]; then
        CPB_JOURNAL_EV=denied
        cpb_find UNVERIFIED recovery.journals denied "${dir} cannot be read: unfinished operations unverified, not assumed absent"
        return 0
    fi
    for f in "${h}"/*; do
        [[ -f "${f}" ]] || continue
        id="${f##*/}"
        if [[ ! -r "${f}" ]]; then
            CPB_JOURNAL_EV=denied
            cpb_find UNVERIFIED "recovery.journal:${id}" denied "journal ${id} cannot be read"
            continue
        fi
        op='' build='' last=''
        while IFS= read -r line; do
            case "${line}" in
            operation=*) op="${line#*=}" ;;
            build=*) build="${line#*=}" ;;
            state=*) last="${line#*=}" ;;
            esac
        done <"${f}"
        if [[ -z "${last}" || "${CPB_JOURNAL_STATES}" != *" ${last} "* ]]; then
            CPB_JOURNAL_OPEN+=("${id}")
            cpb_find MANUAL "recovery.journal:${id}" malformed "journal ${id} has $([[ -z "${last}" ]] && echo 'no recorded state' || echo "an unknown state ${last}"): the operation cannot be reconstructed; inspect it before any further operation"
        elif [[ "${CPB_JOURNAL_FINISHED}" == *" ${last} "* ]]; then
            finished=$((finished + 1))
            cpb_state "recovery.journal.${id}" "${op:-unknown} ${last}"
        else
            CPB_JOURNAL_OPEN+=("${id}")
            cpb_state "recovery.journal.${id}" "${op:-unknown} ${last}"
            cpb_find MANUAL "recovery.journal:${id}" present "unfinished ${op:-operation}${build:+ of build ${build}} at state ${last}: run recover (P11A) or the documented manual recovery; check changes nothing"
        fi
    done
    cpb_find INFO recovery.journals ok "${finished} finished, ${#CPB_JOURNAL_OPEN[@]} unfinished in ${dir}"
}

# _cpb_recovery_trees: candidate, previous and failed trees next to the
# live prefix; listed, never removed.
_cpb_recovery_trees() {
    local prefix dir base d name id
    prefix="$(cpb_get PHP_PREFIX)"
    dir="${prefix%/*}" base="${prefix##*/}"
    CPB_TREES_NEW=()
    for d in "$(cpb_host_path "${dir}")/${base}".{new,prev,failed}-*; do
        [[ -d "${d}" ]] || continue
        name="${d##*/}" id="${name#*-}"
        case "${name}" in
        "${base}.new-"*)
            CPB_TREES_NEW+=("${name}")
            if [[ -f "$(cpb_host_path "${CPB_STATE_DIR}/builds/${id}/manifest")" ]]; then
                cpb_find INFO "recovery.tree:${name}" present "prepared candidate of build ${id} awaiting activation"
            else
                cpb_find WARN "recovery.tree:${name}" present "candidate ${dir}/${name} has no build manifest under ${CPB_STATE_DIR}/builds/${id}: an orphan, never activated; kept for the operator"
            fi
            ;;
        "${base}.prev-"*) cpb_find INFO "recovery.tree:${name}" present "previous installation of operation ${id}, kept for rollback; retention is applied only by mutating operations" ;;
        *) cpb_find INFO "recovery.tree:${name}" present "failed candidate of operation ${id}, kept for diagnosis" ;;
        esac
        cpb_state "recovery.tree.${name}" present
    done
}

_cpb_recovery_lkg() {
    local svc f id
    svc="$(cpb_get PHP_SERVICE)"
    f="${CPB_STATE_DIR}/manifests/${svc}/last-known-good"
    if ! cpb_read_file "${f}"; then
        if [[ "${CPB_EV}" == absent ]]; then
            cpb_find INFO recovery.last_known_good absent "no last known good build recorded; an existing or pre-operation installation is never promoted automatically"
        else
            cpb_find UNVERIFIED recovery.last_known_good "${CPB_EV}" "${f} cannot be read (${CPB_EV})"
        fi
        return 0
    fi
    id="${CPB_OUT%%$'\n'*}"
    if [[ ! "${id}" =~ ^[${CPB_LOWER}${CPB_DIGIT}]{12,64}$ ]]; then
        cpb_find WARN recovery.last_known_good malformed "${f} does not hold a build id"
        return 0
    fi
    cpb_state recovery.last_known_good "${id}"
    if [[ -f "$(cpb_host_path "${CPB_STATE_DIR}/builds/${id}/manifest")" ]]; then
        cpb_find INFO recovery.last_known_good ok "build ${id} with retained evidence ${CPB_STATE_DIR}/builds/${id}/manifest"
    else
        cpb_find WARN recovery.last_known_good insufficient "build ${id} is recorded but its evidence ${CPB_STATE_DIR}/builds/${id}/manifest is missing"
    fi
}

# cpb_recovery_discover
cpb_recovery_discover() {
    _cpb_recovery_journals
    _cpb_recovery_trees
    _cpb_recovery_lkg
    cpb_find INFO recovery.pre_operation - "the pre-operation evidence of this run is the [state] section and its fingerprint; mutating operations record it durably before any change (F-20); it is evidence, not a quality claim, and never promoted to last known good"
}

# _cpb_target_manifest <file>: MF_RESULT (match, mismatch, malformed or
# the read evidence), MF_COUNT and MF_DETAIL.
_cpb_target_manifest() {
    local line hex path
    local -a paths=()
    local -A want=()
    MF_COUNT=0 MF_DETAIL=''
    if ! cpb_read_file "$1"; then
        MF_RESULT="${CPB_EV}"
        return 0
    fi
    while IFS= read -r line; do
        [[ -n "${line}" ]] || continue
        if [[ ! "${line}" =~ ^([0-9a-f]{64})\ \ (/.+)$ ]]; then
            MF_RESULT=malformed MF_DETAIL="unexpected manifest line"
            return 0
        fi
        hex="${BASH_REMATCH[1]}" path="${BASH_REMATCH[2]}"
        want[${path}]="${hex}"
        paths+=("${path}")
    done <<<"${CPB_OUT}"
    MF_COUNT="${#paths[@]}"
    if ((MF_COUNT == 0)); then
        MF_RESULT=malformed MF_DETAIL='empty manifest'
        return 0
    fi
    cpb_capture sha256sum -- "${paths[@]}" || true
    [[ "${CPB_EV}" != tool-missing ]] || {
        MF_RESULT=tool-missing
        return 0
    }
    local -A got=()
    while IFS= read -r line; do
        [[ "${line}" =~ ^([0-9a-f]{64})\ \ (/.+)$ ]] && got[${BASH_REMATCH[2]}]="${BASH_REMATCH[1]}"
    done <<<"${CPB_OUT}"
    local -a diff=()
    for path in "${paths[@]}"; do
        [[ "${got[${path}]:-}" == "${want[${path}]}" ]] || diff+=("${path}")
    done
    if ((${#diff[@]} == 0)); then
        MF_RESULT=match
    else
        MF_RESULT=mismatch
        MF_DETAIL="${#diff[@]} of ${MF_COUNT} files differ or are missing: ${diff[*]:0:5}"
    fi
}

# cpb_target_discover: classify the target as one of the seven states.
cpb_target_discover() {
    local prefix dir svc fpm class='' reason='' status=PASS ev=ok version='' want unit='not loaded'
    local load='' active='' sockets=0 s provisional=''
    local -a configs=()
    prefix="$(cpb_get PHP_PREFIX)" svc="$(cpb_get PHP_SERVICE)"
    dir="${prefix%/*}" fpm="${prefix}/sbin/php-fpm"
    want="${CPB_TARGET_VERSION%.*}"

    if cpb_capture systemctl show -p LoadState,ActiveState,FragmentPath -- "${svc}.service"; then
        load="$(sed -n 's/^LoadState=//p' <<<"${CPB_OUT}")" active="$(sed -n 's/^ActiveState=//p' <<<"${CPB_OUT}")"
        [[ "${load}" == not-found || -z "${load}" ]] || unit="${load} ${active}"
    else
        unit="unverified (${CPB_EV})"
    fi
    cpb_state target.unit "${svc}.service ${unit}"
    for s in "$(cpb_get PHP_FPM_CONF)" "$(cpb_get PHP_INI_DIR)/php.ini" "$(cpb_get PHP_FPM_POOL_DIR)"/*.conf; do
        [[ -e "$(cpb_host_path "${s}")" ]] && configs+=("${s}")
    done
    for s in "$(cpb_host_path "$(cpb_get PHP_SOCKET_DIR)")"/*; do
        [[ -S "${s}" ]] && sockets=$((sockets + 1))
    done
    local mfile="${CPB_STATE_DIR}/manifests/${svc}/live"
    _cpb_target_manifest "${mfile}"
    [[ "${CPB_JOURNAL_EV}" == ok && "${MF_RESULT}" != denied ]] || provisional=1

    if ((${#CPB_JOURNAL_OPEN[@]} > 0)); then
        class=PARTIAL_INSTALL reason="unfinished operation ${CPB_JOURNAL_OPEN[*]}: run recover (P11A)"
    elif [[ ! -e "$(cpb_host_path "${fpm}")" ]]; then
        if ((${#CPB_TREES_NEW[@]} > 0)) && [[ ! -e "$(cpb_host_path "${prefix}")" ]]; then
            class=PARTIAL_INSTALL reason="candidate ${CPB_TREES_NEW[*]} without a live tree at ${prefix}: an interrupted installation; run recover (P11A)"
        elif [[ "${MF_RESULT}" != absent && "${MF_RESULT}" != denied ]]; then
            class=INCONSISTENT reason="a builder manifest ${mfile} without a runtime at ${fpm}"
        elif [[ "${unit}" == loaded* || "${unit}" == masked* ]]; then
            class=INCONSISTENT reason="unit ${svc}.service (${unit}) without binaries at ${fpm}"
        elif ((${#configs[@]} > 0)); then
            class=CONFIG_ONLY reason="configuration ${configs[*]} without a runtime or unit"
        else
            class=FRESH_INSTALL
            _cpb_fs_nearest "${prefix}"
            if [[ "${NEAREST}" == "${prefix}" ]]; then
                reason="${prefix} exists without a runtime, configuration or unit; directory existence does not establish an installation"
            else
                reason="no runtime, configuration, unit or manifest; ${prefix} absent, nearest existing parent ${NEAREST}"
            fi
        fi
    else
        local owner=''
        if cpb_capture rpm -qf --qf '%{NAME}\n' -- "${fpm}"; then owner="${CPB_OUT%%$'\n'*}"; fi
        if [[ -n "${owner}" ]]; then
            class=INCONSISTENT reason="${fpm} is owned by the package ${owner}; package-owned files are never taken over"
        elif ! cpb_trusted_exec "${fpm}" -v; then
            if [[ "${CPB_EV}" == untrusted ]]; then
                cpb_find FAIL target.state untrusted "${CPB_TRUST_DETAIL}: ${fpm} not executed, so the installation state cannot be classified"
                return 0
            fi
            class=INCONSISTENT reason="${fpm} does not run (-v exit ${CPB_RC}: ${CPB_ERR%%$'\n'*}): a broken installation, never promoted to last known good"
        elif [[ ! "${CPB_OUT}" =~ ^PHP\ ([${CPB_DIGIT}]+\.[${CPB_DIGIT}]+)(\.[${CPB_DIGIT}]+) ]]; then
            class=INCONSISTENT reason="${fpm} -v printed no PHP version"
        else
            local minor="${BASH_REMATCH[1]}"
            version="PHP ${minor}${BASH_REMATCH[2]}"
            cpb_state target.version "${version}"
            if [[ "${minor}" != "${want}" ]]; then
                class=INCONSISTENT reason="${version} at ${prefix} but the target is ${want}"
            else
                case "${MF_RESULT}" in
                match) class=EXISTING_MANAGED_BUILD reason="${MF_COUNT} files match the builder manifest ${mfile}" ;;
                mismatch) class=INCONSISTENT reason="the builder manifest does not match: ${MF_DETAIL}" ;;
                malformed) class=INCONSISTENT reason="the builder manifest ${mfile} is malformed (${MF_DETAIL})" ;;
                absent | denied)
                    if [[ -e "$(cpb_host_path "$(cpb_get PHP_FPM_POOL_DIR)/cwpsvc.conf")" || -e "$(cpb_host_path "$(cpb_get PHP_FPM_POOL_DIR)/users.conf")" ]]; then
                        class=EXISTING_CWP_BUILD reason="runnable, CWP selector configuration (users.conf, cwpsvc.conf), no builder manifest"
                    else
                        class=EXISTING_CUSTOM_BUILD reason="runnable, neither CWP traces nor a builder manifest"
                    fi
                    ;;
                *) class=EXISTING_CUSTOM_BUILD reason="runnable; the manifest could not be verified (${MF_RESULT})" provisional=1 ;;
                esac
            fi
        fi
    fi
    case "${class}" in
    PARTIAL_INSTALL | INCONSISTENT) status=MANUAL ev=incompatible ;;
    esac
    [[ "${class}" != PARTIAL_INSTALL ]] || ev=present
    local msg="${class}: ${reason}"
    [[ -z "${version}" ]] || msg+="; ${version}"
    msg+="; unit ${svc}.service ${unit}; ${sockets} sockets"
    if [[ -n "${provisional}" && "${status}" == PASS ]]; then
        status=UNVERIFIED ev="$(cpb_is_root && echo denied || echo unprivileged)"
        msg="provisional ${msg}; journal or manifest evidence unreadable"
    fi
    cpb_state target.state "${class}"
    cpb_find "${status}" target.state "${ev}" "${msg}"
}
