#!/usr/bin/env bats
# lib/report.sh: findings, evidence states and the exit-code precedence of
# check (P04 Decision 3).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/log.sh
    source "${CPB_REPO_ROOT}/lib/log.sh"
    # shellcheck source=lib/report.sh
    source "${CPB_REPO_ROOT}/lib/report.sh"
    cpb_report_begin
}

@test "report: a finding line is status, id, evidence state and message" {
    run cpb_find FAIL packages.libpq-devel absent 'missing and unavailable'
    assert_success
    assert_output 'FAIL       packages.libpq-devel [absent] missing and unavailable'
}

@test "report: every documented status and evidence state is accepted" {
    local s e
    for s in PASS FAIL WARN INFO UNVERIFIED PENDING MANUAL; do
        run cpb_find "${s}" a.b ok m
        assert_success
    done
    for e in ok present absent denied tool-missing malformed insufficient incompatible pending unprivileged -; do
        run cpb_find INFO a.b "${e}" m
        assert_success
    done
}

@test "report: unknown statuses and evidence states are programming errors" {
    run cpb_find GOOD a.b ok m
    assert_failure
    run cpb_find PASS a.b fine m
    assert_failure
    run cpb_find PASS 'bad id' ok m
    assert_failure
}

@test "report: messages are single lines without secrets" {
    run cpb_find INFO a.b ok $'x\ny token=abc'
    assert_equal "${#lines[@]}" 1
    refute_output --partial abc
}

# Contract migration (CR-P04-003): UNVERIFIED has no universal meaning; an
# optional diagnostic does not change the exit code, required evidence does.
@test "report: counts per status drive the exit code" {
    cpb_find PASS a.x ok m >/dev/null
    cpb_find WARN a.y ok m >/dev/null
    cpb_find UNVERIFIED platform.cpus denied m >/dev/null
    run cpb_report_exit_code
    assert_output 0
    cpb_find UNVERIFIED a.z denied m >/dev/null
    run cpb_report_exit_code
    assert_output 2
    cpb_find FAIL a.f absent m >/dev/null
    run cpb_report_exit_code
    assert_output 2
    cpb_find MANUAL a.j present m >/dev/null
    run cpb_report_exit_code
    assert_output 10
}

@test "report: exit precedence is lock busy, then manual intervention, then preflight failure" {
    run cpb_exit_precedence 0 2 10 6
    assert_output 6
    run cpb_exit_precedence 2 10 0
    assert_output 10
    run cpb_exit_precedence 0 2 0
    assert_output 2
    run cpb_exit_precedence 0 0
    assert_output 0
    run cpb_exit_precedence
    assert_output 0
}

@test "report: an exit code outside the check contract is refused" {
    run cpb_exit_precedence 0 3
    assert_failure
}

@test "report: state records are key=value lines with validated keys" {
    cpb_state platform.os almalinux-9.9
    run cpb_state_render
    assert_success
    assert_line 'state platform.os=almalinux-9.9'
    run cpb_state 'bad key' x
    assert_failure
}

@test "report: the fingerprint covers stable records only, in sorted order" {
    cpb_state b.key 2
    cpb_state a.key 1
    cpb_state panel.pid 42 volatile
    run cpb_state_render
    local fp1
    fp1="$(printf '%s\n' 'a.key=1' 'b.key=2' | sha256sum | cut -c1-64)"
    assert_line "fingerprint sha256:${fp1}"
    assert_line 'state panel.pid=42 (volatile)'
    CPB_STATE_LINES=()
    cpb_state a.key 1
    cpb_state panel.pid 43 volatile
    cpb_state b.key 2
    run cpb_state_render
    assert_line "fingerprint sha256:${fp1}"
}

@test "report: the summary counts every status" {
    cpb_find PASS a.x ok m >/dev/null
    cpb_find FAIL a.y absent m >/dev/null
    cpb_find FAIL a.z absent m >/dev/null
    cpb_find PENDING a.p pending m >/dev/null
    run cpb_report_summary
    assert_output --partial 'summary: 1 pass, 2 fail, 0 warn, 0 info, 0 unverified (0 required), 1 pending, 0 manual'
}
