#!/usr/bin/env bats
# check and the operation lock (CR-P04-013; P04-D1 as clarified by the
# operator): only a held lock makes exit 0 possible. Missing, inaccessible
# or unsafe lock infrastructure and lock errors let read-only discovery
# continue and fail the result (exit 2, or 10 with manual work); confirmed
# contention is exit 6 before any discovery. check never creates, changes
# or replaces the state directory or the lock file.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    STATE="${ROOT}/var/lib/cwp-php-builder"
    LOCK="${STATE}/lock"
    HOLDER_PID=''
}

teardown() {
    if [[ -n "${HOLDER_PID}" ]]; then
        kill -9 "${HOLDER_PID}" 2>/dev/null || true
        wait "${HOLDER_PID}" 2>/dev/null || true
    fi
    chmod -R u+rwx "${ROOT}" 2>/dev/null || true
}

# failed_lock <evidence> <message part>: exit 2, complete report, a FAIL
# lock finding, no pass, nothing changed.
failed_lock() {
    run_check
    assert_failure 2
    run finding_line lock.operation
    assert_output --regexp "^FAIL +lock\\.operation \\[$1\\] "
    assert_output --partial "$2"
    assert_output --partial 'exclusive execution not established'
    run_check
    assert_line --regexp '^\[fingerprint\]$'
    assert_line 'result: FAIL (exit 2)'
    refute_line --regexp '^result: PASS'
    [[ "${output}" != *"${ROOT}"* ]] || {
        echo 'the fixture path leaked into the report' >&2
        return 1
    }
}

snapshot() {
    (cd "${ROOT}/var/lib" && find . -printf '%p %y %m %i %s %T@ %l\n' | LC_ALL=C sort)
}

@test "lock check: a held lock is the only way to pass" {
    run_check
    assert_success
    finding PASS lock.operation
    assert_line 'result: PASS'
    run grep -rn 'PASS WITHOUT LOCK' "${CPB_REPO_ROOT}/lib" "${BUILD_SH}"
    assert_failure
}

@test "lock check: an absent state directory fails, discovery continues, nothing is created" {
    rm -rf "${STATE}"
    failed_lock absent 'state directory absent (/var/lib/cwp-php-builder)'
    [[ ! -e "${STATE}" ]]
}

@test "lock check: an absent lock file fails and is not created" {
    rm -f "${LOCK}"
    failed_lock absent 'lock file absent (/var/lib/cwp-php-builder/lock)'
    [[ ! -e "${LOCK}" ]]
}

@test "lock check: an inaccessible lock fails without claiming contention" {
    chmod 000 "${LOCK}"
    failed_lock denied 'cannot be opened (permission denied)'
}

@test "lock check: an unsearchable state directory fails as denied" {
    chmod 000 "${STATE}"
    run_check
    assert_failure 2
    run finding_line lock.operation
    assert_output --regexp '^FAIL +lock\.operation \[denied\] '
}

@test "lock check: a symbolic link as lock is unsafe and never used" {
    rm -f "${LOCK}"
    put var/lib/cwp-php-builder/real-lock
    ln -s real-lock "${LOCK}"
    failed_lock untrusted 'is a symbolic link'
}

@test "lock check: a dangling symbolic link as lock is unsafe" {
    rm -f "${LOCK}"
    ln -s /nowhere "${LOCK}"
    failed_lock untrusted 'is a symbolic link'
}

@test "lock check: a lock that is not a regular file is unsafe" {
    rm -f "${LOCK}"
    mkdir "${LOCK}"
    failed_lock untrusted 'is not a regular file (directory)'
    rmdir "${LOCK}"
    mkfifo -m 0600 "${LOCK}"
    failed_lock untrusted 'is not a regular file (fifo)'
}

@test "lock check: an insecure lock mode is unsafe and left unchanged" {
    chmod 0666 "${LOCK}"
    failed_lock untrusted 'writable by group or others (mode 666)'
    [[ "$(stat -c %a "${LOCK}")" == 666 ]]
}

