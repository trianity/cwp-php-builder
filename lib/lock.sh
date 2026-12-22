# Operation lock: one stable lock identity for every operation.
# shellcheck shell=bash
#
# Contract (architecture §6, P04 Decision 1):
# - The lock is always the dedicated file <state dir>/lock, by default
#   /var/lib/cwp-php-builder/lock. No other object (a parent directory, a
#   temporary file) is ever used instead, so every participant contends on
#   the same identity.
# - Read-only commands (check) only probe: they open an existing lock file
#   read-only and try a non-blocking exclusive flock. They never create the
#   state directory or the lock file. When the lock is not provisioned, the
#   caller continues read-only and reports that exclusive execution was not
#   established.
# - The first authorized mutating operation provisions the lock
#   (cpb_lock_provision): it creates the state directory (0700, parent must
#   exist) and the lock file (0600), then takes the lock. Mutating
#   operations call cpb_lock_require before any change.
# - A busy lock is exit 6 without side effects.
#
# Outputs: CPB_LOCK_STATE  held | busy | unprovisioned | denied | unsafe
#          CPB_LOCK_DETAIL human-readable reason
#          CPB_LOCK_FD     descriptor that holds the lock (released at exit)

# shellcheck disable=SC2034 # outputs, read by the callers
CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD=''

# cpb_lock_path <state dir>
cpb_lock_path() {
    printf '%s/lock\n' "$1"
}

# _cpb_lock_take <file>: open read-only and flock -n -x. Sets the state.
_cpb_lock_take() {
    local file="$1" fd
    if ! { exec {fd}<"${file}"; } 2>/dev/null; then
        CPB_LOCK_STATE=denied CPB_LOCK_DETAIL="lock file ${file} cannot be opened (permission denied)"
        return 1
    fi
    if ! flock -n -x "${fd}"; then
        exec {fd}<&-
        CPB_LOCK_STATE=busy CPB_LOCK_DETAIL="lock ${file} is held by another operation"
        return "${CPB_EXIT_LOCK}"
    fi
    CPB_LOCK_FD="${fd}" CPB_LOCK_STATE=held CPB_LOCK_DETAIL="exclusive lock ${file} held"
}

# cpb_lock_probe <lock file>: read-only. Returns 0 when the lock is held,
# CPB_EXIT_LOCK when it is busy, 1 otherwise. Creates nothing.
cpb_lock_probe() {
    local file="$1" dir="${1%/*}"
    CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD=''
    if [[ -L "${file}" ]]; then
        CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="lock ${file} is a symbolic link"
        return 1
    fi
    if [[ ! -e "${file}" ]]; then
        if [[ -d "${dir}" && ! -x "${dir}" ]]; then
            CPB_LOCK_STATE=denied CPB_LOCK_DETAIL="state directory ${dir} is not searchable (permission denied)"
        elif [[ -e "${dir}" && ! -d "${dir}" ]]; then
            CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="state directory ${dir} is not a directory"
        elif [[ ! -e "${dir}" ]]; then
            if [[ -x "${dir%/*}" || -z "${dir%/*}" ]]; then
                CPB_LOCK_STATE=unprovisioned CPB_LOCK_DETAIL="state directory absent (${dir}): lock not provisioned"
            else
                CPB_LOCK_STATE=denied CPB_LOCK_DETAIL="parent of ${dir} is not searchable (permission denied)"
            fi
        else
            CPB_LOCK_STATE=unprovisioned CPB_LOCK_DETAIL="lock file absent (${file}): lock not provisioned"
        fi
        return 1
    fi
    if [[ ! -f "${file}" ]]; then
        CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="lock ${file} is not a regular file"
        return 1
    fi
    _cpb_lock_take "${file}"
}

# cpb_lock_provision <state dir>: mutating operations only. Creates the
# state directory (never its parents) and the lock file when absent, then
# takes the lock. Returns CPB_EXIT_LOCK when busy, 1 on any other failure.
cpb_lock_provision() {
    local dir="$1" file
    file="$(cpb_lock_path "${dir}")"
    CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD=''
    if [[ -L "${dir}" || (-e "${dir}" && ! -d "${dir}") ]]; then
        CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="state directory ${dir} is not a plain directory"
        return 1
    fi
    [[ -d "${dir%/*}" ]] || {
        CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="parent of ${dir} does not exist"
        return 1
    }
    if [[ ! -d "${dir}" ]]; then
        mkdir -m 0700 -- "${dir}" || return 1
    fi
    if [[ -L "${file}" || (-e "${file}" && ! -f "${file}") ]]; then
        CPB_LOCK_STATE=unsafe CPB_LOCK_DETAIL="lock ${file} is not a regular file"
        return 1
    fi
    (umask 077 && : >>"${file}") || return 1
    _cpb_lock_take "${file}"
}

# cpb_lock_require: guard for mutating code paths.
cpb_lock_require() {
    [[ "${CPB_LOCK_STATE}" == held && -n "${CPB_LOCK_FD}" ]]
}
