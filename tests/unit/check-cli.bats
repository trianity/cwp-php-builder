#!/usr/bin/env bats
# build.sh check: command line, read-only contract, lock, privileges, plan
# blockers and exit codes (P04 Decisions 1 and 3).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

@test "check cli: a healthy fixture host passes with exit 0" {
    run_check
    assert_success
    assert_line --regexp '^result: PASS'
    assert_line --partial 'check: PHP 8.5.14 for el9'
}

@test "check cli: the report goes to stdout and stderr stays free of it" {
    run_check
    assert_success
    [[ "${stderr}" != *'[platform]'* ]]
    assert_line '[platform]'
}

@test "check cli: check needs exactly one version" {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check
    assert_failure 1
    [[ "${stderr}" == *'check requires exactly one version'* ]]
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5
    assert_failure 1
}

@test "check cli: an unknown version is not resolvable (exit 7) before any discovery" {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.99
    assert_failure 7
    assert_output ''
}

@test "check cli: --test-root is refused without the test switch" {
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'--test-root is a test-only option'* ]]
}

@test "check cli: --test-root is refused for root even with the test switch" {
    ((EUID == 0)) || skip 'needs EUID 0; run in a user namespace (supplementary stage)'
    CPB_TEST_ALLOW_TEST_ROOT=1 run --separate-stderr "${BUILD_SH}" --test-root "${ROOT}" check 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'--test-root is refused for root'* ]]
}

@test "check cli: the test switch alone does not change production behaviour" {
    CPB_TEST_ALLOW_TEST_ROOT=1 run --separate-stderr "${BUILD_SH}" check 8.5.14
    refute_output --partial 'simulated'
    [[ "${output}" != *"${ROOT}"* ]]
}

@test "check cli: --test-root only applies to check" {
    CPB_TEST_ALLOW_TEST_ROOT=1 run --separate-stderr "${BUILD_SH}" --test-root "${ROOT}" plan 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'--test-root is only valid for check'* ]]
}

@test "check cli: --workspace is refused by plan, so the plan stays host-independent" {
    run --separate-stderr "${BUILD_SH}" --workspace /srv/work plan 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'--workspace is only valid for check'* ]]
}

@test "check cli: --workspace needs an absolute path" {
    run_check --workspace relative/work
    assert_failure 1
    [[ "${stderr}" == *'--workspace requires an absolute path'* ]]
    run_check --workspace ''
    assert_failure 1
}

@test "check cli: options given twice are refused" {
    run_check --workspace /a --workspace /b
    assert_failure 1
    [[ "${stderr}" == *'given more than once'* ]]
}

@test "check cli: help documents check, its options and exit codes" {
    run "${BUILD_SH}" --help
    assert_line --partial '  check <version>'
    assert_line --partial '--workspace <dir>'
    assert_line --regexp '^  2 +preflight failed'
    assert_line --regexp '^  6 +lock busy'
    assert_line --regexp '^  10 +manual intervention required'
}

@test "check cli: check creates, changes and deletes nothing in the host tree" {
    rm -rf "${ROOT}/var/lib/cwp-php-builder"
    put data/dnf/calls # the fake dnf's own call log, excluded below
    put data/rpm/calls # the fake rpm's own call log, excluded below
    local before after
    before="$(cd "${ROOT}" && find . \( -path ./data/dnf/calls -o -path ./data/rpm/calls \) -prune -o -printf '%p %y %m %s %T@\n' | sort)"
    run_check
    after="$(cd "${ROOT}" && find . \( -path ./data/dnf/calls -o -path ./data/rpm/calls \) -prune -o -printf '%p %y %m %s %T@\n' | sort)"
    [[ "${before}" == "${after}" ]]
}