@test "lock check: a state directory others can write is unsafe" {
    chmod 0777 "${STATE}"
    failed_lock untrusted 'state directory /var/lib/cwp-php-builder is writable by group or others'
}

@test "lock check: a lock or state directory of another owner is unsafe" {
    put data/stat '/var/lib/cwp-php-builder/lock|1001|1001|600|regular file|system_u:object_r:var_lib_t:s0'
    failed_lock untrusted 'owned by UID 1001, not by root'
    put data/stat '/var/lib/cwp-php-builder|1001|1001|700|directory|system_u:object_r:var_lib_t:s0'
    failed_lock untrusted 'owned by UID 1001, not by root'
}

@test "lock check: an unsafe ancestor of the state directory is unsafe" {
    chmod 0775 "${ROOT}/var/lib"
    failed_lock untrusted '/var/lib is writable by group or others'
}

@test "lock check: lock metadata that cannot be read is an error, not contention" {
    put data/stat '/var/lib/cwp-php-builder/lock|x|0|600|regular file|ctx'
    failed_lock failed 'ownership cannot be established (malformed)'
}

@test "lock check: unsafe or missing lock infrastructure never hides manual work" {
    chmod 0666 "${LOCK}"
    put var/lib/cwp-php-builder/journal/op-1 operation=activate state=locked state=inventoried
    run_check
    assert_failure 10
    finding FAIL lock.operation
    assert_line 'result: MANUAL INTERVENTION REQUIRED (exit 10)'
}

@test "lock check: check never changes the lock infrastructure" {
    local before
    before="$(snapshot)"
    run_check
    assert_success
    [[ "$(snapshot)" == "${before}" ]]
    chmod 0666 "${LOCK}"
    before="$(snapshot)"
    run_check
    assert_failure 2
    [[ "$(snapshot)" == "${before}" ]]
}

@test "lock check: programs run by check never hold the lock descriptor" {
    put data/record-fds
    run_check
    assert_success
    [[ -s "${ROOT}/data/fds" ]]
    run grep -F "${LOCK}" "${ROOT}/data/fds"
    assert_failure
}

@test "lock check: a killed check releases the lock even while its program still runs" {
    put data/hang/uname
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 CPB_TEST_TOOL_TIMEOUT=60 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14 >/dev/null 2>&1 3>&- &
    HOLDER_PID=$!
    local _
    for _ in $(seq 1 200); do
        [[ -e "${ROOT}/data/hanging-uname" ]] && break
        sleep 0.05
    done
    [[ -e "${ROOT}/data/hanging-uname" ]]
    # while check waits for the hanging program, the lock is busy
    run flock -n -E 200 -x "${LOCK}" true
    assert_failure 200
    kill -9 "${HOLDER_PID}"
    wait "${HOLDER_PID}" 2>/dev/null || true
    HOLDER_PID=''
    pgrep -f "${ROOT}/bin/uname" >/dev/null # the program still runs
    run flock -n -E 200 -x "${LOCK}" true
    assert_success
    pkill -f "${ROOT}/bin/uname" || true
}

# P04-A2 (CR-P04-013): a root-owned /var/lib that is a symbolic link to a
# directory others can write; the state directory and the lock behind it
# are otherwise safe. Formerly a locked PASS.
@test "lock check: a symbolic link ancestor fails the result, even to a safe-looking state directory" {
    mkdir -p "${ROOT}/back"
    mv "${STATE}" "${ROOT}/back/cwp-php-builder"
    chmod 0777 "${ROOT}/back"
    rm -rf "${ROOT}/var/lib"
    ln -s /back "${ROOT}/var/lib"
    failed_lock untrusted '/var/lib is a symbolic link; the path of the state directory must consist of real directories'
    # control: the same tree at a real path passes
    rm "${ROOT}/var/lib"
    mkdir -p "${ROOT}/var/lib"
    mv "${ROOT}/back/cwp-php-builder" "${STATE}"
    run_check
    assert_success
    finding PASS lock.operation
}
