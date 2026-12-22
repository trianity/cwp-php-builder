# Discovery: filesystems and storage of every write location (AC-52,
# dependency-strategy §11, el9-integration §5.1, P04 Decisions 2 and 4).
# shellcheck shell=bash
#
# Locations: state (logs, journal, manifests, builds, backups), cache,
# workspace (default <state>/work, or --workspace) and candidate (the
# directory of the live prefix, where candidate, previous and failed trees
# are created so that activation is a rename). Each is inspected on its own,
# at its nearest existing parent when absent; nothing is ever created.
#
# Capability (Decision 2): no probe file is written. Write and execute are
#   DENIED      when evidence forbids them (read-only or noexec mount,
#               immutable attribute),
#   VERIFIED    for root only when every inspected restriction is absent
#               (mount options, attributes, SELinux not Enforcing, and for
#               execution no active fapolicyd),
#   UNVERIFIED  otherwise (unprivileged, Enforcing, unknown evidence).
# Root bypasses permission bits and ACLs, so mode bits never prove a
# capability. The build phase performs the active write and execution
# probes before compiling.
#
# Peak need per filesystem: the needs of the locations on one device are
# summed once, plus a margin. Space already occupied (for example the live
# installation, which becomes the previous tree) is not counted again. The
# figures are estimates for an 8.5 build, to be replaced by measurements
# from P05 and P06.

declare -grA CPB_NEED_MIB=([state]=64 [cache]=64 [workspace]=3072 [candidate]=1024)
declare -grA CPB_NEED_INODES=([state]=2000 [cache]=200 [workspace]=150000 [candidate]=40000)
readonly CPB_NEED_MARGIN_PCT=20
readonly -a CPB_FS_ROLES=(state cache workspace candidate)
readonly CPB_QUOTA_OPT_RE=',(quota|usrquota|grpquota|prjquota|uquota|gquota|pquota|uqnoenforce|gqnoenforce|usrjquota=[^,]*|grpjquota=[^,]*),'

declare -gA CPB_FS_DEV=()
declare -gA CPB_DEV_ROLES=() CPB_DEV_AVAIL=() CPB_DEV_IAVAIL=() CPB_DEV_EV=() CPB_DEV_OPTS=() CPB_DEV_SOURCE=()
CPB_DEV_ORDER=() CPB_FAPOLICYD=''

# _cpb_fs_nearest <path>: NEAREST (existing path or the path itself) and
# NEAREST_EV (ok or denied).
_cpb_fs_nearest() {
    local p="$1"
    NEAREST_EV=ok
    while [[ "${p}" != / ]]; do
        if [[ -e "$(cpb_host_path "${p}")" || -L "$(cpb_host_path "${p}")" ]]; then
            NEAREST="${p}"
            return 0
        fi
        local parent="${p%/*}"
        [[ -n "${parent}" ]] || parent=/
        if [[ -e "$(cpb_host_path "${parent}")" && ! -x "$(cpb_host_path "${parent}")" ]]; then
            NEAREST="${parent}" NEAREST_EV=denied
            return 0
        fi
        p="${parent}"
    done
    NEAREST=/
}