@test "check cli: a busy lock gives exit 6 before any discovery" {
    local lock="${ROOT}/var/lib/cwp-php-builder/lock" ready="${BATS_TEST_TMPDIR}/held"
    bash -c 'exec 9<"$1" && flock -x 9 && touch "$2" && exec sleep 60' _ "${lock}" "${ready}" >/dev/null 2>&1 3>&- &
    local holder=$! _
    for _ in $(seq 1 100); do
        [[ -e "${ready}" ]] && break
        sleep 0.05
    done
    run_check
    kill "${holder}"
    wait "${holder}" 2>/dev/null || true
    assert_failure 6
    finding FAIL lock.operation
    refute_line '[platform]'
    assert_line --partial 'result: LOCK BUSY'
}

# Contract migration (operator clarification of P04-D1, CR-P04-003 and
# CR-P04-013): exclusive execution is required evidence. Discovery still
# runs read-only and creates nothing, but the result is a failure (exit 2),
# never a pass without the lock.
@test "check cli: without a provisioned lock, discovery runs and the result is not a pass" {
    rm -rf "${ROOT}/var/lib/cwp-php-builder"
    run_check
    assert_failure 2
    assert_line --partial 'exclusive execution not established'
    assert_line --regexp '^\[fingerprint\]$'
    assert_line 'result: FAIL (exit 2)'
    refute_line --regexp '^result: PASS'
    [[ ! -e "${ROOT}/var/lib/cwp-php-builder" ]]
}

@test "check cli: with the lock held the result is a locked pass" {
    run_check
    assert_success
    finding PASS lock.operation
    assert_line 'result: PASS'
}

@test "check cli: an unprivileged run collects evidence and then fails with exit 2" {
    set_identity 1000
    run_check
    assert_failure 2
    finding FAIL privileges.euid
    assert_line '[platform]'
    finding PASS platform.os
}

@test "check cli: plan blockers fail the preflight" {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${FIXTURE_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_failure 2
    finding FAIL plan.FX-1
    finding FAIL plan.package:c-client-devel
}

@test "check cli: the deterministic plan is unchanged by the check implementation" {
    run --separate-stderr "${BUILD_SH}" plan 8.5.14
    assert_success
    [[ "${output}" == "$(cat "${CPB_REPO_ROOT}/tests/fixtures/plan/el9-8.5.14.txt")" ]]
}

@test "check cli: an internal failure is reported as such, never as a preflight result" {
    CPB_TEST_INTERNAL_FAULT=1 run_check
    assert_failure 1
    [[ "${stderr}" == *'internal error'*'not a preflight result'* ]]
    refute_line --regexp '^result: '
}

@test "check cli: the test fault switch is ignored without a test root" {
    CPB_TEST_INTERNAL_FAULT=1 run --separate-stderr "${BUILD_SH}" check 8.5.14
    assert_line --regexp '^result: '
}

@test "check cli: a busy lock (6) takes precedence over manual recovery (10)" {
    put var/lib/cwp-php-builder/journal/op-1 'operation=activate' 'state=stopped'
    local lock="${ROOT}/var/lib/cwp-php-builder/lock" ready="${BATS_TEST_TMPDIR}/held"
    bash -c 'exec 9<"$1" && flock -x 9 && touch "$2" && exec sleep 60' _ "${lock}" "${ready}" >/dev/null 2>&1 3>&- &
    local holder=$! _
    for _ in $(seq 1 100); do
        [[ -e "${ready}" ]] && break
        sleep 0.05
    done
    run_check
    kill "${holder}"
    wait "${holder}" 2>/dev/null || true
    assert_failure 6
    refute_line --partial 'recovery.journal'
}

@test "check cli: an invalid profile is a profile error (exit 8) before any discovery" {
    local profiles="${BATS_TEST_TMPDIR}/profiles"
    cp -R "${CHECK_PROFILES}" "${profiles}"
    echo 'PHP_UNKNOWN_KEY=1' >>"${profiles}/php/8.5.sh"
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${profiles}" --test-root "${ROOT}" check 8.5.14
    assert_failure 8
    [[ "${output}" != *'[lock]'* ]]
    [[ "${stderr}" == *"unknown key 'PHP_UNKNOWN_KEY'"* ]]
}
