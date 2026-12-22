# Host access for discovery: file paths, tools and trusted execution.
# shellcheck shell=bash
#
# Every read of host state goes through this file, so that:
# - production runs take programs from the trusted directories only
#   (CPB_TRUSTED_PATH), never from an inherited PATH, run them with a clean
#   environment, no stdin, a timeout and without the lock descriptor, and
#   capture their output in memory (no temporary files);
# - tests replace the host with a fixture tree. Test mode needs both the
#   command-line option --test-root and CPB_TEST_ALLOW_TEST_ROOT=1, and is
#   refused for a real EUID 0, so an inherited variable alone never enables
#   it and a privileged production run never uses it. In test mode every
#   host path is mapped into the fixture tree, every tool comes from
#   <root>/bin only, and <root>/identity may simulate an EUID ("euid=0")
#   for the decision logic. A simulated or namespaced root is never
#   evidence of real host privileges.

# shellcheck disable=SC2034 # CPB_EUID_SOURCE is read by the check report
CPB_TEST_ROOT='' CPB_EUID='' CPB_EUID_SOURCE='' CPB_TOOL=''
CPB_OUT='' CPB_ERR='' CPB_RC=0 CPB_EV='' CPB_TRUST_DETAIL=''
readonly CPB_TOOL_NAME_RE="^[${CPB_ALNUM}_][${CPB_ALNUM}._+-]{0,63}\$"
# Seconds a discovery tool may run before it is stopped (then reported as
# "timeout"). Production uses this constant only; tests may lower it with
# CPB_TEST_TOOL_TIMEOUT (1-600), honoured only together with --test-root.
readonly CPB_TOOL_TIMEOUT_SECONDS=60
CPB_TOOL_TIMEOUT_EFFECTIVE="${CPB_TOOL_TIMEOUT_SECONDS}"
readonly CPB_DENIED_RE='[Pp]ermission denied|[Oo]peration not permitted|must be (run as )?root|[Aa]ccess denied|[Nn]ot authorized|requires? (superuser|root)'

# cpb_host_init <test root or empty>: empty selects the production host;
# anything else must pass cpb_host_init_test.
cpb_host_init() {
    CPB_TEST_ROOT='' CPB_EUID="${EUID}" CPB_EUID_SOURCE=real
    CPB_TOOL_TIMEOUT_EFFECTIVE="${CPB_TOOL_TIMEOUT_SECONDS}"
    [[ -z "$1" ]] || cpb_host_init_test "$1"
}

