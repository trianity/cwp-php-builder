# Operation lock: one stable lock identity for every operation.
# shellcheck shell=bash
#
# Contract (architecture §6; P04-D1 as clarified by the operator in P04-A,
# CR-P04-013):
# - The lock is always the dedicated file <state dir>/lock, by default
#   /var/lib/cwp-php-builder/lock. No other object (a parent directory, a
#   temporary file) is ever used instead, so every participant contends on
#   the same identity.
# - Only a lock that is held makes a successful preflight possible. check
#   probes it read-only: it opens an existing, safe lock file read-only and
#   tries a non-blocking exclusive flock. It never creates, changes or
#   replaces the state directory or the lock file.
# - Safety, checked before the lock is opened: the state directory and the
#   lock file are owned by root (CPB_LOCK_OWNER), not writable by group or
#   others, not symbolic links, and of the right type; every directory
#   above the state directory is a real directory (no symbolic link at
#   all, P04-A2), owned by root or that owner and not writable by others (a
#   sticky world-writable directory only above a component of that owner).
#   After the flock, the device and inode of the held descriptor must be
#   those of the path, and the whole chain is validated again with the
#   state directory still the same directory: one stable identity.
# - Outcomes (CPB_LOCK_STATE):
#     held           the lock is held by this process
#     busy           another process holds it (flock conflict status only)
#     unprovisioned  the state directory or the lock file does not exist
#     denied         it exists but cannot be searched or opened
#     unsafe         ownership, mode, type or identity is not safe; never
#                    used, changed or replaced
#     error          the lock operation itself failed; never reported as
#                    contention
# - The first authorized mutating operation provisions the lock
#   (cpb_lock_provision): it creates the state directory (0700, parent must
#   exist) and the lock file (0600) when absent, validates whatever exists,
#   and then takes the lock. Mutating operations call cpb_lock_require
#   before any change. A busy lock is exit 6 without side effects.
# - Descriptor lifetime: the descriptor (CPB_LOCK_FD) stays open until the
#   process ends; the kernel releases the lock then, also after SIGKILL.
#   Discovery tools never inherit it (lib/host.sh closes it for them);
#   builtins and the short synchronous helpers of the shell do, only while
#   they run.
#
# Filesystem metadata is read with cpb_capture stat (lib/host.sh), so test
# fixtures can simulate ownership; descriptor identity with the trusted
# stat on the real file.

# shellcheck disable=SC2034 # outputs, read by the callers
CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD='' CPB_LOCK_ID=''
# The owner of the state directory and the lock file: root. Unit tests of
# this library set it to their own UID; it is never read from the
# environment.
CPB_LOCK_OWNER=0
# flock status that means "held by another process" (flock -E).
readonly CPB_FLOCK_CONFLICT=200

# cpb_lock_path <state dir>
cpb_lock_path() {
    printf '%s/lock\n' "$1"
}

_cpb_lock_set() {
    CPB_LOCK_STATE="$1" CPB_LOCK_DETAIL="$2"
}

# _cpb_lock_stat <path>: LS_UID, LS_MODE and LS_TYPE, or LS_EV and status 1.
_cpb_lock_stat() {
    LS_UID='' LS_MODE='' LS_TYPE='' LS_EV=''
    if ! cpb_capture stat -c '%u|%a|%F' -- "$1"; then
        LS_EV="${CPB_EV}"
        return 1
    fi
    IFS='|' read -r LS_UID LS_MODE LS_TYPE <<<"${CPB_OUT%%$'\n'*}"
    [[ "${LS_TYPE}" != 'regular empty file' ]] || LS_TYPE='regular file'
    if [[ ! "${LS_UID}" =~ ^[${CPB_DIGIT}]{1,10}$ || ! "${LS_MODE}" =~ ^[01234567]{1,4}$ ]]; then
        LS_EV=malformed
        return 1
    fi
}