# _cpb_fs_safety <path> <nearest>: SAFETY (empty when safe) for every
# existing component up to <nearest>.
_cpb_fs_safety() {
    local path="$1" nearest="$2" comp='' part owner mode type parent_wr=0
    local -a parts
    SAFETY=''
    IFS=/ read -r -a parts <<<"${nearest#/}"
    for part in / "${parts[@]}"; do
        [[ -n "${part}" ]] || continue
        if [[ "${part}" == / ]]; then comp=/; else comp="${comp%/}/${part}"; fi
        if ! cpb_capture stat -c '%u|%a|%F' -- "${comp}"; then
            SAFETY="${comp}: ownership cannot be established (${CPB_EV})"
            return 0
        fi
        IFS='|' read -r owner mode type <<<"${CPB_OUT}"
        if [[ ! "${owner}" =~ ^[${CPB_DIGIT}]+$ || ! "${mode}" =~ ^[0-7]{3,4}$ ]]; then
            SAFETY="${comp}: malformed stat output"
            return 0
        fi
        if [[ "${type}" == 'symbolic link' ]]; then
            if [[ "${owner}" != 0 ]]; then
                SAFETY="symbolic link ${comp} is not owned by root"
            elif ((parent_wr)); then
                SAFETY="symbolic link ${comp} is in a directory writable by others"
            fi
            [[ -z "${SAFETY}" ]] || return 0
            parent_wr=0
            continue
        fi
        if [[ "${owner}" != 0 ]]; then
            SAFETY="${comp} is not owned by root"
            return 0
        fi
        if ((8#${mode} & 8#022)); then
            if ((8#${mode} & 8#1000)) && [[ "${comp}" != "${nearest}" ]]; then
                parent_wr=1
                continue
            fi
            if ((8#${mode} & 8#1000)); then
                SAFETY="${path} is absent below the world-writable directory ${comp}: another user could create it first"
            else
                SAFETY="${comp} is writable by group or others"
            fi
            return 0
        fi
        parent_wr=0
    done
}

# _cpb_fs_overlap <a> <b>: equal, or one inside the other.
_cpb_fs_overlap() {
    [[ "$1" == "$2" || "$1" == "$2/"* || "$2" == "$1/"* ]]
}

# _cpb_fs_workspace_rules <workspace>: WS_PROBLEM for a workspace that
# would overlap a location it must not move or touch.
_cpb_fs_workspace_rules() {
    local ws="$1" p target
    WS_PROBLEM=''
    target="$(cpb_get PHP_PREFIX)"
    for p in "${target%/*}" "${CPB_STATE_DIR}/journal" "${CPB_STATE_DIR}/builds" "${CPB_STATE_DIR}/manifests" \
        "${CPB_STATE_DIR}/backups" "${CPB_STATE_DIR}/logs" "${CPB_STATE_DIR}/cache" "${CPB_STATE_DIR}/lock" /proc /sys /dev /run; do
        if _cpb_fs_overlap "${ws}" "${p}"; then
            WS_PROBLEM="the workspace ${ws} overlaps ${p}"
            return 0
        fi
    done
    if [[ "${ws}" == "${CPB_STATE_DIR}" || "${CPB_STATE_DIR}" == "${ws}/"* ]]; then
        WS_PROBLEM="the workspace ${ws} overlaps the state directory ${CPB_STATE_DIR}"
        return 0
    fi
    if [[ -e "$(cpb_host_path "${ws}")" ]]; then
        if [[ ! -d "$(cpb_host_path "${ws}")" ]]; then
            WS_PROBLEM="${ws} exists and is not a directory"
        elif cpb_capture rpm -qf --qf '%{NAME}\n' -- "${ws}"; then
            WS_PROBLEM="${ws} is owned by the package ${CPB_OUT%%$'\n'*}; the workspace must be builder-owned"
        fi
    fi
}

_cpb_fs_fapolicyd() {
    [[ -z "${CPB_FAPOLICYD}" ]] || return 0
    if cpb_capture systemctl show -p ActiveState -- fapolicyd.service; then
        if [[ "${CPB_OUT}" == *ActiveState=active* ]]; then CPB_FAPOLICYD=active; else CPB_FAPOLICYD=inactive; fi
    else
        CPB_FAPOLICYD=unknown
    fi
}

# _cpb_fs_location <role> <path>
_cpb_fs_location() {
    local role="$1" path="$2" where target source fstype options dev write exec status ev msg
    local needs_exec=0 immutable='' attrs=ok
    [[ "${role}" == workspace || "${role}" == candidate ]] && needs_exec=1
    cpb_state "fs.${role}.path" "${path}"
    _cpb_fs_nearest "${path}"
    where="${path}"
    [[ "${NEAREST}" == "${path}" ]] || where="${path} (absent; nearest existing parent ${NEAREST})"
    [[ "${NEAREST}" == "${path}" ]] || cpb_state "fs.${role}.nearest" "${NEAREST}"
    if [[ "${NEAREST_EV}" == denied ]]; then
        cpb_find UNVERIFIED "fs.${role}" denied "${where}: the parent cannot be searched"
        return 0
    fi
    _cpb_fs_safety "${path}" "${NEAREST}"
    WS_PROBLEM=''
    [[ "${role}" != workspace ]] || _cpb_fs_workspace_rules "${path}"
    if ! cpb_capture findmnt -n -r -o TARGET,SOURCE,FSTYPE,OPTIONS,MAJ:MIN -T "${NEAREST}"; then
        cpb_find FAIL "fs.${role}" "$([[ "${CPB_EV}" == tool-missing ]] && echo tool-missing || echo insufficient)" \
            "${where}: filesystem identity unknown (findmnt)"
        return 0
    fi
    read -r target source fstype options dev _ <<<"${CPB_OUT%%$'\n'*}"
    if [[ -z "${dev}" || ! "${dev}" =~ ^[${CPB_DIGIT}]+:[${CPB_DIGIT}]+$ ]]; then
        cpb_find FAIL "fs.${role}" malformed "${where}: unexpected findmnt output"
        return 0
    fi
    target="${target//\\x20/ }"
    CPB_FS_DEV[${role}]="${dev}"
    cpb_state "fs.${role}.dev" "${dev} ${fstype} ${target}"
    cpb_state "fs.${role}.options" "${options}"
    _cpb_fs_account "${role}" "${dev}" "${NEAREST}" "${source}" "${options}"

    # attributes of the nearest existing directory
    if cpb_capture lsattr -d -- "${NEAREST}"; then
        [[ "${CPB_OUT%% *}" == *i* ]] && immutable="${NEAREST}"
    else
        attrs=unknown
    fi
    # write
    if [[ ",${options}," == *,ro,* ]]; then
        write='DENIED (read-only mount)'
    elif [[ -n "${immutable}" ]]; then
        write="DENIED (immutable attribute on ${immutable})"
    elif ! cpb_is_root; then
        write='UNVERIFIED (unprivileged)'
    elif [[ "${CPB_SELINUX_MODE}" == Enforcing ]]; then
        write='UNVERIFIED (SELinux Enforcing)'
    elif [[ -z "${CPB_SELINUX_MODE}" ]]; then
        write='UNVERIFIED (SELinux mode unknown)'
    elif [[ "${attrs}" != ok ]]; then
        write='UNVERIFIED (file attributes unknown)'
    else
        write=VERIFIED
    fi
    exec='not needed'
    if ((needs_exec)); then
        _cpb_fs_fapolicyd
        if [[ ",${options}," == *,noexec,* ]]; then
            exec='DENIED (noexec)'
        elif ! cpb_is_root; then
            exec='UNVERIFIED (unprivileged)'
        elif [[ "${CPB_SELINUX_MODE}" == Enforcing ]]; then
            exec='UNVERIFIED (SELinux Enforcing)'
        elif [[ -z "${CPB_SELINUX_MODE}" ]]; then
            exec='UNVERIFIED (SELinux mode unknown)'
        elif [[ "${CPB_FAPOLICYD}" == active ]]; then
            exec='UNVERIFIED (fapolicyd active)'
        elif [[ "${CPB_FAPOLICYD}" != inactive ]]; then
            exec='UNVERIFIED (fapolicyd state unknown)'
        else
            exec=VERIFIED
        fi
    fi
    if [[ -n "${CPB_SELINUX_MODE}" && "${CPB_SELINUX_MODE}" != Disabled ]]; then
        if cpb_capture matchpathcon -n -- "${path}"; then
            cpb_state "fs.${role}.selinux_expected" "${CPB_OUT%%$'\n'*}"
        fi
        if cpb_capture stat -c %C -- "${NEAREST}"; then
            cpb_state "fs.${role}.selinux_nearest" "${CPB_OUT%%$'\n'*}"
        fi
    fi

    msg="${where} on ${target} ${fstype} ${source} dev ${dev} (${options}): write ${write}, exec ${exec}"
    status=PASS ev=ok
    local level=''
    if [[ -n "${SAFETY}" ]]; then
        status=FAIL ev=incompatible msg="${where}: unsafe path: ${SAFETY}"
    elif [[ -n "${WS_PROBLEM}" ]]; then
        status=FAIL ev=incompatible msg="${WS_PROBLEM}; choose another workspace with --workspace <dir>"
    elif [[ "${write}" == DENIED* || "${exec}" == DENIED* ]]; then
        status=FAIL ev=incompatible
        [[ "${role}" != workspace ]] || msg+='; choose another workspace with --workspace <dir>'
    elif [[ "${write}" == UNVERIFIED* || "${exec}" == UNVERIFIED* ]]; then
        # identity, safety and capacity are known; only the capability is
        # not provable without a probe file, which P04-D2 defers to the
        # active probes of the build phase
        status=UNVERIFIED ev=insufficient level=deferred
        cpb_is_root || ev=unprivileged
    fi
    CPB_FIND_LEVEL="${level}" cpb_find "${status}" "fs.${role}" "${ev}" "${msg}"
}

# _cpb_fs_account <role> <dev> <nearest> <source> <options>: remember the
# role on its device and read the free space once per device.
_cpb_fs_account() {
    local role="$1" dev="$2" nearest="$3" line
    if [[ -z "${CPB_DEV_ROLES[${dev}]+set}" ]]; then
        CPB_DEV_ORDER+=("${dev}")
        CPB_DEV_ROLES[${dev}]='' CPB_DEV_SOURCE[${dev}]="$4" CPB_DEV_OPTS[${dev}]="$5"
        if cpb_capture df -B1 --output=size,avail,itotal,iavail -- "${nearest}"; then
            line="$(sed -n 2p <<<"${CPB_OUT}")"
            # at most 18 digits (no overflow), always decimal: a leading
            # zero is never octal (CR-P04-005)
            if [[ "${line}" =~ ^[[:space:]]*([${CPB_DIGIT}]{1,18})[[:space:]]+([${CPB_DIGIT}]{1,18})[[:space:]]+([${CPB_DIGIT}]{1,18}|-)[[:space:]]+([${CPB_DIGIT}]{1,18}|-)[[:space:]]*$ ]]; then
                CPB_DEV_AVAIL[${dev}]="$((10#${BASH_REMATCH[2]}))" CPB_DEV_IAVAIL[${dev}]=-
                [[ "${BASH_REMATCH[4]}" == - ]] || CPB_DEV_IAVAIL[${dev}]="$((10#${BASH_REMATCH[4]}))"
                CPB_DEV_EV[${dev}]=ok
            else
                CPB_DEV_EV[${dev}]=malformed
            fi
        else
            CPB_DEV_EV[${dev}]="${CPB_EV}"
            [[ "${CPB_EV}" == tool-missing ]] || CPB_DEV_EV[${dev}]=insufficient
        fi
    fi
    CPB_DEV_ROLES[${dev}]+="${CPB_DEV_ROLES[${dev}]:+, }${role}"
}

# _cpb_fs_need <dev>: NEED_MIB and NEED_INODES with the margin.
_cpb_fs_need() {
    local role mib=0 inodes=0
    local -a roles
    IFS=', ' read -r -a roles <<<"${CPB_DEV_ROLES[$1]}"
    for role in "${roles[@]}"; do
        [[ -n "${role}" ]] || continue
        mib=$((mib + CPB_NEED_MIB[${role}]))
        inodes=$((inodes + CPB_NEED_INODES[${role}]))
    done
    NEED_MIB=$((mib * (100 + CPB_NEED_MARGIN_PCT) / 100))
    NEED_INODES=$((inodes * (100 + CPB_NEED_MARGIN_PCT) / 100))
}

_cpb_fs_capacity() {
    local dev avail_mib iavail problems
    for dev in "${CPB_DEV_ORDER[@]}"; do
        _cpb_fs_need "${dev}"
        local what="need ${NEED_MIB} MiB and ${NEED_INODES} inodes for ${CPB_DEV_ROLES[${dev}]} (+${CPB_NEED_MARGIN_PCT}% margin; estimates until P05 measures a build)"
        if [[ "${CPB_DEV_EV[${dev}]}" != ok ]]; then
            cpb_find FAIL "fs.capacity:${dev}" "${CPB_DEV_EV[${dev}]}" "${what}; free space unknown (df)"
            continue
        fi
        avail_mib=$((CPB_DEV_AVAIL[${dev}] / 1048576))
        iavail="${CPB_DEV_IAVAIL[${dev}]}"
        cpb_state "fs.dev:${dev}.available_mib" "${avail_mib}" volatile
        problems=''
        ((avail_mib >= NEED_MIB)) ||
            problems+="insufficient storage: available ${avail_mib} MiB, shortfall $((NEED_MIB - avail_mib)) MiB; "
        if [[ "${iavail}" != - ]] && ((iavail < NEED_INODES)); then
            problems+="inode shortfall: available ${iavail} inodes, shortfall $((NEED_INODES - iavail)); "
        fi
        if [[ -n "${problems}" ]]; then
            cpb_find FAIL "fs.capacity:${dev}" insufficient "${what}; ${problems%; }"
        else
            cpb_find PASS "fs.capacity:${dev}" ok "${what}; available ${avail_mib} MiB and ${iavail} inodes"
        fi
        _cpb_fs_quota "${dev}"
    done
}

# _cpb_fs_quota <dev>: root's user and group quotas on that filesystem.
_cpb_fs_quota() {
    local dev="$1" opts=",${CPB_DEV_OPTS[$1]}," kind flag line problems='' f malformed=0
    local -a fields
    [[ "${opts}" =~ ${CPB_QUOTA_OPT_RE} ]] || return 0
    local enabled="${BASH_REMATCH[1]}"
    if ! cpb_is_root; then
        cpb_find UNVERIFIED "fs.quota:${dev}" unprivileged "quotas enabled (${enabled}); root's limits are not readable without root"
        return 0
    fi
    for kind in user group; do
        flag=-u
        [[ "${kind}" == group ]] && flag=-g
        if ! cpb_capture quota -w "${flag}" -- root; then
            if [[ "${CPB_EV}" == tool-missing ]]; then
                cpb_find UNVERIFIED "fs.quota:${dev}" tool-missing "quotas enabled (${enabled}); root's limits unknown without the quota tool"
                return 0
            fi
            # a failed query is not "no limits" (CR-P04-005)
            cpb_find UNVERIFIED "fs.quota:${dev}" "${CPB_EV}" "quotas enabled (${enabled}); root's ${kind} limits unknown (quota: $(cpb_obs_detail))"
            return 0
        fi
        while IFS= read -r line; do
            read -r -a fields <<<"${line}"
            [[ "${fields[0]:-}" == "${CPB_DEV_SOURCE[${dev}]}" ]] || continue
            # blocks, quota and limit come first; grace columns are printed
            # only when a limit is exceeded, so later positions vary
            if ((${#fields[@]} < 4)); then
                malformed=$((malformed + 1))
                continue
            fi
            for f in 1 2 3; do fields[f]="${fields[f]%\*}"; done
            if [[ ! "${fields[1]}" =~ ^[${CPB_DIGIT}]{1,18}$ || ! "${fields[2]}" =~ ^[${CPB_DIGIT}]{1,18}$ || ! "${fields[3]}" =~ ^[${CPB_DIGIT}]{1,18}$ ]]; then
                malformed=$((malformed + 1))
                continue
            fi
            # decimal, whatever leading zeros they have (CR-P04-005)
            for f in 1 2 3; do fields[f]="$((10#${fields[f]}))"; done
            local used="${fields[1]}" soft="${fields[2]}" hard="${fields[3]}" limit
            limit="${hard}"
            if [[ "${soft}" =~ ^[${CPB_DIGIT}]+$ ]] && ((soft > 0)) && { ((limit == 0)) || ((soft < limit)); }; then limit="${soft}"; fi
            if [[ "${limit}" =~ ^[${CPB_DIGIT}]+$ && "${used}" =~ ^[${CPB_DIGIT}]+$ ]] && ((limit > 0)); then
                local left=$(((limit - used) / 1024))
                _cpb_fs_need "${dev}"
                ((left >= NEED_MIB)) ||
                    problems+="${kind} quota of root on ${CPB_DEV_SOURCE[${dev}]}: ${left} MiB left, need ${NEED_MIB} MiB; "
            fi
        done <<<"${CPB_OUT}"
    done
    if [[ -n "${problems}" ]]; then
        cpb_find FAIL "fs.quota:${dev}" insufficient "${problems%; }; quotas are never changed by the builder"
    elif ((malformed > 0)); then
        cpb_find UNVERIFIED "fs.quota:${dev}" malformed "quotas enabled (${enabled}); ${malformed} quota rows for ${CPB_DEV_SOURCE[${dev}]} not understood: root's limits unknown"
    else
        cpb_find PASS "fs.quota:${dev}" ok "quotas enabled (${enabled}); root's limits leave enough room"
    fi
}

# _cpb_fs_activation: candidates are created next to the live prefix and
# activated with rename(2); a live prefix on its own mount cannot be.
_cpb_fs_activation() {
    local prefix dir pdev
    prefix="$(cpb_get PHP_PREFIX)"
    dir="${prefix%/*}"
    if [[ -e "$(cpb_host_path "${prefix}")" ]] &&
        cpb_capture findmnt -n -r -o TARGET,SOURCE,FSTYPE,OPTIONS,MAJ:MIN -T "${prefix}"; then
        read -r _ _ _ _ pdev _ <<<"${CPB_OUT}"
        if [[ -n "${CPB_FS_DEV[candidate]:-}" && "${pdev}" != "${CPB_FS_DEV[candidate]}" ]]; then
            cpb_find FAIL fs.activation incompatible "the live prefix ${prefix} (dev ${pdev}) is not on the filesystem of ${dir} (dev ${CPB_FS_DEV[candidate]}) where candidates are created: activation by rename(2) is impossible and is never degraded into a copy"
            return 0
        fi
    fi
    cpb_find PASS fs.activation ok "candidate, previous and failed trees are created in ${dir} on the live prefix's filesystem (dev ${CPB_FS_DEV[candidate]:-unknown}); activation uses rename(2) only"
}

# cpb_storage_discover <workspace or empty>
cpb_storage_discover() {
    local ws="${1:-${CPB_STATE_DIR}/work}" prefix role
    prefix="$(cpb_get PHP_PREFIX)"
    CPB_DEV_ORDER=() CPB_DEV_ROLES=() CPB_FAPOLICYD=''
    local -A paths=([state]="${CPB_STATE_DIR}" [cache]="${CPB_STATE_DIR}/cache" [workspace]="${ws}" [candidate]="${prefix%/*}")
    for role in "${CPB_FS_ROLES[@]}"; do
        _cpb_fs_location "${role}" "${paths[${role}]}"
    done
    _cpb_fs_capacity
    _cpb_fs_activation
    cpb_find INFO fs.locations - "lock ${CPB_STATE_DIR}/lock, journal ${CPB_STATE_DIR}/journal, builds ${CPB_STATE_DIR}/builds, candidates ${prefix%/*}, workspace ${ws}; --workspace changes only the workspace"
}
