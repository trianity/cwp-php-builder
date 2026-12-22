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
# Every permitted transition of architecture §13.1 ("from>to"). The same
# state machine applies to every operation until P11A defines more.
readonly CPB_JOURNAL_NEXT=' locked>inventoried inventoried>suspended suspended>drained suspended>resuming_abort drained>stopped drained>resuming_abort stopped>swapped_old stopped>rolling_back swapped_old>swapped_new swapped_old>rolling_back swapped_new>started swapped_new>rolling_back started>verified started>rolling_back verified>resumed resumed>completed resumed>app_recovery_failed resuming_abort>aborted rolling_back>rolled_back rolling_back>rollback_failed '
readonly CPB_JOURNAL_NAME_RE="^[${CPB_ALNUM}][${CPB_ALNUM}._-]{0,100}\$"
readonly CPB_JOURNAL_MAX_BYTES=1048576

CPB_JOURNAL_OPEN=() CPB_JOURNAL_EV=ok CPB_TREES_NEW=()

# Journal grammar (CR-P04-003, P04-A2). The approved format for the
# mutating phases; every byte of a journal is accounted for:
#   journal   = header state-log
#   header    = "operation=" OPERATION LF [ "build=" BUILD LF ]
#   state-log = "state=locked" LF { "state=" STATE LF }
#   OPERATION = "activate" | "rollback" | "recover"   (the whole value)
#   BUILD     = 12 to 64 lowercase hexadecimal digits
#   STATE     = one of CPB_JOURNAL_STATES
# Every state after the first follows a transition of CPB_JOURNAL_NEXT
# (architecture §13.1), and nothing at all follows a terminal state
# (completed, rolled_back, aborted, rollback_failed,
# app_recovery_failed): a terminal state never hides later records. The
# whole file ends with LF and is at most 1 MiB without NUL bytes. A later
# phase that needs more records extends this grammar explicitly.
readonly CPB_JOURNAL_TERMINAL=' completed rolled_back aborted rollback_failed app_recovery_failed '