# _cpb_lock_ancestors <dir>: every existing directory from / down to <dir>
# is safe; sets the state and returns 1 otherwise.
_cpb_lock_ancestors() {
    local dir="$1" comp='' part sticky=0 hp
    local -a parts=()
    IFS=/ read -r -a parts <<<"${dir#/}"
    for part in / "${parts[@]}"; do
        [[ -n "${part}" ]] || continue
        if [[ "${part}" == / ]]; then comp=/; else comp="${comp%/}/${part}"; fi
        hp="$(cpb_host_path "${comp}")"
        if [[ ! -e "${hp}" && ! -L "${hp}" ]]; then
            _cpb_lock_set unprovisioned "${comp} absent: lock not provisioned"
            return 1
        fi
        if ! _cpb_lock_stat "${comp}"; then
            _cpb_lock_set error "${comp}: ownership cannot be established (${LS_EV})"
            return 1
        fi
        # P04-A2 (CR-P04-013): the path of the dedicated state directory
        # consists of real directories only. A symbolic link is refused
        # whoever owns it: its destination chain (relative or absolute,
        # possibly dangling or through writable directories) is not the
        # lexical path that was checked.
        if [[ "${LS_TYPE}" == 'symbolic link' ]]; then
            _cpb_lock_set unsafe "${comp} is a symbolic link; the path of the state directory must consist of real directories"
            return 1
        fi
        if [[ "${LS_TYPE}" != directory ]]; then
            _cpb_lock_set unsafe "${comp} is not a directory (${LS_TYPE})"
            return 1
        fi
        if [[ "${LS_UID}" != 0 && "${LS_UID}" != "${CPB_LOCK_OWNER}" ]]; then
            _cpb_lock_set unsafe "${comp} is not owned by root"
            return 1
        fi
        if ((sticky)) && [[ "${LS_UID}" != "${CPB_LOCK_OWNER}" ]]; then
            _cpb_lock_set unsafe "${comp} is in a world-writable directory and not owned by root"
            return 1
        fi
        sticky=0
        if ((8#${LS_MODE} & 8#022)); then
            if ((8#${LS_MODE} & 8#1000)) && [[ "${comp}" != "${dir}" ]]; then
                sticky=1
                continue
            fi
            _cpb_lock_set unsafe "${comp} is writable by group or others"
            return 1
        fi
    done
}

# _cpb_lock_object <path> <directory|regular file> <what>: an existing
# state directory or lock file is safe.
_cpb_lock_object() {
    local path="$1" type="$2" what="$3"
    if ! _cpb_lock_stat "${path}"; then
        _cpb_lock_set error "${what} ${path}: ownership cannot be established (${LS_EV})"
        return 1
    fi
    if [[ "${LS_TYPE}" == 'symbolic link' ]]; then
        _cpb_lock_set unsafe "${what} ${path} is a symbolic link"
    elif [[ "${LS_TYPE}" != "${type}" ]]; then
        _cpb_lock_set unsafe "${what} ${path} is not a ${type} (${LS_TYPE})"
    elif [[ "${LS_UID}" != "${CPB_LOCK_OWNER}" ]]; then
        _cpb_lock_set unsafe "${what} ${path} is owned by UID ${LS_UID}, not by root"
    elif ((8#${LS_MODE} & 8#022)); then
        _cpb_lock_set unsafe "${what} ${path} is writable by group or others (mode ${LS_MODE})"
    else
        return 0
    fi
    return 1
}

# _cpb_lock_identity <host path> <fd>: "dev:inode" of both must agree.
_cpb_lock_identity() {
    local path_id fd_id
    path_id="$(stat -c '%d:%i' -- "$1" 2>/dev/null)" || return 1
    fd_id="$(stat -L -c '%d:%i' -- "/dev/fd/$2" 2>/dev/null)" || return 1
    [[ -n "${path_id}" && "${path_id}" == "${fd_id}" ]] || return 1
    CPB_LOCK_ID="${path_id}"
}

# _cpb_lock_dir_id <logical dir>: "dev:inode" of the state directory.
_cpb_lock_dir_id() {
    stat -c '%d:%i' -- "$(cpb_host_path "$1")" 2>/dev/null
}

# _cpb_lock_recheck <logical dir> <logical file> <dir id>: after the flock,
# the whole chain is validated again and the state directory must still be
# the same directory (no replacement during acquisition).
_cpb_lock_recheck() {
    local dir="$1" file="$2" id="$3" now
    _cpb_lock_ancestors "${dir%/*}" || return 1
    _cpb_lock_object "${dir}" directory 'state directory' || return 1
    _cpb_lock_object "${file}" 'regular file' lock || return 1
    now="$(_cpb_lock_dir_id "${dir}")" || now=''
    if [[ -z "${id}" || "${now}" != "${id}" ]]; then
        _cpb_lock_set unsafe "state directory ${dir} changed while the lock was taken"
        return 1
    fi
}

# _cpb_lock_take <logical lock file> <logical state dir>: open read-only,
# flock -n -x, verify the descriptor identity, then validate the chain
# again.
_cpb_lock_take() {
    local file="$1" dir="$2" host fd rc=0 dirid
    host="$(cpb_host_path "${file}")"
    dirid="$(_cpb_lock_dir_id "${dir}")" || dirid=''
    if ! { exec {fd}<"${host}"; } 2>/dev/null; then
        if [[ -r "${host}" ]]; then
            _cpb_lock_set error "lock ${file} cannot be opened"
        else
            _cpb_lock_set denied "lock ${file} cannot be opened (permission denied)"
        fi
        return 1
    fi
    flock -n -E "${CPB_FLOCK_CONFLICT}" -x "${fd}" 2>/dev/null || rc=$?
    if ((rc == CPB_FLOCK_CONFLICT)); then
        exec {fd}<&-
        _cpb_lock_set busy "lock ${file} is held by another operation"
        return "${CPB_EXIT_LOCK}"
    fi
    if ((rc != 0)); then
        exec {fd}<&-
        _cpb_lock_set error "flock on ${file} failed with status ${rc}; this is not contention"
        return 1
    fi
    if ! _cpb_lock_identity "${host}" "${fd}"; then
        exec {fd}<&-
        _cpb_lock_set unsafe "lock ${file} changed while it was taken: the held descriptor is not the file at that path"
        return 1
    fi
    # registered first, so the programs run by the recheck never inherit it
    CPB_LOCK_FD="${fd}"
    if ! _cpb_lock_recheck "${dir}" "${file}" "${dirid}"; then
        exec {fd}<&-
        CPB_LOCK_FD='' CPB_LOCK_ID=''
        CPB_LOCK_DETAIL+=' (found after the lock was taken; released)'
        return 1
    fi
    _cpb_lock_set held "exclusive lock ${file} held"
}

# cpb_lock_probe <state dir>: read-only. Returns 0 when the lock is held,
# CPB_EXIT_LOCK when it is busy, 1 otherwise. Creates nothing.
cpb_lock_probe() {
    local dir="$1" file hd hf
    file="$(cpb_lock_path "${dir}")"
    hd="$(cpb_host_path "${dir}")" hf="$(cpb_host_path "${file}")"
    CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD='' CPB_LOCK_ID=''
    _cpb_lock_ancestors "${dir%/*}" || return 1
    if [[ ! -e "${hd}" && ! -L "${hd}" ]]; then
        _cpb_lock_set unprovisioned "state directory absent (${dir}): lock not provisioned"
        return 1
    fi
    _cpb_lock_object "${dir}" directory 'state directory' || return 1
    if [[ ! -x "${hd}" ]]; then
        _cpb_lock_set denied "state directory ${dir} cannot be searched (permission denied)"
        return 1
    fi
    if [[ ! -e "${hf}" && ! -L "${hf}" ]]; then
        _cpb_lock_set unprovisioned "lock file absent (${file}): lock not provisioned"
        return 1
    fi
    _cpb_lock_object "${file}" 'regular file' lock || return 1
    _cpb_lock_take "${file}" "${dir}"
}

# cpb_lock_provision <state dir>: mutating operations only. Creates the
# state directory (never its parents) and the lock file when absent,
# validates what exists (never changing or replacing it), then takes the
# lock. Returns CPB_EXIT_LOCK when busy, 1 on any other failure.
cpb_lock_provision() {
    local dir="$1" file hd hf
    file="$(cpb_lock_path "${dir}")"
    hd="$(cpb_host_path "${dir}")" hf="$(cpb_host_path "${file}")"
    CPB_LOCK_STATE='' CPB_LOCK_DETAIL='' CPB_LOCK_FD='' CPB_LOCK_ID=''
    if ! _cpb_lock_ancestors "${dir%/*}"; then
        [[ "${CPB_LOCK_STATE}" != unprovisioned ]] ||
            _cpb_lock_set unsafe "parent of ${dir} does not exist; it is never created"
        return 1
    fi
    if [[ ! -e "${hd}" && ! -L "${hd}" ]]; then
        # another process may create it at the same moment: validate after
        mkdir -m 0700 -- "${hd}" 2>/dev/null || [[ -d "${hd}" ]] || {
            _cpb_lock_set error "state directory ${dir} cannot be created"
            return 1
        }
    fi
    _cpb_lock_object "${dir}" directory 'state directory' || return 1
    if [[ ! -e "${hf}" && ! -L "${hf}" ]]; then
        (umask 077 && set -o noclobber && : >"${hf}") 2>/dev/null || [[ -e "${hf}" || -L "${hf}" ]] || {
            _cpb_lock_set error "lock file ${file} cannot be created"
            return 1
        }
    fi
    _cpb_lock_object "${file}" 'regular file' lock || return 1
    _cpb_lock_take "${file}" "${dir}"
}

# cpb_lock_require: guard for mutating code paths.
cpb_lock_require() {
    [[ "${CPB_LOCK_STATE}" == held && -n "${CPB_LOCK_FD}" ]]
}
