#!/usr/bin/env bats
# lib/lock.sh: one stable lock identity, <state dir>/lock, for every
# operation (architecture §6, Decision 1 of P04). The read-only check never
# creates the state directory or the lock file; mutating operations
# provision them and never proceed without the exclusive lock.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/lock.sh
    source "${CPB_REPO_ROOT}/lib/lock.sh"
    # shellcheck source=lib/host.sh
    source "${CPB_REPO_ROOT}/lib/host.sh"
    cpb_host_init ''
    # production expects root; these unit tests own their state directory
    CPB_LOCK_OWNER="$(id -u)"
    STATE="${BATS_TEST_TMPDIR}/state"
    HOLDER_PID=''
}

teardown() {
    if [[ -n "${HOLDER_PID}" ]]; then
        kill "${HOLDER_PID}" 2>/dev/null || true
        wait "${HOLDER_PID}" 2>/dev/null || true
    fi
}

# hold_lock <file>: hold an exclusive flock on <file> in the background.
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
    mkdir -m 0700 "${STATE}"
    (umask 077 && : >"${STATE}/lock")
}

@test "lock: the lock path is the dedicated file in the state directory" {
    run cpb_lock_path "${STATE}"
    assert_success
    assert_output "${STATE}/lock"
}

@test "lock: probe acquires a free provisioned lock" {
    provisioned
    cpb_lock_probe "${STATE}"
    [[ "${CPB_LOCK_STATE}" == held ]]
}

@test "lock: probe reports a busy lock" {
    provisioned
    hold_lock "${STATE}/lock"
    run cpb_lock_probe "${STATE}"
    assert_failure "${CPB_EXIT_LOCK}"
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == busy ]]
}

@test "lock: probe never creates the state directory" {
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == unprovisioned ]]
    [[ "${CPB_LOCK_DETAIL}" == *'state directory absent'* ]]
    [[ ! -e "${STATE}" ]]
}

@test "lock: probe never creates the lock file" {
    mkdir -m 0700 "${STATE}"
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == unprovisioned ]]
    [[ "${CPB_LOCK_DETAIL}" == *'lock file absent'* ]]
    [[ -z "$(ls -A "${STATE}")" ]]
}

@test "lock: probe leaves the lock file unchanged" {
    provisioned
    touch -d '2001-01-01 00:00:00' "${STATE}/lock"
    local before
    before="$(stat -c '%s %Y %a' "${STATE}/lock")"
    cpb_lock_probe "${STATE}"
    [[ "$(stat -c '%s %Y %a' "${STATE}/lock")" == "${before}" ]]
}

@test "lock: an unreadable lock file is reported as denied" {
    ((EUID != 0)) || skip 'root reads any file'
    provisioned
    chmod 000 "${STATE}/lock"
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == denied ]]
}

@test "lock: an unsearchable state directory is reported as denied, not absent" {
    ((EUID != 0)) || skip 'root searches any directory'
    provisioned
    chmod 000 "${STATE}"
    cpb_lock_probe "${STATE}" || true
    chmod 700 "${STATE}"
    [[ "${CPB_LOCK_STATE}" == denied ]]
}

@test "lock: a symlinked lock file is unsafe and not used" {
    mkdir -m 0700 "${STATE}"
    : >"${BATS_TEST_TMPDIR}/elsewhere"
    ln -s "${BATS_TEST_TMPDIR}/elsewhere" "${STATE}/lock"
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == unsafe ]]
}

@test "lock: a lock that is not a regular file is unsafe" {
    mkdir -p "${STATE}/lock"
    cpb_lock_probe "${STATE}" || true
    [[ "${CPB_LOCK_STATE}" == unsafe ]]
}

@test "lock: provisioning creates a private directory and lock file, then holds it" {
    cpb_lock_provision "${STATE}"
    [[ "$(stat -c %a "${STATE}")" == 700 ]]
    [[ "$(stat -c %a "${STATE}/lock")" == 600 ]]
    [[ "${CPB_LOCK_STATE}" == held ]]
}

@test "lock: provisioning keeps an existing lock file and its identity" {
    provisioned
    local inode
    inode="$(stat -c %i "${STATE}/lock")"
    cpb_lock_provision "${STATE}"
    [[ "$(stat -c %i "${STATE}/lock")" == "${inode}" ]]
}