# _cpb_journal_parse <host file>: validate one journal against the
# grammar. Sets JR_PROBLEM (empty when valid), JR_OP, JR_BUILD and JR_LAST
# (the last valid state). Never changes the file and never skips a record.
_cpb_journal_parse() {
    local f="$1" content size n=0 line key value prev='' phase=start
    local -a records=()
    JR_PROBLEM='' JR_OP='' JR_BUILD='' JR_LAST=''
    size="$(stat -c %s -- "${f}")" || size=''
    if [[ ! "${size}" =~ ^[${CPB_DIGIT}]{1,12}$ ]]; then
        JR_PROBLEM='its size cannot be read'
        return 0
    fi
    size=$((10#${size}))
    if ((size == 0)); then
        JR_PROBLEM='empty journal: an operation began without a confirmed state'
        return 0
    fi
    if ((size > CPB_JOURNAL_MAX_BYTES)); then
        JR_PROBLEM="unexpectedly large journal (${size} bytes)"
        return 0
    fi
    IFS= read -r -d '' content <"${f}" 2>/dev/null || :
    if ((${#content} != size)); then
        JR_PROBLEM='a NUL byte or unreadable content in the journal'
        return 0
    fi
    if [[ "${content}" != *$'\n' ]]; then
        JR_PROBLEM='incomplete final record (torn write): the last record has no line end'
        return 0
    fi
    mapfile -t records <<<"${content%$'\n'}"
    for line in "${records[@]}"; do
        n=$((n + 1))
        if [[ "${phase}" == terminal ]]; then
            JR_PROBLEM="record ${n} recorded after the terminal state ${prev}: contradictory end"
            return 0
        fi
        if [[ ! "${line}" =~ ^([${CPB_LOWER}_]{1,32})=(.*)$ ]]; then
            JR_PROBLEM="malformed record ${n}"
            return 0
        fi
        key="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
        case "${phase}:${key}" in
        start:operation)
            if [[ ! "${value}" =~ ^(activate|rollback|recover)$ ]]; then
                if [[ "${value}" =~ ^[${CPB_LOWER}_]{1,32}$ ]]; then
                    JR_PROBLEM="unknown operation ${value} in record ${n}"
                else
                    JR_PROBLEM="malformed operation in record ${n} (exactly one of activate, rollback, recover)"
                fi
                return 0
            fi
            JR_OP="${value}" phase=header
            ;;
        start:*)
            JR_PROBLEM="no operation record before record ${n} (${key}): the journal must start with operation="
            return 0
            ;;
        header:build)
            if [[ ! "${value}" =~ ^[0123456789abcdef]{12,64}$ ]]; then
                JR_PROBLEM="malformed build record ${n}"
                return 0
            fi
            JR_BUILD="${value}" phase=build
            ;;
        header:operation | build:operation | states:operation)
            JR_PROBLEM="duplicate or contradictory operation records (record ${n})"
            return 0
            ;;
        build:build | states:build)
            JR_PROBLEM="build record ${n} outside the header: duplicate or misplaced build"
            return 0
            ;;
        header:state | build:state | states:state)
            if [[ "${CPB_JOURNAL_STATES}" != *" ${value} "* ]]; then
                if [[ "${value}" =~ ^[${CPB_LOWER}_]{1,32}$ ]]; then
                    JR_PROBLEM="unknown state ${value} in record ${n}"
                else
                    JR_PROBLEM="malformed state in record ${n}"
                fi
                return 0
            fi
            if [[ -z "${prev}" ]]; then
                if [[ "${value}" != locked ]]; then
                    JR_PROBLEM="the journal does not start with state=locked (first state ${value})"
                    return 0
                fi
            elif [[ "${CPB_JOURNAL_NEXT}" != *" ${prev}>${value} "* ]]; then
                JR_PROBLEM="impossible transition ${prev} -> ${value} in record ${n}"
                return 0
            fi
            prev="${value}" JR_LAST="${value}" phase=states
            [[ "${CPB_JOURNAL_TERMINAL}" != *" ${value} "* ]] || phase=terminal
            ;;
        *)
            JR_PROBLEM="unknown record ${key} in record ${n}"
            return 0
            ;;
        esac
    done
    [[ -n "${JR_LAST}" ]] || JR_PROBLEM='no recorded state'
}

