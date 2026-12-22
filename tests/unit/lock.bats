#!/usr/bin/env bats
# lib/lock.sh: one stable lock identity, <state dir>/lock, for every
# operation (architecture §6, Decision 1 of P04). The read-only check never
# creates the state directory or the lock file; mutating operations
# provision them and never proceed without the exclusive lock.
#
# Isolation (P04-A2): every test runs against a mapped fixture host
# ($ROOT, test mode), so ownership comes from explicit synthetic evidence
# (the fixture's stat reports UID 0 unless data/stat says otherwise) and
# never from how the surrounding environment maps its real filesystem
# root. The lock owner is the production value (root, UID 0). Opening,
# flock, contention, descriptor identity and release use the real files
# below $ROOT. Real ownership semantics are covered by lock-native.bats.
# Every negative test asserts the specific reason it expects.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/lock.sh
    source "${CPB_REPO_ROOT}/lib/lock.sh"
    # shellcheck source=lib/host.sh
    source "${CPB_REPO_ROOT}/lib/host.sh"
    ROOT="${BATS_TEST_TMPDIR}/host"
    mkdir -p "${ROOT}/bin" "${ROOT}/var/lib"
    chmod 0755 "${ROOT}" "${ROOT}/bin" "${ROOT}/var" "${ROOT}/var/lib"
    cp "${CHECK_BIN}"/* "${ROOT}/bin/"
    put identity 'euid=0'
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init_test "${ROOT}"
    [[ "${CPB_LOCK_OWNER}" == 0 ]]
    STATE=/var/lib/cwp-php-builder
    HS="${ROOT}${STATE}"
    HOLDER_PID=''
}

teardown() {
    if [[ -n "${HOLDER_PID}" ]]; then
        kill "${HOLDER_PID}" 2>/dev/null || true
        wait "${HOLDER_PID}" 2>/dev/null || true
    fi
    chmod -R u+rwx "${ROOT}" 2>/dev/null || true
}

# hold_lock <host file>: hold an exclusive flock in the background.
hold_lock() {
    local ready="${BATS_TEST_TMPDIR}/held"
    rm -f "${ready}"
    # exec: the process that holds the descriptor is the one killed later
    bash -c 'exec 9<"$1" && flock -x 9 && touch "$2" && exec sleep 60' _ "$1" "${ready}" >/dev/null 2>&1 3>&- &
    HOLDER_PID=$!
    local _
    for _ in $(seq 1 100); do
        [[ -e "${ready}" ]] && return 0
        sleep 0.05
    done
    return 1
}

provisioned() {
    mkdir -m 0700 "${HS}"
    (umask 077 && : >"${HS}/lock")
}

# in_child <command>: run <command> in a new shell with the same mapped host.
in_child() {
    bash -c 'source "$1/lib/util.sh"; source "$1/lib/lock.sh"; source "$1/lib/host.sh"
        CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init_test "$2" || exit 99
        '"$1" _ "${CPB_REPO_ROOT}" "${ROOT}"
}

# outcome <function> <args...>: run in this shell (so the outputs stay
# visible) and set OUTCOME to "<state> <status>".
outcome() {
    local rc=0
    "$@" || rc=$?
    OUTCOME="${CPB_LOCK_STATE} ${rc}"
}

# expect <state> <status> <detail part>: the outcome and its exact reason.
expect() {
    [[ "${OUTCOME}" == "$1 $2" ]] || {
        printf 'expected "%s %s", got "%s" (%s)\n' "$1" "$2" "${OUTCOME}" "${CPB_LOCK_DETAIL}" >&2
        return 1
    }
    [[ "${CPB_LOCK_DETAIL}" == *"$3"* ]] || {
        printf 'expected detail containing "%s", got "%s"\n' "$3" "${CPB_LOCK_DETAIL}" >&2
        return 1
    }
    [[ "$1" == held || -z "${CPB_LOCK_FD}" ]]
}

lock_is_free() {
    flock -n -E 200 -x "${HS}/lock" true
}

@test "lock: the lock path is the dedicated file in the state directory" {
    run cpb_lock_path "${STATE}"
    assert_success
    assert_output "${STATE}/lock"
}

@test "lock: probe acquires a free provisioned lock (positive control)" {
    provisioned
    outcome cpb_lock_probe "${STATE}"
    expect held 0 "exclusive lock ${STATE}/lock held"
    [[ -n "${CPB_LOCK_FD}" ]]
}

@test "lock: probe reports a busy lock" {
    provisioned
    hold_lock "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect busy "${CPB_EXIT_LOCK}" 'is held by another operation'
}

@test "lock: probe never creates the state directory" {
    outcome cpb_lock_probe "${STATE}"
    expect unprovisioned 1 'state directory absent (/var/lib/cwp-php-builder)'
    [[ ! -e "${HS}" ]]
}

@test "lock: probe never creates the lock file" {
    mkdir -m 0700 "${HS}"
    outcome cpb_lock_probe "${STATE}"
    expect unprovisioned 1 'lock file absent (/var/lib/cwp-php-builder/lock)'
    [[ -z "$(ls -A "${HS}")" ]]
}

@test "lock: an absent ancestor is an unprovisioned lock, and nothing is created" {
    rm -rf "${ROOT:?}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect unprovisioned 1 '/var/lib absent'
    [[ ! -e "${ROOT}/var/lib" ]]
}

@test "lock: probe leaves the lock file unchanged" {
    provisioned
    touch -d '2001-01-01 00:00:00' "${HS}/lock"
    local before
    before="$(stat -c '%s %Y %a %i' "${HS}/lock")"
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
    [[ "$(stat -c '%s %Y %a %i' "${HS}/lock")" == "${before}" ]]
}

@test "lock: an unreadable lock file is reported as denied" {
    ((EUID != 0)) || skip 'root reads any file'
    provisioned
    chmod 000 "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect denied 1 'cannot be opened (permission denied)'
}

@test "lock: an unsearchable state directory is reported as denied, not absent" {
    ((EUID != 0)) || skip 'root searches any directory'
    provisioned
    chmod 0500 "${HS}"
    chmod 0000 "${HS}"
    outcome cpb_lock_probe "${STATE}"
    chmod 0700 "${HS}"
    expect denied 1 'cannot be searched (permission denied)'
}

@test "lock: a symlinked lock file is unsafe and not used" {
    mkdir -m 0700 "${HS}"
    : >"${ROOT}/elsewhere"
    ln -s /elsewhere "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'lock /var/lib/cwp-php-builder/lock is a symbolic link'
}

@test "lock: a lock that is not a regular file is unsafe" {
    mkdir -p "${HS}/lock"
    chmod 0700 "${HS}" "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'is not a regular file (directory)'
}

@test "lock: provisioning creates a private directory and lock file, then holds it" {
    outcome cpb_lock_provision "${STATE}"
    expect held 0 held
    [[ "$(stat -c %a "${HS}")" == 700 ]]
    [[ "$(stat -c %a "${HS}/lock")" == 600 ]]
}

@test "lock: provisioning keeps an existing lock file and its identity" {
    provisioned
    local inode
    inode="$(stat -c %i "${HS}/lock")"
    outcome cpb_lock_provision "${STATE}"
    expect held 0 held
    [[ "$(stat -c %i "${HS}/lock")" == "${inode}" ]]
}

@test "lock: provisioning never creates missing parents" {
    outcome cpb_lock_provision /var/lib/a/b/state
    expect unsafe 1 'parent of /var/lib/a/b/state does not exist; it is never created'
    [[ ! -e "${ROOT}/var/lib/a" ]]
}

@test "lock: provisioning refuses a symlinked state directory" {
    mkdir -m 0700 "${ROOT}/real"
    ln -s /real "${HS}"
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder is a symbolic link'
    [[ ! -e "${ROOT}/real/lock" ]]
}

@test "lock: a mutating operation gets exit 6 for a busy lock" {
    provisioned
    hold_lock "${HS}/lock"
    outcome cpb_lock_provision "${STATE}"
    expect busy "${CPB_EXIT_LOCK}" 'is held by another operation'
}

@test "lock: cpb_lock_require refuses without a held lock" {
    run cpb_lock_require
    assert_failure
    provisioned
    outcome cpb_lock_provision "${STATE}"
    expect held 0 held
    run cpb_lock_require
    assert_success
}

@test "lock: the lock is released when its holder exits" {
    provisioned
    hold_lock "${HS}/lock"
    run lock_is_free
    assert_failure 200
    kill "${HOLDER_PID}"
    wait "${HOLDER_PID}" 2>/dev/null || true
    HOLDER_PID=''
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
}

@test "lock: a second process sees the lock busy while the first holds it" {
    provisioned
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
    # shellcheck disable=SC2016 # expanded by the child shell
    run in_child 'rc=0; cpb_lock_probe "/var/lib/cwp-php-builder" || rc=$?; echo "${CPB_LOCK_STATE}"; exit "${rc}"'
    assert_failure "${CPB_EXIT_LOCK}"
    assert_output busy
}

# --- CR-P04-013: safety, errors and descriptor lifetime -------------------------

@test "lock: an insecure lock file mode is unsafe and never opened" {
    provisioned
    chmod 0666 "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'is writable by group or others (mode 666)'
    chmod 0620 "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'is writable by group or others (mode 620)'
    chmod 0600 "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
}

@test "lock: a state directory writable by group or others is unsafe" {
    provisioned
    chmod 0770 "${HS}"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder is writable by group or others (mode 770)'
    chmod 0707 "${HS}"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'writable by group or others (mode 707)'
}

@test "lock: a lock or state directory of another owner is unsafe" {
    provisioned
    put data/stat '/var/lib/cwp-php-builder/lock|4242|0|600|regular file|ctx'
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'lock /var/lib/cwp-php-builder/lock is owned by UID 4242, not by root'
    put data/stat '/var/lib/cwp-php-builder|4242|0|700|directory|ctx'
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder is owned by UID 4242, not by root'
}

@test "lock: an ancestor of another owner is unsafe" {
    provisioned
    put data/stat '/var|4242|0|755|directory|ctx'
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var is not owned by root'
}

@test "lock: a dangling symbolic link as lock is unsafe and never followed" {
    mkdir -m 0700 "${HS}"
    ln -s /nowhere "${HS}/lock"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'is a symbolic link'
    [[ ! -e "${ROOT}/nowhere" ]]
}

@test "lock: a FIFO as lock is unsafe and never opened" {
    mkdir -m 0700 "${HS}"
    mkfifo -m 0600 "${HS}/lock"
    run timeout 10 bash -c 'source "$1/lib/util.sh"; source "$1/lib/lock.sh"; source "$1/lib/host.sh"
        CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init_test "$2" || exit 99
        cpb_lock_probe /var/lib/cwp-php-builder; echo "${CPB_LOCK_STATE}|${CPB_LOCK_DETAIL}"' _ "${CPB_REPO_ROOT}" "${ROOT}"
    assert_output 'unsafe|lock /var/lib/cwp-php-builder/lock is not a regular file (fifo)'
}

@test "lock: a symbolic link as state directory is unsafe" {
    mkdir -m 0700 "${ROOT}/real"
    : >"${ROOT}/real/lock"
    ln -s /real "${HS}"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder is a symbolic link'
}

@test "lock: a state directory below a directory others can write is unsafe" {
    provisioned
    chmod 0777 "${ROOT}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is writable by group or others'
    chmod 0755 "${ROOT}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
}

# --- P04-A2: the path to the state directory is resolved, never trusted --------

# link_ancestor <target> <link text>: /var/lib becomes a symbolic link
# whose text is <link text>; <target> (relative to $ROOT) gets a safe state
# directory and lock, so only the link itself can be the reason.
link_ancestor() {
    mkdir -p "${ROOT}/$1/cwp-php-builder"
    chmod 0700 "${ROOT}/$1/cwp-php-builder"
    : >"${ROOT}/$1/cwp-php-builder/lock"
    chmod 0600 "${ROOT}/$1/cwp-php-builder/lock"
    rm -rf "${ROOT:?}/var/lib"
    ln -s "$2" "${ROOT}/var/lib"
}

@test "lock: a root-owned symbolic link ancestor to a writable directory is unsafe" {
    link_ancestor back /back
    chmod 0777 "${ROOT}/back"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is a symbolic link; the path of the state directory must consist of real directories'
}

@test "lock: a symbolic link ancestor is refused even when its destination is safe" {
    link_ancestor safe /safe
    chmod 0755 "${ROOT}/safe"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is a symbolic link'
    # positive control: the same state directory at a real path is accepted
    rm "${ROOT}/var/lib"
    mv "${ROOT}/safe" "${ROOT}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
}

@test "lock: relative, absolute and dangling symbolic link ancestors are refused" {
    link_ancestor rel ../rel
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is a symbolic link'
    rm "${ROOT}/var/lib"
    ln -s /missing "${ROOT}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is a symbolic link'
    rm "${ROOT}/var/lib"
    mkdir -p "${ROOT}/varreal/lib"
    chmod 0755 "${ROOT}/varreal" "${ROOT}/varreal/lib"
    rm -rf "${ROOT:?}/var"
    ln -s varreal "${ROOT}/var"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var is a symbolic link'
}

@test "lock: provisioning refuses a symbolic link ancestor and creates nothing through it" {
    link_ancestor back /back
    rm -rf "${ROOT}/back/cwp-php-builder"
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 '/var/lib is a symbolic link'
    [[ ! -e "${ROOT}/back/cwp-php-builder" ]]
}

@test "lock: an ancestor that is not a directory is unsafe" {
    rm -rf "${ROOT:?}/var/lib"
    : >"${ROOT}/var/lib"
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is not a directory (regular'
}

@test "lock: unresolvable ancestor ownership is an error, not absence or contention" {
    provisioned
    put data/stat '/var|x|0|755|directory|ctx'
    outcome cpb_lock_probe "${STATE}"
    expect error 1 '/var: ownership cannot be established (malformed)'
    put data/garbage/stat 'not a stat line'
    rm -f "${ROOT}/data/stat"
    outcome cpb_lock_probe "${STATE}"
    expect error 1 'ownership cannot be established (malformed)'
    rm -f "${ROOT}/data/garbage/stat"
    put data/fail/stat 'stat: Permission denied'
    outcome cpb_lock_probe "${STATE}"
    expect error 1 'ownership cannot be established (denied)'
}

@test "lock: a state directory replaced during acquisition releases the lock" {
    provisioned
    # each call reports a different identity (a counter file: the function
    # runs in a command substitution)
    # shellcheck disable=SC2329 # replaces the function for this test
    _cpb_lock_dir_id() {
        printf 'x\n' >>"${BATS_TEST_TMPDIR}/calls"
        printf '1:%s\n' "$(wc -l <"${BATS_TEST_TMPDIR}/calls")"
    }
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder changed while the lock was taken (found after the lock was taken; released)'
    run lock_is_free
    assert_success
}

@test "lock: a chain made unsafe during acquisition is found again and the lock released" {
    provisioned
    # shellcheck disable=SC2329 # wraps the program for this test
    flock() {
        command flock "$@" || return
        chmod 0777 "${ROOT}/var/lib"
    }
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 '/var/lib is writable by group or others (found after the lock was taken; released)'
    unset -f flock
    run lock_is_free
    assert_success
}

@test "lock: a flock failure is an error, never contention" {
    provisioned
    # shellcheck disable=SC2329 # replaces the program for this test
    flock() { return 69; }
    outcome cpb_lock_probe "${STATE}"
    expect error 1 'failed with status 69; this is not contention'
    # shellcheck disable=SC2329 # replaces the program for this test
    flock() { return 127; }
    outcome cpb_lock_probe "${STATE}"
    expect error 1 'failed with status 127; this is not contention'
}

@test "lock: a failed flock leaves no descriptor open on the lock" {
    provisioned
    local before after
    before="$(find "/proc/$$/fd" -mindepth 1 -maxdepth 1 | wc -l)"
    # shellcheck disable=SC2329 # replaces the program for this test
    flock() { return 69; }
    outcome cpb_lock_probe "${STATE}"
    expect error 1 'status 69'
    unset -f flock
    after="$(find "/proc/$$/fd" -mindepth 1 -maxdepth 1 | wc -l)"
    [[ "${before}" == "${after}" ]]
    run lock_is_free
    assert_success
}

@test "lock: the held descriptor is the file at the lock path" {
    provisioned
    outcome cpb_lock_probe "${STATE}"
    expect held 0 held
    [[ "${CPB_LOCK_ID}" == "$(stat -c '%d:%i' "${HS}/lock")" ]]
    [[ "$(stat -L -c '%d:%i' "/dev/fd/${CPB_LOCK_FD}")" == "${CPB_LOCK_ID}" ]]
    run lock_is_free
    assert_failure 200
}

@test "lock: a lock replaced while it is taken is unsafe" {
    provisioned
    # shellcheck disable=SC2329 # replaces the function for this test
    _cpb_lock_identity() { return 1; }
    outcome cpb_lock_probe "${STATE}"
    expect unsafe 1 'the held descriptor is not the file at that path'
    run lock_is_free
    assert_success
}

@test "lock: provisioning never accepts or changes an insecure existing directory" {
    mkdir -m 0777 "${HS}"
    chmod 0777 "${HS}"
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 'state directory /var/lib/cwp-php-builder is writable by group or others (mode 777)'
    [[ "$(stat -c %a "${HS}")" == 777 ]]
    [[ ! -e "${HS}/lock" ]]
}

@test "lock: provisioning never accepts or replaces an insecure existing lock file" {
    provisioned
    chmod 0666 "${HS}/lock"
    local inode
    inode="$(stat -c %i "${HS}/lock")"
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 'writable by group or others (mode 666)'
    [[ "$(stat -c '%a %i' "${HS}/lock")" == "666 ${inode}" ]]
}

@test "lock: provisioning refuses objects of another owner" {
    provisioned
    put data/stat '/var/lib/cwp-php-builder|4242|0|700|directory|ctx'
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 'owned by UID 4242, not by root'
}

@test "lock: provisioning refuses a dangling symbolic link and creates nothing through it" {
    mkdir -m 0700 "${HS}"
    ln -s /target "${HS}/lock"
    outcome cpb_lock_provision "${STATE}"
    expect unsafe 1 'is a symbolic link'
    [[ ! -e "${ROOT}/target" ]]
}

@test "lock: provisioning accepts a state directory created concurrently, after validating it" {
    # shellcheck disable=SC2329 # wraps the program for this test
    mkdir() {
        command mkdir "$@"
        return 1
    }
    outcome cpb_lock_provision "${STATE}"
    expect held 0 held
    [[ "$(stat -c %a "${HS}")" == 700 ]]
}
