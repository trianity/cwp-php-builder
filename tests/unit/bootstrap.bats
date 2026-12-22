#!/usr/bin/env bats
# Trusted bootstrap of the entry point (CR-P04-004, architecture §2.1):
# nothing from the caller's PATH, shell functions, BASH_ENV, shell
# behaviour variables or exported environment reaches the code or the
# programs it runs. Every probe is a harmless marker file.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    MARK="${BATS_TEST_TMPDIR}/marks"
    mkdir -p "${MARK}"
    GOLDEN="${CPB_REPO_ROOT}/tests/fixtures/plan/el9-8.5.14.txt"
}

# shadow_path: a directory of marker programs named like every program the
# entry point or its libraries run, placed first in PATH.
shadow_path() {
    SHADOW="${BATS_TEST_TMPDIR}/shadow"
    mkdir -p "${SHADOW}"
    local p
    for p in bash sh env realpath readlink dirname basename sort stat sed head tail cut tr grep \
        comm wc cat flock timeout sha256sum mktemp date id uname rpm dnf systemctl findmnt df; do
        printf '#!/bin/sh\necho "%s $*" >>"%s/path-%s"\nexit 97\n' "${p}" "${MARK}" "${p}" >"${SHADOW}/${p}"
        chmod 0755 "${SHADOW}/${p}"
    done
}

no_marks() {
    if [[ -n "$(ls -A "${MARK}")" ]]; then
        printf 'marker written: %s\n' "$(cat "${MARK}"/*)" >&2
        return 1
    fi
}

@test "bootstrap: a PATH prefix never supplies a program to the entry point" {
    shadow_path
    # env (from the test's own PATH) hands the shadowed PATH to build.sh only
    run --separate-stderr env "PATH=${SHADOW}:${PATH}" "${BUILD_SH}" help
    assert_success
    run --separate-stderr env "PATH=${SHADOW}:${PATH}" "${BUILD_SH}" plan 8.5.14
    assert_success
    diff -u "${GOLDEN}" <(printf '%s\n' "${output}")
    check_host
    # shellcheck disable=SC2153 # ROOT is set by check_host
    run --separate-stderr env "PATH=${SHADOW}:${PATH}" CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_success
    no_marks
}

@test "bootstrap: exported shell functions are never imported" {
    run --separate-stderr env \
        "BASH_FUNC_realpath%%=() { echo realpath >>\"${MARK}/func\"; command realpath \"\$@\"; }" \
        "BASH_FUNC_printf%%=() { echo printf >>\"${MARK}/func\"; builtin printf \"\$@\"; }" \
        "BASH_FUNC_cpb_err%%=() { echo cpb_err >>\"${MARK}/func\"; }" \
        "${BUILD_SH}" plan 8.5.14
    assert_success
    diff -u "${GOLDEN}" <(printf '%s\n' "${output}")
    no_marks
}

@test "bootstrap: BASH_ENV is never read" {
    printf 'echo bash_env >>"%s/bash_env"\n' "${MARK}" >"${BATS_TEST_TMPDIR}/bash_env"
    BASH_ENV="${BATS_TEST_TMPDIR}/bash_env" run --separate-stderr "${BUILD_SH}" plan 8.5.14
    assert_success
    no_marks
}

@test "bootstrap: inherited shell behaviour variables do not change the result" {
    run --separate-stderr env FUNCNEST=1 POSIXLY_CORRECT=1 BASH_COMPAT=31 'EXECIGNORE=*' \
        'GLOBIGNORE=*' TMOUT=1 CDPATH=/ SHELLOPTS=xtrace BASHOPTS=nocasematch \
        "${BUILD_SH}" plan 8.5.14
    assert_success
    diff -u "${GOLDEN}" <(printf '%s\n' "${output}")
    [[ -z "${stderr}" ]]
}

@test "bootstrap: starting it through the bash of PATH still runs the trusted interpreter" {
    shadow_path
    run --separate-stderr env "PATH=${SHADOW}:${PATH}" /bin/bash "${BUILD_SH}" plan 8.5.14
    assert_success
    diff -u "${GOLDEN}" <(printf '%s\n' "${output}")
    no_marks
}

@test "bootstrap: programs run by check see only PATH and LC_ALL" {
    check_host
    put data/record-parent
    run env "BASH_FUNC_x%%=() { :; }" CPB_EXAMPLE_INHERITED=EXAMPLE_ONLY \
        CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_success
    [[ -s "${ROOT}/data/parent-env" ]]
    # "_" is set by Bash itself for every program it starts (the program's
    # own path) and cannot be withheld; nothing else may appear
    run bash -c 'grep -v "^_=" "$1" | sort -u' _ "${ROOT}/data/parent-env"
    assert_output "$(printf '%s\n' 'LC_ALL=C' 'PATH=/usr/sbin:/usr/bin:/sbin:/bin')"
}

@test "bootstrap: an inherited timeout variable never changes the tool timeout" {
    check_host
    put data/record-parent
    run env CPB_TOOL_TIMEOUT=0 CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_success
    run sort -u "${ROOT}/data/parent-cmd"
    assert_output 'timeout --kill-after=2 60'
}