# _cpb_recovery_journals: unfinished or inconsistent operations are manual
# work (exit 10); journals that cannot be read are missing required
# evidence (exit 2). Every entry of the journal directory counts, hidden
# ones included; nothing is changed.
_cpb_recovery_journals() {
    local dir="${CPB_STATE_DIR}/journal" h f id finished=0 shown
    local -a entries=()
    h="$(cpb_host_path "${dir}")"
    CPB_JOURNAL_OPEN=() CPB_JOURNAL_EV=ok
    if [[ -L "${h}" || (-e "${h}" && ! -d "${h}") ]]; then
        CPB_JOURNAL_OPEN+=(journal-directory)
        cpb_find MANUAL recovery.journals malformed "${dir} is not a plain directory (a symbolic link or another object): the operation state cannot be established; inspect it before any further operation"
        return 0
    fi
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
    for f in "${h}"/* "${h}"/.[!.]* "${h}"/..?*; do
        [[ -e "${f}" || -L "${f}" ]] && entries+=("${f}")
    done
    for f in "${entries[@]}"; do
        id="${f##*/}"
        if [[ ! "${id}" =~ ${CPB_JOURNAL_NAME_RE} ]]; then
            # an id that cannot be named safely in the report (CR-P04-016 is
            # the general encoding of names; here it must never hide work)
            shown="$(_cpb_log_sanitize "${id}")"
            CPB_JOURNAL_OPEN+=(unnamed)
            cpb_find MANUAL recovery.journal malformed "journal entry with an unexpected name '${shown}' in ${dir}: inspect it before any further operation"
            continue
        fi
        if [[ -L "${f}" || ! -f "${f}" ]]; then
            CPB_JOURNAL_OPEN+=("${id}")
            cpb_find MANUAL "recovery.journal:${id}" malformed "${dir}/${id} is not a regular file: inspect it before any further operation"
            continue
        fi
        if [[ ! -r "${f}" ]]; then
            CPB_JOURNAL_EV=denied
            cpb_find UNVERIFIED "recovery.journal:${id}" denied "journal ${id} cannot be read: its operation is unverified, not assumed finished"
            continue
        fi
        _cpb_journal_parse "${f}"
        if [[ -n "${JR_PROBLEM}" ]]; then
            CPB_JOURNAL_OPEN+=("${id}")
            cpb_state "recovery.journal.${id}" "${JR_OP:-unknown} invalid after ${JR_LAST:-no state}"
            cpb_find MANUAL "recovery.journal:${id}" malformed "journal ${id}: ${JR_PROBLEM}; the operation cannot be reconstructed (last valid state ${JR_LAST:-none}); inspect it before any further operation; check changes nothing"
        elif [[ "${CPB_JOURNAL_FINISHED}" == *" ${JR_LAST} "* ]]; then
            finished=$((finished + 1))
            cpb_state "recovery.journal.${id}" "${JR_OP} ${JR_LAST}"
        else
            CPB_JOURNAL_OPEN+=("${id}")
            cpb_state "recovery.journal.${id}" "${JR_OP} ${JR_LAST}"
            cpb_find MANUAL "recovery.journal:${id}" present "unfinished ${JR_OP}${JR_BUILD:+ of build ${JR_BUILD}} at state ${JR_LAST}: run recover (P11A) or the documented manual recovery; check changes nothing"
        fi
    done
    cpb_find INFO recovery.journals ok "${finished} finished, ${#CPB_JOURNAL_OPEN[@]} unfinished or inconsistent in ${dir}"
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
        if [[ ! "${name}" =~ ${CPB_JOURNAL_NAME_RE} ]]; then
            # counted under a fixed ID, never dropped (CR-P04-005)
            cpb_find WARN recovery.tree malformed "a tree next to ${prefix} has an unusual name ($(cpb_sanitize "${name}")): kept for the operator, never activated"
            continue
        fi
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
    # a file that exists but could not be hashed is unverified, never a
    # mismatch; a missing or differing file is a confirmed contradiction
    # (CR-P04A-002)
    local -a diff=() unread=()
    for path in "${paths[@]}"; do
        if [[ -z "${got[${path}]:-}" ]]; then
            if [[ -e "$(cpb_host_path "${path}")" || -L "$(cpb_host_path "${path}")" ]]; then
                unread+=("${path}")
            else
                diff+=("${path}")
            fi
        elif [[ "${got[${path}]}" != "${want[${path}]}" ]]; then
            diff+=("${path}")
        fi
    done
    if ((${#diff[@]} > 0)); then
        MF_RESULT=mismatch
        MF_DETAIL="${#diff[@]} of ${MF_COUNT} files differ or are missing: ${diff[*]:0:5}"
    elif ((${#unread[@]} > 0)); then
        MF_RESULT=unverified
        MF_DETAIL="${#unread[@]} of ${MF_COUNT} files could not be read: ${unread[*]:0:5}"
    else
        MF_RESULT=match
    fi
}

# _cpb_target_usable <fpm>: passive usability of the runtime, without
# executing it (CR-P04A-001). USE is usable (passively consistent, never
# "functionally validated": check executes no program), unusable
# (confirmed: not a regular file, no execute permission, unsafe owner or
# mode of the file or of a directory above it, a noexec mount) or
# unverified (evidence missing or unreadable); USE_DETAIL says why.
_cpb_target_usable() {
    local fpm="$1" comp='' part uid mode type opts
    local -a parts=()
    USE=usable USE_DETAIL=''
    IFS=/ read -r -a parts <<<"${fpm#/}"
    for part in '' "${parts[@]}"; do
        [[ -n "${part}" || -z "${comp}" ]] || continue
        comp="${comp%/}/${part}"
        if ! cpb_capture stat -c '%u|%a|%F' -- "${comp}"; then
            USE=unverified USE_DETAIL="${comp} cannot be examined ($(cpb_obs_detail))"
            return 0
        fi
        IFS='|' read -r uid mode type <<<"${CPB_OUT%%$'\n'*}"
        if [[ ! "${uid}" =~ ^[${CPB_DIGIT}]{1,10}$ || ! "${mode}" =~ ^[0-7]{1,4}$ ]]; then
            USE=unverified USE_DETAIL="${comp}: unexpected stat output"
            return 0
        fi
        if [[ "${comp}" == "${fpm}" ]]; then
            if [[ "${type}" != 'regular file' ]]; then
                USE=unusable USE_DETAIL="${fpm} is a ${type}, not a regular file"
            elif ((! (8#${mode} & 8#111))); then
                USE=unusable USE_DETAIL="${fpm} has no execute permission (mode ${mode})"
            elif [[ "${uid}" != 0 ]]; then
                USE=unusable USE_DETAIL="${fpm} is owned by UID ${uid}, not by root"
            elif ((8#${mode} & 8#022)); then
                USE=unusable USE_DETAIL="${fpm} is writable by group or others (mode ${mode})"
            fi
            [[ "${USE}" == usable ]] || return 0
        elif [[ "${type}" == 'symbolic link' ]]; then
            USE=unverified USE_DETAIL="${comp} is a symbolic link: the path of ${fpm} is not established passively"
            return 0
        elif [[ "${type}" != directory ]]; then
            USE=unusable USE_DETAIL="${comp} is not a directory (${type})"
            return 0
        elif [[ "${uid}" != 0 ]]; then
            USE=unusable USE_DETAIL="${comp} above the runtime is owned by UID ${uid}, not by root"
            return 0
        elif ((8#${mode} & 8#022)) && ! ((8#${mode} & 8#1000)); then
            USE=unusable USE_DETAIL="${comp} above the runtime is writable by group or others (mode ${mode})"
            return 0
        fi
    done
    if ! cpb_capture findmnt -n -r -o TARGET,SOURCE,FSTYPE,OPTIONS,MAJ:MIN -T "${fpm}"; then
        USE=unverified USE_DETAIL="the mount of ${fpm} cannot be read ($(cpb_obs_detail))"
        return 0
    fi
    read -r _ _ _ opts _ <<<"${CPB_OUT%%$'\n'*}"
    if [[ -z "${opts}" ]]; then
        USE=unverified USE_DETAIL="the mount of ${fpm}: unexpected findmnt output"
    elif [[ ",${opts}," == *,noexec,* ]]; then
        USE=unusable USE_DETAIL="${fpm} is on a noexec mount (${opts})"
    fi
}

# _cpb_target_running <fpm> <MainPID>: passive proof that <fpm> runs: the
# unit's master process executes exactly that file (not a deleted one).
_cpb_target_running() {
    local fpm="$1" pid="$2"
    [[ "${pid}" =~ ^[1-9][${CPB_DIGIT}]{0,9}$ ]] || return 1
    cpb_capture readlink -- "/proc/${pid}/exe" || return 1
    [[ "${CPB_OUT%%$'\n'*}" == "${fpm}" ]]
}

# cpb_target_discover: classify the target as one of the seven states.
cpb_target_discover() {
    local prefix dir svc fpm class='' reason='' status=PASS ev=ok version='' want unit='not loaded'
    local load='' active='' sockets=0 s provisional='' mainpid='' unproven=''
    local -a configs=()
    prefix="$(cpb_get PHP_PREFIX)" svc="$(cpb_get PHP_SERVICE)"
    dir="${prefix%/*}" fpm="${prefix}/sbin/php-fpm"
    want="${CPB_TARGET_VERSION%.*}"

    if cpb_capture systemctl show -p LoadState,ActiveState,FragmentPath,MainPID -- "${svc}.service"; then
        load="$(sed -n 's/^LoadState=//p' <<<"${CPB_OUT}")" active="$(sed -n 's/^ActiveState=//p' <<<"${CPB_OUT}")"
        mainpid="$(sed -n 's/^MainPID=//p' <<<"${CPB_OUT}")"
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
        local owner='' known=0
        if cpb_capture rpm -qf --qf '%{NAME}\n' -- "${fpm}"; then owner="${CPB_OUT%%$'\n'*}"; fi
        # passive (CR-P04-001): the runtime is never executed
        if cpb_php_build_info "${fpm}"; then
            known=1 version="PHP ${PB_VERSION} (${PB_SOURCE})"
            cpb_state target.version "PHP ${PB_VERSION}"
        fi
        _cpb_target_usable "${fpm}"
        # confirmed contradictions first, whatever the version evidence
        # (CR-P04A-002): a version that cannot be read never hides them
        if [[ -n "${owner}" ]]; then
            class=INCONSISTENT reason="${fpm} is owned by the package ${owner}; package-owned files are never taken over"
        elif [[ "${MF_RESULT}" == mismatch ]]; then
            class=INCONSISTENT reason="the builder manifest does not match: ${MF_DETAIL}"
        elif [[ "${MF_RESULT}" == malformed ]]; then
            class=INCONSISTENT reason="the builder manifest ${mfile} is malformed (${MF_DETAIL})"
        elif [[ "${USE}" == unusable ]]; then
            class=INCONSISTENT reason="the runtime is not usable: ${USE_DETAIL} (found without executing it)"
        elif ((known == 0)); then
            cpb_state target.state UNKNOWN
            cpb_find UNVERIFIED target.state "$([[ "${PB_EV}" == absent ]] && echo insufficient || echo "${PB_EV}")" \
                "runtime ${fpm} present, but its version is not established passively: no readable ${prefix}/bin/php-config or php_version.h (check executes no program), so the installation state cannot be classified; manifest ${MF_RESULT}${USE_DETAIL:+; ${USE_DETAIL}}"
            return 0
        elif [[ "${PB_VERSION%.*}" != "${want}" ]]; then
            class=INCONSISTENT reason="${version} at ${prefix} but the target is ${want}"
        else
            case "${MF_RESULT}" in
            match) class=EXISTING_MANAGED_BUILD reason="${MF_COUNT} files match the builder manifest ${mfile}" ;;
            absent | denied)
                _cpb_target_running "${fpm}" "${mainpid}" || unproven=1
                if [[ -e "$(cpb_host_path "$(cpb_get PHP_FPM_POOL_DIR)/cwpsvc.conf")" || -e "$(cpb_host_path "$(cpb_get PHP_FPM_POOL_DIR)/users.conf")" ]]; then
                    class=EXISTING_CWP_BUILD reason="CWP selector configuration (users.conf, cwpsvc.conf), no builder manifest"
                else
                    class=EXISTING_CUSTOM_BUILD reason="neither CWP traces nor a builder manifest"
                fi
                if [[ -n "${unproven}" ]]; then
                    reason+="; runnable not established passively: no matching manifest and no running master of ${fpm} (check executes no program)"
                else
                    reason+="; runnable: master process ${mainpid} runs ${fpm}"
                fi
                ;;
            *) class=EXISTING_CUSTOM_BUILD reason="the manifest could not be verified (${MF_RESULT}${MF_DETAIL:+: ${MF_DETAIL}})" provisional=1 ;;
            esac
            if [[ "${USE}" == unverified ]]; then
                reason+="; usability unverified: ${USE_DETAIL}"
                unproven=1
            elif [[ "${class}" == EXISTING_* ]]; then
                reason+="; passively consistent (type, permissions, owner, path and mount), not functionally validated"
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
    elif [[ -n "${unproven}" && "${status}" == PASS ]]; then
        status=UNVERIFIED ev=insufficient
        msg="provisional ${msg}"
    fi
    cpb_state target.state "${class}"
    cpb_find "${status}" target.state "${ev}" "${msg}"
}