# cpb_host_init_test <test root>: an explicit --test-root (CR-P04-019). It is
# honoured only with CPB_TEST_ALLOW_TEST_ROOT=1 and a real EUID other than 0,
# and only for a canonical absolute directory other than / that the caller
# owns and that group and others cannot change (also its bin directory,
# whose programs are run). Anything else, the empty string included, is
# refused: an explicit test root never falls back to the production host.
cpb_host_init_test() {
    local root="$1" resolved dir mode line
    CPB_TEST_ROOT='' CPB_EUID="${EUID}" CPB_EUID_SOURCE=real
    CPB_TOOL_TIMEOUT_EFFECTIVE="${CPB_TOOL_TIMEOUT_SECONDS}"
    if [[ "${CPB_TEST_ALLOW_TEST_ROOT:-}" != 1 ]]; then
        cpb_err '--test-root is a test-only option (set CPB_TEST_ALLOW_TEST_ROOT=1 in tests)'
        return 1
    fi
    if ((EUID == 0)); then
        cpb_err '--test-root is refused for root'
        return 1
    fi
    if [[ -z "${root}" ]]; then
        cpb_err '--test-root requires a non-empty directory path'
        return 1
    fi
    if [[ "${root}" != /* ]]; then
        cpb_err '--test-root requires an absolute path'
        return 1
    fi
    if [[ "${root}" == *//* || "${root}/" == */./* || "${root}/" == */../* ]]; then
        cpb_err '--test-root requires a normalized absolute path (no ".", ".." or "//" segments)'
        return 1
    fi
    if [[ "${root}" == / ]]; then
        cpb_err '--test-root: the host root / is never a fixture'
        return 1
    fi
    root="${root%/}"
    if ! resolved="$(realpath -e -- "${root}" 2>/dev/null)" || [[ ! -d "${resolved}" ]]; then
        cpb_err '--test-root: not a directory'
        return 1
    fi
    if [[ "${resolved}" != "${root}" ]]; then
        cpb_err '--test-root: not canonical (a symbolic link in the path)'
        return 1
    fi
    for dir in "${root}" "${root}/bin"; do
        [[ -e "${dir}" ]] || continue
        mode="$(stat -c %a -- "${dir}")" || mode=''
        if [[ ! -O "${dir}" || -L "${dir}" || ! -d "${dir}" ]]; then
            cpb_err "--test-root: ${dir#"${root}"} is not a directory owned by the caller"
            return 1
        fi
        if [[ ! "${mode}" =~ ^[0-7]{3,4}$ ]] || ((8#${mode} & 8#022)); then
            cpb_err "--test-root: writable by group or others (${dir#"${root}"}/)"
            return 1
        fi
    done
    if [[ -n "${CPB_TEST_TOOL_TIMEOUT+set}" ]]; then
        if [[ ! "${CPB_TEST_TOOL_TIMEOUT}" =~ ^[${CPB_DIGIT}]{1,3}$ ]] ||
            ((10#${CPB_TEST_TOOL_TIMEOUT} < 1 || 10#${CPB_TEST_TOOL_TIMEOUT} > 600)); then
            cpb_err 'CPB_TEST_TOOL_TIMEOUT must be a number of seconds from 1 to 600'
            return 1
        fi
        CPB_TOOL_TIMEOUT_EFFECTIVE="$((10#${CPB_TEST_TOOL_TIMEOUT}))"
    fi
    CPB_TEST_ROOT="${root}"
    if [[ -f "${root}/identity" ]]; then
        line="$(<"${root}/identity")"
        [[ "${line}" =~ ^euid=([${CPB_DIGIT}]{1,10})$ ]] || {
            cpb_err '--test-root: malformed identity file'
            CPB_TEST_ROOT=''
            return 1
        }
        CPB_EUID="${BASH_REMATCH[1]}" CPB_EUID_SOURCE=simulated
    fi
}

# cpb_host_path <absolute path>: where to read a host path.
cpb_host_path() {
    printf '%s%s\n' "${CPB_TEST_ROOT}" "$1"
}

# cpb_is_root: the (possibly simulated) effective user is root.
cpb_is_root() {
    [[ "${CPB_EUID}" == 0 ]]
}

# cpb_tool_find <name>: set CPB_TOOL to the program to run, or return 1.
cpb_tool_find() {
    local name="$1" dir mode owner
    local -a dirs
    CPB_TOOL=''
    [[ "${name}" =~ ${CPB_TOOL_NAME_RE} ]] || return 1
    if [[ -n "${CPB_TEST_ROOT}" ]]; then
        dirs=("${CPB_TEST_ROOT}/bin")
    else
        IFS=: read -r -a dirs <<<"${CPB_TRUSTED_PATH}"
    fi
    for dir in "${dirs[@]}"; do
        [[ -f "${dir}/${name}" && -x "${dir}/${name}" ]] || continue
        if [[ -z "${CPB_TEST_ROOT}" ]] && ((EUID == 0)); then
            # As root, run only root-owned programs that nobody else can change.
            read -r owner mode < <(stat -L -c '%u %a' -- "${dir}/${name}") || continue
            [[ "${owner}" == 0 ]] || continue
            ((8#${mode} & 8#022)) && continue
        fi
        CPB_TOOL="${dir}/${name}"
        return 0
    done
    return 1
}

# _cpb_tool_timeout: the timeout in seconds for one discovery tool.
_cpb_tool_timeout() {
    printf '%s\n' "${CPB_TOOL_TIMEOUT_EFFECTIVE}"
}

# _cpb_run_clean <program> <args...>: clean environment, no stdin, timeout;
# called only from _cpb_capture_program, whose subshell has already closed
# the lock descriptor.
_cpb_run_clean() {
    timeout --kill-after=2 "${CPB_TOOL_TIMEOUT_EFFECTIVE}" \
        env -i "PATH=${CPB_TRUSTED_PATH}" LC_ALL=C HOME=/ TERM=dumb "$@" </dev/null
}

# _cpb_capture_program <program> <args...>: run and set CPB_OUT, CPB_ERR,
# CPB_RC and CPB_EV (ok, failed, denied, timeout). stderr is complete before
# the separator, so the streams are split without a temporary file.
_cpb_capture_program() {
    local sep="--cpb-capture-${RANDOM}${RANDOM}${RANDOM}--" all rest
    # The capture subshells close the lock descriptor first: only the main
    # shell ever holds the lock, so it is released as soon as that process
    # ends, even if it is killed while a tool still runs (CR-P04-013).
    all="$(
        [[ -z "${CPB_LOCK_FD:-}" ]] || exec {CPB_LOCK_FD}<&-
        {
            o="$(_cpb_run_clean "$@" 2>&3)"
            r=$?
            printf '\n%s\n%s\n%d' "${sep}" "${o}" "${r}"
        } 3>&1
    )"
    CPB_ERR="${all%%$'\n'"${sep}"$'\n'*}"
    CPB_ERR="${CPB_ERR%$'\n'}"
    rest="${all#*$'\n'"${sep}"$'\n'}"
    CPB_RC="${rest##*$'\n'}"
    CPB_OUT="${rest%$'\n'*}"
    if ((CPB_RC == 0)); then
        CPB_EV=ok
    elif ((CPB_RC == 124 || CPB_RC == 137)); then
        CPB_EV='timeout'
    elif [[ "${CPB_ERR}${CPB_OUT}" =~ ${CPB_DENIED_RE} ]]; then
        CPB_EV=denied
    else
        CPB_EV=failed
    fi
    ((CPB_RC == 0))
}

# cpb_obs_detail: the last observation's outcome for a message: its exit
# status and first diagnostic line (sanitized when the message is printed),
# so that a failure keeps its evidence.
cpb_obs_detail() {
    local first="${CPB_ERR%%$'\n'*}"
    [[ -n "${first}" ]] || first="${CPB_OUT%%$'\n'*}"
    case "${CPB_EV}" in
    ok) printf 'ok' ;;
    timeout) printf 'timed out after %s s' "${CPB_TOOL_TIMEOUT_EFFECTIVE}" ;;
    tool-missing) printf '%s' "${first:-tool not available}" ;;
    untrusted) printf 'not run: %s' "${CPB_TRUST_DETAIL:-${first}}" ;;
    *) printf 'exit %s: %s' "${CPB_RC}" "${first:-no diagnostic}" ;;
    esac
}

# cpb_capture <tool> <args...>: run a discovery tool. A missing tool sets
# CPB_EV=tool-missing and CPB_RC=127.
cpb_capture() {
    local name="$1"
    shift
    if ! cpb_tool_find "${name}"; then
        CPB_OUT='' CPB_ERR="${name}: not available" CPB_RC=127 CPB_EV=tool-missing
        return 1
    fi
    _cpb_capture_program "${CPB_TOOL}" "$@"
}

# Execution policy (CR-P04-001). Discovery is passive: it executes no
# existing PHP, panel or other host binary found on the system, only the
# fixed system tools named in this library (rpm, systemctl, stat, ...), and
# reads everything else as data. cpb_discovery_passive switches the policy
# for the rest of the process; it cannot be switched back. The active
# interface below stays for the build phase's isolated probes (P04-D).
CPB_EXEC_POLICY=active

# cpb_discovery_passive: from now on cpb_trusted_exec refuses.
cpb_discovery_passive() {
    [[ "${CPB_EXEC_POLICY}" == passive ]] || declare -gr CPB_EXEC_POLICY=passive
}

# cpb_trusted_exec <absolute path> <args...>: run a host program found by
# discovery only if the execution policy is active, the path is canonical
# and every component, the program included, is owned by root and not
# writable by group or others. Otherwise set CPB_TRUST_DETAIL, print it to
# stderr and return 1 without running anything. Ownership and mode do not
# constrain what the program writes: an active probe also needs write
# isolation, which P04-D provides.
cpb_trusted_exec() {
    local path="$1" comp='' part owner mode type
    shift
    CPB_TRUST_DETAIL=''
    if [[ "${CPB_EXEC_POLICY}" == passive ]]; then
        CPB_TRUST_DETAIL='discovery executes no existing program (passive)'
    elif [[ "${path}" != /* || "${path}" == *//* || "/${path}/" == */./* || "/${path}/" == */../* ]]; then
        CPB_TRUST_DETAIL="${path}: not a canonical absolute path"
    else
        local -a parts
        IFS=/ read -r -a parts <<<"${path#/}"
        for part in / "${parts[@]}"; do
            if [[ "${part}" == / ]]; then comp=/; else comp="${comp%/}/${part}"; fi
            if ! cpb_capture stat -c '%u|%a|%F' -- "${comp}"; then
                CPB_TRUST_DETAIL="${comp}: ownership cannot be established (${CPB_EV})"
                break
            fi
            IFS='|' read -r owner mode type <<<"${CPB_OUT}"
            if [[ ! "${owner}" =~ ^[${CPB_DIGIT}]+$ || ! "${mode}" =~ ^[0-7]{3,4}$ ]]; then
                CPB_TRUST_DETAIL="${comp}: malformed stat output"
            elif [[ "${type}" == 'symbolic link' ]]; then
                CPB_TRUST_DETAIL="${comp}: symbolic link in the path"
            elif [[ "${owner}" != 0 ]]; then
                CPB_TRUST_DETAIL="${comp}: not owned by root"
            elif ((8#${mode} & 8#022)); then
                CPB_TRUST_DETAIL="${comp} is writable by group or others"
            fi
            [[ -z "${CPB_TRUST_DETAIL}" ]] || break
        done
        if [[ -z "${CPB_TRUST_DETAIL}" && "${type}" != 'regular file' ]]; then
            CPB_TRUST_DETAIL="${path}: not a regular file"
        fi
    fi
    if [[ -n "${CPB_TRUST_DETAIL}" ]]; then
        printf 'untrusted executable: %s\n' "${CPB_TRUST_DETAIL}" >&2
        CPB_OUT='' CPB_ERR="${CPB_TRUST_DETAIL}" CPB_RC=126 CPB_EV=untrusted
        return 1
    fi
    _cpb_capture_program "$(cpb_host_path "${path}")" "$@"
}

# cpb_php_build_info <binary>: passive version evidence of the PHP build
# that installed <binary> (<prefix>/bin or <prefix>/sbin), read as data and
# never executed: <prefix>/bin/php-config ("version", "ini_dir"), else
# <prefix>/include/php/main/php_version.h (PHP_VERSION). Sets PB_VERSION
# ("x.y.z" or empty), PB_SOURCE (php-config, php_version.h or empty),
# PB_INI_DIR (absolute literal or empty) and PB_EV (ok, absent, denied or
# malformed). Values must be literal: anything with "$", a backquote or a
# backslash is malformed, never expanded.
# Limits: this states which build installed the files, not that the binary
# is intact or runnable; that needs a manifest, a running process or an
# active probe.
cpb_php_build_info() {
    local prefix="${1%/*}" line ev
    prefix="${prefix%/*}"
    PB_VERSION='' PB_SOURCE='' PB_INI_DIR='' PB_EV=absent
    if [[ "$1" != /?*/?* ]]; then
        PB_EV=malformed
        return 1
    fi
    if cpb_read_file "${prefix}/bin/php-config"; then
        PB_EV=malformed
        while IFS= read -r line; do
            if [[ "${line}" =~ ^version=\"([${CPB_DIGIT}]{1,3}\.[${CPB_DIGIT}]{1,3}\.[${CPB_DIGIT}]{1,3})[^\"$\`\\]*\"$ ]]; then
                PB_VERSION="${BASH_REMATCH[1]}"
            elif [[ "${line}" =~ ^ini_dir=\"(/[^\"$\`\\[:space:]]*)\"$ ]]; then
                PB_INI_DIR="${BASH_REMATCH[1]}"
            fi
        done <<<"${CPB_OUT}"
        if [[ -n "${PB_VERSION}" ]]; then
            PB_SOURCE=php-config PB_EV=ok
            return 0
        fi
    else
        ev="${CPB_EV}"
        [[ "${ev}" == absent ]] || PB_EV="${ev}"
    fi
    if cpb_read_file "${prefix}/include/php/main/php_version.h"; then
        PB_EV=malformed
        while IFS= read -r line; do
            if [[ "${line}" =~ ^#[[:space:]]*define[[:space:]]+PHP_VERSION[[:space:]]+\"([${CPB_DIGIT}]{1,3}\.[${CPB_DIGIT}]{1,3}\.[${CPB_DIGIT}]{1,3})[^\"]*\"$ ]]; then
                PB_VERSION="${BASH_REMATCH[1]}" PB_SOURCE=php_version.h PB_EV=ok
                return 0
            fi
        done <<<"${CPB_OUT}"
    elif [[ "${CPB_EV}" != absent && "${PB_EV}" == absent ]]; then
        PB_EV="${CPB_EV}"
    fi
    return 1
}

# cpb_read_file <absolute host path>: set CPB_OUT to the content and CPB_EV
# to ok, absent, denied or malformed (not a regular file).
cpb_read_file() {
    local f
    CPB_OUT='' CPB_RC=0
    # only absolute paths: the parent walk below ends at /
    if [[ "$1" != /* ]]; then
        CPB_EV=malformed
        return 1
    fi
    f="$(cpb_host_path "$1")"
    if [[ ! -e "${f}" && ! -L "${f}" ]]; then
        # absent only if the nearest existing ancestor can be searched
        local parent="$1"
        while parent="$(dirname -- "${parent}")" && [[ "${parent}" != / && ! -e "$(cpb_host_path "${parent}")" ]]; do :; done
        if [[ -x "$(cpb_host_path "${parent}")" ]]; then CPB_EV=absent; else CPB_EV=denied; fi
        return 1
    fi
    if [[ ! -f "${f}" ]]; then
        CPB_EV=malformed
        return 1
    fi
    if [[ ! -r "${f}" ]] || ! CPB_OUT="$(<"${f}")" 2>/dev/null; then
        CPB_EV=denied CPB_OUT=''
        return 1
    fi
    CPB_EV=ok
}
