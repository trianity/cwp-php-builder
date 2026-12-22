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
    cpb_lock_probe "${STATE}/lock"
    [[ "${CPB_LOCK_STATE}" == held ]]
}

@test "lock: probe reports a busy lock" {
    provisioned
    hold_lock "${STATE}/lock"
    run cpb_lock_probe "${STATE}/lock"
    assert_failure "${CPB_EXIT_LOCK}"
    cpb_lock_probe "${STATE}/lock" || true
    [[ "${CPB_LOCK_STATE}" == busy ]]
}

@test "lock: probe never creates the state directory" {
    cpb_lock_probe "${STATE}/lock" || true
    [[ "${CPB_LOCK_STATE}" == unprovisioned ]]
    [[ "${CPB_LOCK_DETAIL}" == *'state directory absent'* ]]
    [[ ! -e "${STATE}" ]]
}

@test "lock: probe never creates the lock file" {
    mkdir -m 0700 "${STATE}"
    cpb_lock_probe "${STATE}/lock" || true
    [[ "${CPB_LOCK_STATE}" == unprovisioned ]]
    [[ "${CPB_LOCK_DETAIL}" == *'lock file absent'* ]]
    [[ -z "$(ls -A "${STATE}")" ]]
}

@test "lock: probe leaves the lock file unchanged" {
    provisioned
    touch -d '2001-01-01 00:00:00' "${STATE}/lock"
    local before
    before="$(stat -c '%s %Y %a' "${STATE}/lock")"
    cpb_lock_probe "${STATE}/lock"
    [[ "$(stat -c '%s %Y %a' "${STATE}/lock")" == "${before}" ]]
}

@test "lock: an unreadable lock file is reported as denied" {
    ((EUID != 0)) || skip 'root reads any file'
    provisioned
    chmod 000 "${STATE}/lock"
    cpb_lock_probe "${STATE}/lock" || true
    [[ "${CPB_LOCK_STATE}" == denied ]]
}

@test "lock: an unsearchable state directory is reported as denied, not absent" {
    ((EUID != 0)) || skip 'root searches any directory'
    provisioned
    chmod 000 "${STATE}"
    cpb_lock_probe "${STATE}/lock" || true
    chmod 700 "${STATE}"
    [[ "${CPB_LOCK_STATE}" == denied ]]
}

@test "lock: a symlinked lock file is unsafe and not used" {
    mkdir -m 0700 "${STATE}"
    : >"${BATS_TEST_TMPDIR}/elsewhere"
    ln -s "${BATS_TEST_TMPDIR}/elsewhere" "${STATE}/lock"
    cpb_lock_probe "${STATE}/lock" || true
    [[ "${CPB_LOCK_STATE}" == unsafe ]]
}

@test "lock: a lock that is not a regular file is unsafe" {
    mkdir -p "${STATE}/lock"
    cpb_lock_probe "${STATE}/lock" || true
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
    cpb_lock_probe "${STATE}/lock"
    [[ "${CPB_LOCK_STATE}" == held ]]
}

@test "lock: a second process sees the lock busy while the first holds it" {
    provisioned
    cpb_lock_probe "${STATE}/lock"
    run bash -c 'source "$1/lib/util.sh"; source "$1/lib/lock.sh"; rc=0; cpb_lock_probe "$2" || rc=$?; echo "${CPB_LOCK_STATE}"; exit "${rc}"' _ \
        "${CPB_REPO_ROOT}" "${STATE}/lock"
    assert_failure "${CPB_EXIT_LOCK}"
    assert_output busy
}