@test "lock: provisioning never creates missing parents" {
    run cpb_lock_provision "${BATS_TEST_TMPDIR}/a/b/state"
    assert_failure
    [[ ! -e "${BATS_TEST_TMPDIR}/a" ]]
}

@test "lock: provisioning refuses a symlinked state directory" {
    mkdir "${BATS_TEST_TMPDIR}/real"
    ln -s "${BATS_TEST_TMPDIR}/real" "${STATE}"
    run cpb_lock_provision "${STATE}"
    assert_failure
    [[ ! -e "${BATS_TEST_TMPDIR}/real/lock" ]]
}

@test "lock: a mutating operation gets exit 6 for a busy lock" {
    provisioned
    hold_lock "${STATE}/lock"
    run cpb_lock_provision "${STATE}"
    assert_failure "${CPB_EXIT_LOCK}"
}

@test "lock: cpb_lock_require refuses without a held lock" {
    run cpb_lock_require
    assert_failure
    provisioned
    cpb_lock_provision "${STATE}"
    run cpb_lock_require
    assert_success
}

@test "lock: the lock is released when its holder exits" {
    provisioned
    hold_lock "${STATE}/lock"
    kill "${HOLDER_PID}"
    wait "${HOLDER_PID}" 2>/dev/null || true
    HOLDER_PID=''
    cpb_lock_probe "${STATE}"
    [[ "${CPB_LOCK_STATE}" == held ]]
}

@test "lock: a second process sees the lock busy while the first holds it" {
    provisioned
    cpb_lock_probe "${STATE}"
    run bash -c 'source "$1/lib/util.sh"; source "$1/lib/lock.sh"; source "$1/lib/host.sh"; cpb_host_init ""
        CPB_LOCK_OWNER="$(id -u)"; rc=0; cpb_lock_probe "$2" || rc=$?; echo "${CPB_LOCK_STATE}"; exit "${rc}"' _ \
        "${CPB_REPO_ROOT}" "${STATE}"
    assert_failure "${CPB_EXIT_LOCK}"
    assert_output busy
}

# --- CR-P04-013: safety, errors and descriptor lifetime -------------------------

# outcome <function> <args...>: run in this shell (so the outputs stay
# visible) and set OUTCOME to "<state> <status>".
outcome() {
    local rc=0
    "$@" || rc=$?
    OUTCOME="${CPB_LOCK_STATE} ${rc}"
}

@test "lock: an insecure lock file mode is unsafe and never opened" {
    provisioned
    chmod 0666 "${STATE}/lock"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == *'writable by group or others (mode 666)'* ]]
    [[ -z "${CPB_LOCK_FD}" ]]
    chmod 0620 "${STATE}/lock"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
}

@test "lock: a state directory writable by group or others is unsafe" {
    provisioned
    chmod 0770 "${STATE}"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    chmod 0707 "${STATE}"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
}

@test "lock: a lock or state directory of another owner is unsafe" {
    provisioned
    CPB_LOCK_OWNER=4242
    # the ancestors (owned by this user) would be refused first; their own
    # rule is tested separately
    # shellcheck disable=SC2329 # replaces the program or function for this test
    _cpb_lock_ancestors() { return 0; }
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == *"owned by UID $(id -u), not by root"* ]]
}

@test "lock: a dangling symbolic link as lock is unsafe and never followed" {
    mkdir -m 0700 "${STATE}"
    ln -s "${BATS_TEST_TMPDIR}/nowhere" "${STATE}/lock"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ ! -e "${BATS_TEST_TMPDIR}/nowhere" ]]
}

@test "lock: a FIFO as lock is unsafe and never opened" {
    mkdir -m 0700 "${STATE}"
    mkfifo -m 0600 "${STATE}/lock"
    run timeout 10 bash -c 'source "$1/lib/util.sh"; source "$1/lib/lock.sh"; source "$1/lib/host.sh"; cpb_host_init ""
        CPB_LOCK_OWNER="$(id -u)"; cpb_lock_probe "$2"; echo "${CPB_LOCK_STATE}"' _ "${CPB_REPO_ROOT}" "${STATE}"
    assert_output unsafe
}

@test "lock: a symbolic link as state directory is unsafe" {
    mkdir -m 0700 "${BATS_TEST_TMPDIR}/real"
    : >"${BATS_TEST_TMPDIR}/real/lock"
    ln -s "${BATS_TEST_TMPDIR}/real" "${STATE}"
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
}

