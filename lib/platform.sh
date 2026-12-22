# Discovery: operating system, architecture, identity, memory, CPUs and
# SELinux mode (architecture §5 preflight, §6 parallel compilation, §25).
# shellcheck shell=bash

readonly CPB_MIB_PER_JOB=1200
# shellcheck disable=SC2034 # read by the filesystem discovery
CPB_SELINUX_MODE=''

# _cpb_osrelease_value <content> <key>: the unquoted value, or fail.
_cpb_osrelease_value() {
    local line value
    while IFS= read -r line; do
        [[ "${line}" == "$2="* ]] || continue
        value="${line#*=}"
        if [[ "${value}" =~ ^\"(.*)\"$ || "${value}" =~ ^\'(.*)\'$ ]]; then
            value="${BASH_REMATCH[1]}"
        fi
        printf '%s\n' "${value}"
        return 0
    done <<<"$1"
    return 1
}

cpb_platform_os() {
    local content id like version major family want
    if ! cpb_read_file /etc/os-release; then
        cpb_find FAIL platform.os "${CPB_EV}" "/etc/os-release cannot be read: the operating system is unknown"
        return 0
    fi
    content="${CPB_OUT}"
    id="$(_cpb_osrelease_value "${content}" ID)" || id=''
    version="$(_cpb_osrelease_value "${content}" VERSION_ID)" || version=''
    like="$(_cpb_osrelease_value "${content}" ID_LIKE)" || like=''
    if [[ ! "${id}" =~ ^[${CPB_LOWER}${CPB_DIGIT}._-]{1,32}$ || ! "${version}" =~ ^[${CPB_DIGIT}]{1,4}(\.[${CPB_DIGIT}]{1,4})*$ ]]; then
        cpb_find FAIL platform.os malformed '/etc/os-release has no valid ID and VERSION_ID'
        return 0
    fi
    cpb_state platform.os "${id} ${version}"
    major="${version%%.*}"
    want="$(cpb_get OS_ID)"
    if [[ "${want}" =~ ^([${CPB_LOWER}]+)([${CPB_DIGIT}]+)$ ]]; then
        family="${BASH_REMATCH[1]}"
        if [[ "${family}" == el && (" ${id} ${like} " == *' rhel '*) && "${major}" == "${BASH_REMATCH[2]}" ]]; then
            cpb_find PASS platform.os ok "${id} ${version} matches ${want} ($(cpb_get OS_NAME))"
            return 0
        fi
    fi
    cpb_find FAIL platform.os incompatible "${id} ${version} (ID_LIKE: ${like:-none}) does not match the ${want} profile"
}

cpb_platform_arch() {
    local want
    want="$(cpb_get OS_ARCH)"
    if ! cpb_capture uname -m; then
        cpb_find FAIL platform.arch "${CPB_EV}" "machine architecture cannot be determined (uname -m: $(cpb_obs_detail))"
        return 0
    fi
    if [[ ! "${CPB_OUT}" =~ ^[${CPB_ALNUM}_]{1,32}$ ]]; then
        cpb_find FAIL platform.arch malformed "unexpected uname -m output: ${CPB_OUT%%$'\n'*}"
        return 0
    fi
    cpb_state platform.arch "${CPB_OUT}"
    if [[ "${CPB_OUT}" == "${want}" ]]; then
        cpb_find PASS platform.arch ok "${CPB_OUT}"
    else
        cpb_find FAIL platform.arch incompatible "${CPB_OUT} is not the profile architecture ${want}"
    fi
}

# cpb_platform_resources: memory and the job estimate of architecture §6.
cpb_platform_resources() {
    local line avail_kb='' total_kb='' avail_mib cpus='' jobs
    if cpb_read_file /proc/meminfo; then
        while IFS= read -r line; do
            # decimal, whatever leading zeros it has (CR-P04-005)
            [[ "${line}" =~ ^MemAvailable:[[:space:]]+([${CPB_DIGIT}]{1,15})[[:space:]]kB$ ]] && avail_kb="$((10#${BASH_REMATCH[1]}))"
            [[ "${line}" =~ ^MemTotal:[[:space:]]+([${CPB_DIGIT}]{1,15})[[:space:]]kB$ ]] && total_kb="$((10#${BASH_REMATCH[1]}))"
        done <<<"${CPB_OUT}"
        if [[ -z "${avail_kb}" ]]; then
            cpb_find FAIL platform.memory malformed '/proc/meminfo has no MemAvailable value'
        fi
    else
        cpb_find FAIL platform.memory "${CPB_EV}" '/proc/meminfo cannot be read'
    fi
    if cpb_capture nproc && [[ "${CPB_OUT}" =~ ^[${CPB_DIGIT}]{1,5}$ ]] && ((10#${CPB_OUT} > 0)); then
        cpus="$((10#${CPB_OUT}))"
        cpb_state platform.cpus "${cpus}" volatile
    else
        local detail
        detail="$(cpb_obs_detail)"
        [[ "${CPB_EV}" != ok ]] || CPB_EV=malformed detail="unexpected output: ${CPB_OUT%%$'\n'*}"
        cpb_find UNVERIFIED platform.cpus "${CPB_EV}" "number of usable CPUs unknown (nproc: ${detail})"
    fi
    [[ -n "${avail_kb}" ]] || return 0
    avail_mib=$((avail_kb / 1024))
    cpb_state platform.mem_available_mib "${avail_mib}" volatile
    [[ -z "${total_kb}" ]] || cpb_state platform.mem_total_mib "$((total_kb / 1024))" volatile
    if ((avail_mib < CPB_MIB_PER_JOB)); then
        cpb_find FAIL platform.memory insufficient \
            "available memory ${avail_mib} MiB is below one compile job (${CPB_MIB_PER_JOB} MiB); shortfall $((CPB_MIB_PER_JOB - avail_mib)) MiB"
    else
        cpb_find PASS platform.memory ok "available memory ${avail_mib} MiB"
    fi
    if [[ -n "${cpus}" ]]; then
        jobs=$((avail_mib / CPB_MIB_PER_JOB))
        ((jobs <= cpus)) || jobs="${cpus}"
        ((jobs >= 1)) || jobs=1
        cpb_find INFO platform.jobs ok "${jobs} parallel jobs = max(1, min(${cpus} CPUs, floor(${avail_mib} MiB / ${CPB_MIB_PER_JOB}))); recomputed at build time"
    fi
}

# cpb_platform_selinux: the mode from the host (AC-67), never a default.
# Sets CPB_SELINUX_MODE for the filesystem discovery.
# shellcheck disable=SC2034
cpb_platform_selinux() {
    CPB_SELINUX_MODE=''
    if ! cpb_capture getenforce; then
        cpb_find UNVERIFIED platform.selinux "${CPB_EV}" "SELinux mode unknown (getenforce: $(cpb_obs_detail))"
        return 0
    fi
    case "${CPB_OUT}" in
    Disabled | Permissive | Enforcing)
        CPB_SELINUX_MODE="${CPB_OUT}"
        cpb_state platform.selinux "${CPB_OUT}"
        local note='the builder never changes the mode, booleans or policy'
        [[ "${CPB_OUT}" == Enforcing ]] &&
            note+='; Enforcing compatibility is not claimed until the el9-integration §5.10 sessions pass'
        cpb_find INFO platform.selinux ok "mode ${CPB_OUT}; ${note}"
        ;;
    *) cpb_find UNVERIFIED platform.selinux malformed "unexpected getenforce output: ${CPB_OUT}" ;;
    esac
}

# cpb_platform_privileges: root is required for complete evidence. Root in
# a user namespace is not host root.
cpb_platform_privileges() {
    local map=''
    if [[ "${CPB_EUID_SOURCE}" == simulated ]]; then
        if cpb_is_root; then
            cpb_find PASS privileges.euid ok 'root (simulated by the test fixture)'
        else
            cpb_find FAIL privileges.euid unprivileged "euid ${CPB_EUID}: check needs root for complete evidence; what was readable without root was collected; privileges are never escalated"
        fi
        return 0
    fi
    if ((EUID == 0)); then
        map="$(head -n1 /proc/self/uid_map 2>/dev/null | tr -s ' ' | sed 's/^ //')" || map=''
        if [[ "${map}" == '0 0 4294967295' ]]; then
            cpb_find PASS privileges.euid ok 'root'
            return 0
        fi
        CPB_EUID=1 # root in a user namespace: treated as unprivileged
        cpb_find FAIL privileges.euid unprivileged "euid 0 inside a user namespace (uid_map: ${map:-unreadable}) is not host root"
        return 0
    fi
    cpb_find FAIL privileges.euid unprivileged "euid ${EUID}: check needs root for complete evidence; what was readable without root was collected; privileges are never escalated"
}
