#!/usr/bin/env bats
# check: target installation state from evidence (AC-57, architecture §21)
# and recovery discovery: unfinished journals, leftover candidates,
# pre-operation state and last known good (AC-64, architecture §13).
# Nothing is ever promoted, renamed, removed or recovered by check.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    P=/opt/alt/php-fpm85/usr
    S="${ROOT}/var/lib/cwp-php-builder"
}

teardown() {
    chmod -R u+rwx "${ROOT}" 2>/dev/null || true
}

# live_tree [version line]: a runnable target installation
live_tree() {
    fake_php "${P}/sbin/php-fpm" "${1:-PHP 8.5.13 (fpm-fcgi) (built: Dec 1 2026 00:00:00)}"
    fake_php "${P}/bin/php" "${1:-PHP 8.5.13 (cli) (built: Dec 1 2026 00:00:00)}"
    put "${P#/}/etc/php-fpm.conf" "include=${P}/etc/php-fpm.d/*.conf"
}
cwp_traces() {
    put "${P#/}/etc/php-fpm.d/users.conf" "include=${P}/etc/php-fpm.d/users/*.conf"
    put "${P#/}/etc/php-fpm.d/cwpsvc.conf" '[cwpsvc]' 'user = cwpsvc'
}
target_unit() {
    set_unit php-fpm85.service LoadState=loaded "ActiveState=${1:-active}" SubState=running MainPID=4000 \
        "ExecStart={ path=${P}/sbin/php-fpm ; argv[]=${P}/sbin/php-fpm --nodaemonize ; ignore_errors=no }" \
        FragmentPath=/usr/lib/systemd/system/php-fpm85.service
    add data/systemd/list-units 'php-fpm85.service loaded active running PHP-FPM 8.5'
}
# manifest <path...>: a builder manifest of the live installation
manifest() {
    local f
    mkdir -p "${S}/manifests/php-fpm85"
    : >"${S}/manifests/php-fpm85/live"
    for f in "$@"; do
        printf '%s  %s\n' "$(sha256sum <"${ROOT}${f}" | cut -d' ' -f1)" "${f}" >>"${S}/manifests/php-fpm85/live"
    done
}
journal() { put "var/lib/cwp-php-builder/journal/$1" "${@:2}"; }
# running_master: the target unit's master process runs ${P}/sbin/php-fpm,
# the passive evidence that an installation without a manifest is runnable
# (CR-P04-001: check executes no program)
running_master() {
    target_unit
    proc_process 4000 "${P}/sbin/php-fpm" 'php-fpm: master process'
}

@test "target: no tree, unit or manifest is a first installation" {
    run_check
    assert_success
    [[ "$(finding_line target.state)" == 'PASS '*FRESH_INSTALL*'nearest existing parent /opt'* ]]
    assert_line 'state target.state=FRESH_INSTALL'
}

@test "target: the V1 fresh CWP baseline with a global PHP is a first installation (O-22)" {
    fake_php /usr/local/bin/php 'PHP 8.3.30 (cli) (built: Dec 1 2026)'
    put usr/local/php/php.ini 'memory_limit=128M'
    run_check
    assert_success
    assert_line 'state target.state=FRESH_INSTALL'
}

@test "target: an empty prefix directory is not an installation" {
    mkdir -p "${ROOT}${P}"
    run_check
    [[ "$(finding_line target.state)" == 'PASS '*FRESH_INSTALL*'directory existence'* ]]
}

@test "target: configuration without a runtime or unit is CONFIG_ONLY" {
    put "${P#/}/etc/php-fpm.conf" "include=${P}/etc/php-fpm.d/*.conf"
    run_check
    assert_success
    [[ "$(finding_line target.state)" == 'PASS '*CONFIG_ONLY*"${P}/etc/php-fpm.conf"* ]]
}

@test "target: a runnable tree with CWP traces and no manifest is EXISTING_CWP_BUILD" {
    live_tree
    cwp_traces
    running_master # contract migration (CR-P04-001): passive runnability
    run_check
    assert_success
    [[ "$(finding_line target.state)" == 'PASS '*EXISTING_CWP_BUILD*'PHP 8.5.13'*'php-fpm85.service loaded active'* ]]
    assert_line 'state target.version=PHP 8.5.13'
}

@test "target: a runnable tree without traces or manifest is EXISTING_CUSTOM_BUILD" {
    live_tree
    running_master # contract migration (CR-P04-001): passive runnability
    run_check
    assert_success
    assert_line 'state target.state=EXISTING_CUSTOM_BUILD'
}

@test "target: a runnable tree matching its builder manifest is EXISTING_MANAGED_BUILD" {
    live_tree
    target_unit
    manifest "${P}/sbin/php-fpm" "${P}/bin/php"
    run_check
    assert_success
    [[ "$(finding_line target.state)" == 'PASS '*EXISTING_MANAGED_BUILD*'2 files match'* ]]
}