@test "lock: a state directory below a directory others can write is unsafe" {
    mkdir -m 0777 "${BATS_TEST_TMPDIR}/open"
    chmod 0777 "${BATS_TEST_TMPDIR}/open"
    mkdir -m 0700 "${BATS_TEST_TMPDIR}/open/state"
    : >"${BATS_TEST_TMPDIR}/open/state/lock"
    outcome cpb_lock_probe "${BATS_TEST_TMPDIR}/open/state"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == *'/open is writable by group or others'* ]]
}

@test "lock: a flock failure is an error, never contention" {
    provisioned
    # shellcheck disable=SC2329 # replaces the program or function for this test
    flock() { return 69; }
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'error 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == *'failed with status 69; this is not contention'* ]]
    [[ -z "${CPB_LOCK_FD}" ]]
    # shellcheck disable=SC2329 # replaces the program or function for this test
    flock() { return 127; }
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'error 1' ]]
}

@test "lock: a failed flock leaves no descriptor open on the lock" {
    provisioned
    local before after
    before="$(find "/proc/$$/fd" -mindepth 1 -maxdepth 1 | wc -l)"
    # shellcheck disable=SC2329 # replaces the program or function for this test
    flock() { return 69; }
    cpb_lock_probe "${STATE}" || true
    unset -f flock
    after="$(find "/proc/$$/fd" -mindepth 1 -maxdepth 1 | wc -l)"
    [[ "${before}" == "${after}" ]]
    # and the lock is free for another process
    run flock -n -x "${STATE}/lock" true
    assert_success
}

@test "lock: an unreadable ancestor is an error, not an absent lock" {
    # shellcheck disable=SC2329 # replaces the program or function for this test
    flock() { return 0; }
    # shellcheck disable=SC2329 # replaces the program or function for this test
    stat() { return 1; }
    # shellcheck disable=SC2329 # replaces the program or function for this test
    cpb_capture() {
        CPB_EV=failed CPB_OUT='' CPB_RC=1
        return 1
    }
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'error 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == *'ownership cannot be established (failed)'* ]]
}

@test "lock: the held descriptor is the file at the lock path" {
    provisioned
    cpb_lock_probe "${STATE}"
    [[ "${CPB_LOCK_ID}" == "$(stat -c '%d:%i' "${STATE}/lock")" ]]
    [[ "$(stat -L -c '%d:%i' "/dev/fd/${CPB_LOCK_FD}")" == "${CPB_LOCK_ID}" ]]
}

@test "lock: a lock replaced while it is taken is unsafe" {
    provisioned
    # shellcheck disable=SC2329 # replaces the program or function for this test
    _cpb_lock_identity() { return 1; }
    outcome cpb_lock_probe "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ -z "${CPB_LOCK_FD}" ]]
}

@test "lock: provisioning never accepts or changes an insecure existing directory" {
    mkdir -m 0777 "${STATE}"
    chmod 0777 "${STATE}"
    outcome cpb_lock_provision "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ "$(stat -c %a "${STATE}")" == 777 ]]
    [[ ! -e "${STATE}/lock" ]]
}

@test "lock: provisioning never accepts or replaces an insecure existing lock file" {
    provisioned
    chmod 0666 "${STATE}/lock"
    local inode
    inode="$(stat -c %i "${STATE}/lock")"
    outcome cpb_lock_provision "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ "$(stat -c '%a %i' "${STATE}/lock")" == "666 ${inode}" ]]
}

@test "lock: provisioning refuses objects of another owner" {
    provisioned
    CPB_LOCK_OWNER=4242
    outcome cpb_lock_provision "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
}

@test "lock: provisioning refuses a dangling symbolic link and creates nothing through it" {
    mkdir -m 0700 "${STATE}"
    ln -s "${BATS_TEST_TMPDIR}/target" "${STATE}/lock"
    outcome cpb_lock_provision "${STATE}"
    [[ "${OUTCOME}" == 'unsafe 1' ]]
    [[ ! -e "${BATS_TEST_TMPDIR}/target" ]]
}

@test "lock: provisioning accepts a state directory created concurrently, after validating it" {
    # shellcheck disable=SC2329 # replaces the program or function for this test
    mkdir() {
        command mkdir "$@"
        return 1
    }
    outcome cpb_lock_provision "${STATE}"
    [[ "${OUTCOME}" == 'held 0' ]]
    [[ "$(stat -c %a "${STATE}")" == 700 ]]
}
