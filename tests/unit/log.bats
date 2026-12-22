#!/usr/bin/env bats
# lib/log.sh: run id and the log line format "ISO-time level phase message"
# (architecture §6). Persistent log files belong to authorized mutating
# operations; check writes its report to stdout and diagnostics to stderr.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/log.sh
    source "${CPB_REPO_ROOT}/lib/log.sh"
}

LINE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z (DEBUG|INFO|WARN|ERROR) [a-z0-9_-]+ .+$'

@test "log: a line is ISO-time (UTC), level, phase and message" {
    run cpb_log_line INFO preflight 'disk checked'
    assert_success
    [[ "${output}" =~ ${LINE_RE} ]]
    [[ "${output}" == *' INFO preflight disk checked' ]]
}

@test "log: every level is accepted and nothing else" {
    local level
    for level in DEBUG INFO WARN ERROR; do
        run cpb_log_line "${level}" check 'x'
        assert_success
    done
    run cpb_log_line NOTICE check 'x'
    assert_failure
    run cpb_log_line info check 'x'
    assert_failure
}

@test "log: an invalid phase name is rejected" {
    run cpb_log_line INFO 'Pre Flight' 'x'
    assert_failure
    run cpb_log_line INFO '' 'x'
    assert_failure
}

@test "log: a multi-line message stays on one line" {
    run cpb_log_line WARN check $'first\nsecond\r\tthird'
    assert_success
    assert_equal "${#lines[@]}" 1
    [[ "${output}" == *'first\nsecond\r\tthird' ]]
}

@test "log: other control characters are replaced" {
    run cpb_log_line WARN check $'bell\a escape\e end'
    assert_success
    [[ "${output}" == *'bell? escape? end' ]]
}

@test "log: credentials are redacted" {
    run cpb_log_line INFO fetch 'url token=abc123 password=hunter2 PASSWORD="x y" secret: s3 api_key=k'
    assert_success
    refute_output --partial abc123
    refute_output --partial hunter2
    refute_output --partial s3
    refute_output --partial '=k'
    # an unquoted value runs to the end of its line (P04-A2, CR-P04-017):
    # the later keys are withheld with it, never shown
    assert_output --regexp ' INFO fetch url token=<redacted>$'
    run cpb_log_line INFO fetch 'url password=hunter2'
    assert_output --regexp ' INFO fetch url password=<redacted>$'
    run cpb_log_line INFO fetch 'url api_key=k'
    assert_output --regexp ' INFO fetch url api_key=<redacted>$'
}

@test "log: the time is UTC whatever TZ says" {
    local want
    want="$(date -u +%Y-%m-%dT%H)"
    TZ=Asia/Tokyo run cpb_log_line INFO check x
    [[ "${output}" =~ ${LINE_RE} ]]
    [[ "${output}" == "${want}"* ]]
}

@test "log: the run id is UTC time, pid and a random suffix, and differs between calls" {
    run cpb_run_id
    assert_success
    [[ "${output}" =~ ^[0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9a-f]{8}$ ]]
    local first="${output}"
    run cpb_run_id
    [[ "${output}" != "${first}" ]]
}

@test "log: cpb_log writes to stderr only while no log file is open" {
    run --separate-stderr cpb_log INFO check 'hello'
    assert_success
    assert_output ''
    [[ "${stderr}" =~ ${LINE_RE} ]]
}

@test "log: an opened log file receives the line and stdout too" {
    local f="${BATS_TEST_TMPDIR}/logs/run.log"
    mkdir -p "${f%/*}"
    cpb_log_open "${f}"
    run --separate-stderr cpb_log WARN build 'shown and logged'
    assert_success
    [[ "${output}" == *' WARN build shown and logged' ]]
    grep -q ' WARN build shown and logged$' "${f}"
}

@test "log: opening a log refuses a missing directory and never creates one" {
    run cpb_log_open "${BATS_TEST_TMPDIR}/absent/run.log"
    assert_failure
    [[ ! -e "${BATS_TEST_TMPDIR}/absent" ]]
}

@test "log: opening a log refuses a symlink" {
    ln -s /dev/null "${BATS_TEST_TMPDIR}/link.log"
    run cpb_log_open "${BATS_TEST_TMPDIR}/link.log"
    assert_failure
}

@test "log: a new log file is private (0600)" {
    local f="${BATS_TEST_TMPDIR}/private.log"
    cpb_log_open "${f}"
    [[ "$(stat -c %a "${f}")" == 600 ]]
}

@test "log: command output goes to the log only, last 40 lines echoed on failure" {
    local f="${BATS_TEST_TMPDIR}/cmd.log"
    cpb_log_open "${f}"
    run --separate-stderr cpb_log_run compile bash -c 'for i in $(seq 1 50); do echo "line $i"; done; exit 3'
    assert_failure 3
    refute_output --partial 'line 50'
    [[ "${stderr}" == *'line 50'* ]]
    [[ "${stderr}" == *'line 11'* ]]
    [[ "${stderr}" != *'line 10'$'\n'* ]]
    grep -q '^line 1$' "${f}"
    grep -q '^line 50$' "${f}"
}

@test "log: successful command output stays in the log" {
    local f="${BATS_TEST_TMPDIR}/ok.log"
    cpb_log_open "${f}"
    run --separate-stderr cpb_log_run compile bash -c 'echo quiet'
    assert_success
    [[ "${stderr}" != *quiet* ]]
    grep -q '^quiet$' "${f}"
}

@test "log: cpb_log_run needs an open log file" {
    run cpb_log_run compile true
    assert_failure
}