@test "target: a manifest that does not match is INCONSISTENT and stops with exit 10" {
    live_tree
    manifest "${P}/sbin/php-fpm" "${P}/bin/php"
    echo '# changed' >>"${ROOT}${P}/bin/php"
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == 'MANUAL '*INCONSISTENT*'manifest does not match'*"${P}/bin/php"* ]]
    assert_line 'result: MANUAL INTERVENTION REQUIRED (exit 10)'
}

@test "target: a manifest for files that are gone is INCONSISTENT" {
    live_tree
    manifest "${P}/sbin/php-fpm"
    echo "$(printf '0%.0s' {1..64})  ${P}/lib/gone.so" >>"${S}/manifests/php-fpm85/live"
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == *'manifest does not match'*gone.so* ]]
}

@test "target: a unit without binaries is INCONSISTENT" {
    target_unit inactive
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == 'MANUAL '*INCONSISTENT*'unit php-fpm85.service'*'without'* ]]
}

@test "target: a binary of another version is INCONSISTENT" {
    live_tree 'PHP 8.4.16 (fpm-fcgi) (built: Dec 1 2026 00:00:00)'
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == *INCONSISTENT*'PHP 8.4.16'*'8.5'* ]]
}

# Contract migration (CR-P04-001): check no longer runs the binary, so it
# cannot see that it fails to start (formerly MANUAL, exit 10). It never
# claims such an installation runnable: without a manifest or a running
# master that is required evidence missing (exit 2), and nothing is
# promoted. The build phase's isolated probe detects the failure.
@test "target: a broken pre-existing PHP is never claimed runnable and never promoted (matrix M)" {
    live_tree
    printf '#!/bin/bash\necho "php-fpm: error while loading shared libraries" >&2\nexit 127\n' >"${ROOT}${P}/sbin/php-fpm"
    run_check
    assert_failure 2
    [[ "$(finding_line target.state)" == 'UNVERIFIED '*'provisional EXISTING_CUSTOM_BUILD'*'runnable not established passively'* ]]
    [[ ! -e "${S}/manifests" ]]
}

@test "target: package-owned files at the target are never taken over" {
    live_tree
    set_owner "${P}/sbin/php-fpm" vendor-php85
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == *INCONSISTENT*'owned by the package vendor-php85'* ]]
}

# Contract migration (CR-P04-001): no target binary is executed at all, so
# an unsafe directory no longer needs its own refusal; it is still never
# executed.
@test "target: a target binary in a directory others can write is never executed" {
    live_tree
    put data/stat "${P}/sbin|0|0|777|directory|-"
    run_check
    [[ ! -e "${ROOT}/data/sentinel/php" ]]
    [[ "$(finding_line target.state)" == *'PHP 8.5.13 (php-config)'* ]]
}

@test "target: a candidate without a live tree is PARTIAL_INSTALL and leads to recover" {
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.new-0123456789ab"
    run_check
    assert_failure 10
    [[ "$(finding_line target.state)" == 'MANUAL '*PARTIAL_INSTALL*'usr.new-0123456789ab'*recover* ]]
}

@test "recovery: an unfinished journal is PARTIAL_INSTALL with exit 10" {
    live_tree
    # a valid §13.1 sequence (contract migration, CR-P04-003: transitions are validated)
    journal op-20261221-1 'operation=activate' 'build=0123456789ab' 'state=locked' 'state=inventoried' \
        'state=suspended' 'state=drained' 'state=stopped'
    run_check
    assert_failure 10
    [[ "$(finding_line recovery.journal:op-20261221-1)" == 'MANUAL '*'activate'*'stopped'*recover* ]]
    assert_line 'state target.state=PARTIAL_INSTALL'
}

@test "recovery: a failed rollback journal needs the operator" {
    journal op-2 'operation=activate' 'state=locked' 'state=inventoried' 'state=suspended' 'state=drained' \
        'state=stopped' 'state=rolling_back' 'state=rollback_failed'
    run_check
    assert_failure 10
    [[ "$(finding_line recovery.journal:op-2)" == 'MANUAL '*rollback_failed* ]]
}