@test "bootstrap: the production tool timeout is fixed, positive and bounded" {
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/host.sh"
    CPB_TOOL_TIMEOUT=0 CPB_TEST_TOOL_TIMEOUT=1 cpb_host_init ''
    [[ "$(CPB_TOOL_TIMEOUT=0 CPB_TEST_TOOL_TIMEOUT=1 _cpb_tool_timeout)" == 60 ]]
    ((CPB_TOOL_TIMEOUT_SECONDS > 0 && CPB_TOOL_TIMEOUT_SECONDS <= 600))
}

@test "bootstrap: the test timeout override needs test mode and a value from 1 to 600" {
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/host.sh"
    mkdir -p "${BATS_TEST_TMPDIR}/fixture"
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_TOOL_TIMEOUT=2 cpb_host_init "${BATS_TEST_TMPDIR}/fixture"
    [[ "$(_cpb_tool_timeout)" == 2 ]]
    local bad
    for bad in 0 601 -1 1.5 x ''; do
        run --separate-stderr env CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 \
            "CPB_TEST_TOOL_TIMEOUT=${bad}" "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" \
            --test-root "${BATS_TEST_TMPDIR}/fixture" check 8.5.14
        assert_failure 1
        [[ "${stderr}" == *'CPB_TEST_TOOL_TIMEOUT'* ]]
        assert_output ''
    done
}

@test "bootstrap: the switch environment of tests is not passed on to programs" {
    check_host
    put data/record-parent
    run env CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 CPB_TEST_TOOL_TIMEOUT=30 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_success
    run ! grep -q CPB_ "${ROOT}/data/parent-env"
    run sort -u "${ROOT}/data/parent-cmd"
    assert_output 'timeout --kill-after=2 30'
}

# --- P04-A2 CR-P04A-005: the canonical entries are required; one restart -------

TRUSTED_PATH=/usr/sbin:/usr/bin:/sbin:/bin

# golden_plan <env args...>: the plan under exactly this environment
golden_plan() {
    run --separate-stderr env -i "$@" "${BUILD_SH}" plan 8.5.14
    assert_success
    [[ -z "${stderr}" ]]
    diff -u "${GOLDEN}" <(printf '%s\n' "${output}")
}

@test "bootstrap: the normal environment gives the golden plan (control)" {
    golden_plan "PATH=${TRUSTED_PATH}" LC_ALL=C
}

@test "bootstrap: an empty environment is restarted, never trusted (re-review)" {
    run --separate-stderr env -i "${BUILD_SH}" help
    assert_success
    [[ "${output}" == 'usage: build.sh'* ]]
    [[ -z "${stderr}" ]]
    golden_plan
}

@test "bootstrap: an incomplete environment is restarted" {
    golden_plan "PATH=${TRUSTED_PATH}"
    golden_plan LC_ALL=C
}

# (a duplicate entry is refused by the same count, but env(1) cannot
# create one: it sets each name once)
@test "bootstrap: a different PATH or LC_ALL is restarted (control: already handled)" {
    golden_plan "PATH=/usr/bin:/bin" LC_ALL=C
    golden_plan "PATH=${TRUSTED_PATH}" LC_ALL=hu_HU.UTF-8
}

@test "bootstrap: an unexpected entry is restarted and never reaches programs" {
    golden_plan "PATH=${TRUSTED_PATH}" LC_ALL=C CPB_EXAMPLE_UNEXPECTED=EXAMPLE_ONLY
}

@test "bootstrap: an environment still unclean after the restart fails closed, once" {
    # what a second pass would see if the restart could not clean it
    run --separate-stderr env -i "PATH=${TRUSTED_PATH}" LC_ALL=C CPB_BOOT_REEXEC=1 \
        CPB_EXAMPLE_UNEXPECTED=EXAMPLE_ONLY "${BUILD_SH}" help
    assert_failure 1
    [[ -z "${output}" ]]
    [[ "${stderr}" == 'build.sh: error: internal error: the environment is not clean after the trusted restart (or /proc cannot be read); nothing was changed' ]]
    # without privileged mode (no "bash -p"), /proc is not trusted either
    run --separate-stderr env -i "PATH=${TRUSTED_PATH}" LC_ALL=C CPB_BOOT_REEXEC=1 /bin/bash "${BUILD_SH}" help
    assert_failure 1
    [[ "${stderr}" == *'not clean after the trusted restart'* ]]
    # control: a clean restarted environment runs
    run --separate-stderr env -i "PATH=${TRUSTED_PATH}" LC_ALL=C CPB_BOOT_REEXEC=1 "${BUILD_SH}" help
    assert_success
}

@test "bootstrap: the restart marker is never passed on to programs" {
    check_host
    put data/record-parent
    run env -i "PATH=${TRUSTED_PATH}" CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_success
    run bash -c 'grep -v "^_=" "$1" | sort -u' _ "${ROOT}/data/parent-env"
    assert_output "$(printf '%s\n' 'LC_ALL=C' "PATH=${TRUSTED_PATH}")"
}

@test "bootstrap: the tool timeout still applies after a restart from an empty environment" {
    check_host
    put data/hang/rpm
    local start=${SECONDS}
    run env -i CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 CPB_TEST_TOOL_TIMEOUT=2 \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_failure 2
    ((SECONDS - start < 60))
    [[ "${output}" == *'[timeout]'* ]]
}