@test "recovery: finished journals are history, not work" {
    live_tree
    # complete §13.1 sequences (contract migration, CR-P04-003: the former
    # shortcuts are impossible transitions and now need the operator)
    journal op-1 'operation=activate' 'state=locked' 'state=inventoried' 'state=suspended' 'state=drained' \
        'state=stopped' 'state=swapped_old' 'state=swapped_new' 'state=started' 'state=verified' \
        'state=resumed' 'state=completed'
    journal op-2 'operation=rollback' 'state=locked' 'state=inventoried' 'state=suspended' 'state=drained' \
        'state=stopped' 'state=rolling_back' 'state=rolled_back'
    journal op-3 'operation=activate' 'state=locked' 'state=inventoried' 'state=suspended' \
        'state=resuming_abort' 'state=aborted'
    running_master # contract migration (CR-P04-001): passive runnability
    run_check
    assert_success
    [[ "$(finding_line recovery.journals)" == 'INFO '*'3 finished'* ]]
    no_finding MANUAL 'recovery.journal:'
}

@test "recovery: a journal without a state is malformed and needs the operator" {
    journal op-9 'operation=activate'
    run_check
    assert_failure 10
    [[ "$(finding_line recovery.journal:op-9)" == 'MANUAL '*'[malformed]'* ]]
}

@test "recovery: exit 10 takes precedence over preflight failures" {
    journal op-1 'operation=activate' 'state=swapped_old'
    put proc/meminfo 'MemTotal: 1000000 kB' 'MemAvailable: 100000 kB'
    run_check
    assert_failure 10
    finding FAIL platform.memory
}

@test "recovery: an unreadable journal directory is unverified, not empty" {
    journal op-1 'operation=activate' 'state=stopped'
    chmod 000 "${S}/journal"
    run_check
    [[ "$(finding_line recovery.journals)" == 'UNVERIFIED '*'[denied]'* ]]
}

@test "recovery: previous and failed trees are listed and kept" {
    live_tree
    running_master # contract migration (CR-P04-001): passive runnability
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.prev-op-1" "${ROOT}/opt/alt/php-fpm85/usr.failed-op-2"
    run_check
    assert_success
    [[ "$(finding_line recovery.tree:usr.prev-op-1)" == 'INFO '*'previous installation'*'kept'* ]]
    [[ "$(finding_line recovery.tree:usr.failed-op-2)" == 'INFO '*'failed candidate'*'kept for diagnosis'* ]]
    [[ -d "${ROOT}/opt/alt/php-fpm85/usr.prev-op-1" && -d "${ROOT}/opt/alt/php-fpm85/usr.failed-op-2" ]]
}

@test "recovery: a prepared candidate with its build manifest awaits activation" {
    live_tree
    running_master # contract migration (CR-P04-001): passive runnability
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.new-0123456789ab"
    put var/lib/cwp-php-builder/builds/0123456789ab/manifest 'build=0123456789ab'
    run_check
    assert_success
    [[ "$(finding_line recovery.tree:usr.new-0123456789ab)" == 'INFO '*'prepared candidate'*'awaiting activation'* ]]
}

@test "recovery: a candidate without a build manifest is an orphan" {
    live_tree
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.new-ffffffffffff"
    run_check
    [[ "$(finding_line recovery.tree:usr.new-ffffffffffff)" == 'WARN '*'no build manifest'*'never activated'* ]]
}

@test "recovery: without a last known good build the existing installation is never promoted" {
    live_tree
    cwp_traces
    run_check
    [[ "$(finding_line recovery.last_known_good)" == 'INFO '*'[absent]'*'never promoted automatically'* ]]
    [[ "$(finding_line recovery.pre_operation)" == 'INFO '*'fingerprint'*'evidence, not a quality claim'* ]]
}

@test "recovery: a recorded last known good build is reported with its evidence" {
    live_tree
    put var/lib/cwp-php-builder/manifests/php-fpm85/last-known-good 0123456789ab
    put var/lib/cwp-php-builder/builds/0123456789ab/manifest 'build=0123456789ab'
    run_check
    [[ "$(finding_line recovery.last_known_good)" == 'INFO '*'build 0123456789ab'* ]]
    assert_line 'state recovery.last_known_good=0123456789ab'
}

@test "recovery: a last known good without its build evidence is reported" {
    put var/lib/cwp-php-builder/manifests/php-fpm85/last-known-good 0123456789ab
    run_check
    [[ "$(finding_line recovery.last_known_good)" == 'WARN '*'evidence'*'missing'* ]]
}

@test "target: discovery never renames, removes or creates anything" {
    live_tree
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.new-0123456789ab" "${ROOT}/opt/alt/php-fpm85/usr.prev-op-1"
    journal op-1 'operation=activate' 'state=stopped'
    local before after
    put data/rpm/calls # the fake rpm's own call log, excluded below
    before="$(cd "${ROOT}" && find . \( -path ./data/dnf -o -path ./data/rpm/calls \) -prune -o -printf '%p %m %s %T@\n' | sort)"
    run_check
    after="$(cd "${ROOT}" && find . \( -path ./data/dnf -o -path ./data/rpm/calls \) -prune -o -printf '%p %m %s %T@\n' | sort)"
    [[ "${before}" == "${after}" ]]
}
