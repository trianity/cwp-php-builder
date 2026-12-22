#!/usr/bin/env bats
# Required, optional and deferred evidence (CR-P04-003, architecture §2.1)
# and conservative validation of operation journals (§13.1). UNVERIFIED has
# no universal meaning: required evidence that is missing prevents exit 0,
# optional diagnostics and evidence deferred to a later phase do not. A
# readable journal that proves an unfinished or inconsistent operation is
# manual work (exit 10); a journal that cannot be read blocks success
# (exit 2) unless other evidence already requires manual work.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    J="${ROOT}/var/lib/cwp-php-builder/journal"
}

teardown() {
    chmod -R u+rwx "${ROOT}" 2>/dev/null || true
}

journal() { put "var/lib/cwp-php-builder/journal/$1" "${@:2}"; }

# The complete successful activation of architecture §13.1.
COMPLETE=(state=locked state=inventoried state=suspended state=drained state=stopped state=swapped_old
    state=swapped_new state=started state=verified state=resumed state=completed)

# manual_journal <id> <message part>: exit 10, a MANUAL journal finding.
manual_journal() {
    run_check
    assert_failure 10
    local line
    line="$(finding_line "recovery.journal:$1")" || {
        printf 'no finding for journal %s in:\n%s\n' "$1" "${output}" >&2
        return 1
    }
    [[ "${line}" == MANUAL* && "${line}" == *"$2"* ]] || {
        printf 'unexpected: %s\n' "${line}" >&2
        return 1
    }
    [[ "${stderr}" != *'internal error'* ]]
}

# --- requirement matrix -------------------------------------------------------

@test "evidence: a malformed SELinux mode is missing required evidence (exit 2)" {
    put data/getenforce 'Enforcing?'
    run_check
    assert_failure 2
    run finding_line platform.selinux
    assert_output --regexp '^UNVERIFIED +platform\.selinux \[malformed\]'
    assert_output --partial 'required evidence'
}

@test "evidence: an optional diagnostic that is unverified does not block success" {
    fail_tool nproc 'nproc: synthetic failure'
    run_check
    assert_success
    run finding_line platform.cpus
    assert_output --regexp '^UNVERIFIED +platform\.cpus \[failed\]'
    assert_output --partial 'optional'
}

@test "evidence: evidence deferred to a later phase does not block success" {
    remove_tool gcc
    remove_tool ld
    run_check
    assert_success
    run finding_line deps.compiler
    assert_output --regexp '^UNVERIFIED +deps\.compiler \[tool-missing\]'
    assert_output --partial 'deferred'
}

@test "evidence: mandatory integrity information that cannot be obtained blocks success" {
    set_verify gcc 'missing     /usr/libexec/gcc/x86_64-redhat-linux/11/cc1 (Permission denied)'
    run_check
    assert_failure 2
    run finding_line integrity.gcc
    assert_output --regexp '^UNVERIFIED +integrity\.gcc \[denied\]'
    assert_output --partial 'required evidence'
}

@test "evidence: an unreadable last known good record blocks success" {
    put var/lib/cwp-php-builder/manifests/php-fpm85/last-known-good 0123456789ab
    chmod 000 "${ROOT}/var/lib/cwp-php-builder/manifests/php-fpm85/last-known-good"
    run_check
    assert_failure 2
    run finding_line recovery.last_known_good
    assert_output --regexp '^UNVERIFIED +recovery\.last_known_good \[denied\]'
}

@test "evidence: a provisional target state blocks success" {
    mkdir -p "${ROOT}/var/lib/cwp-php-builder/manifests/php-fpm85"
    put var/lib/cwp-php-builder/manifests/php-fpm85/live
    chmod 000 "${ROOT}/var/lib/cwp-php-builder/manifests/php-fpm85/live"
    run_check
    assert_failure 2
    run finding_line target.state
    assert_output --regexp '^UNVERIFIED +target\.state '
    assert_output --partial 'required evidence'
}

@test "evidence: an unreadable optional csf.pignore does not block success" {
    chmod 000 "${ROOT}/etc/csf/csf.pignore"
    run_check
    assert_success
    run finding_line cwp.csf
    assert_output --regexp '^UNVERIFIED +cwp\.csf \[denied\]'
    assert_output --partial 'optional'
}

@test "evidence: the summary counts required unverified evidence separately" {
    put data/getenforce 'Enforcing?'
    fail_tool nproc 'nproc: synthetic failure'
    run_check
    assert_failure 2
    assert_line --regexp '^summary: [0-9]+ pass, 0 fail, [0-9]+ warn, [0-9]+ info, [0-9]+ unverified \(1 required\), [0-9]+ pending, 0 manual$'
}

@test "evidence: write and execute capability without a passive proof is deferred (P04-D2)" {
    put data/getenforce Enforcing
    run_check
    assert_success
    run finding_line fs.workspace
    assert_output --regexp '^UNVERIFIED +fs\.workspace \[insufficient\]'
    assert_output --partial 'SELinux Enforcing'
    assert_output --partial 'deferred'
}

@test "evidence: a filesystem location whose parent cannot be searched is required evidence" {
    chmod 000 "${ROOT}/opt"
    run_check
    assert_failure 2
    run finding_line fs.candidate
    assert_output --regexp '^UNVERIFIED +fs\.candidate \[denied\]'
    assert_output --partial 'required evidence'
}

@test "evidence: every finding id has a documented requirement level" {
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/log.sh"
    source "${CPB_REPO_ROOT}/lib/report.sh"
    local id want
    while IFS='|' read -r id want; do
        [[ "$(cpb_requirement "${id}")" == "${want}" ]] || {
            printf '%s: %s, expected %s\n' "${id}" "$(cpb_requirement "${id}")" "${want}" >&2
            return 1
        }
    done <<'EOF'
lock.operation|required
plan.D-1|required
privileges.euid|required
platform.os|required
platform.selinux|required
platform.cpus|optional
repositories.crb|required
packages.gcc|required
integrity.gcc|required
integrity.protected:vendor-libs|required
deps.compiler|deferred
deps.openssl-libs.metadata|deferred
fs.capacity:253:0|required
fs.workspace|required
cwp.services|required
cwp.panel:cwp-phpfpm.service|required
cwp.csf|optional
cwp.monit|optional
cwp.php:/usr/local/bin/php|optional
recovery.journals|required
recovery.journal:op-1|required
recovery.last_known_good|required
target.state|required
fingerprint.environment|required
something.new|required
EOF
}

# --- journal validation (architecture §13.1) ------------------------------------

@test "journal: a complete activation, an abort and a rollback are finished history" {
    journal op-1 operation=activate build=0123456789ab "${COMPLETE[@]}"
    journal op-2 operation=activate state=locked state=inventoried state=suspended state=resuming_abort state=aborted
    journal op-3 operation=activate state=locked state=inventoried state=suspended state=drained state=stopped \
        state=swapped_old state=rolling_back state=rolled_back
    run_check
    assert_success
    [[ "$(finding_line recovery.journals)" == 'INFO '*'3 finished, 0 unfinished'* ]]
    no_finding MANUAL recovery.journal
}

@test "journal: an incomplete final record (torn write) is not a completed operation" {
    mkdir -p "${J}"
    printf '%s\n' operation=activate "${COMPLETE[@]}" >"${J}/op-1"
    printf 'state=stop' >>"${J}/op-1"
    manual_journal op-1 'incomplete final record'
}

@test "journal: a final state without its line end is not trusted" {
    mkdir -p "${J}"
    printf '%s\n' operation=activate "${COMPLETE[@]:0:10}" >"${J}/op-1"
    printf 'state=completed' >>"${J}/op-1"
    manual_journal op-1 'incomplete final record'
}

@test "journal: an unknown state needs the operator" {
    journal op-1 operation=activate state=locked state=teleported
    manual_journal op-1 'unknown state teleported'
}

@test "journal: an impossible transition needs the operator" {
    journal op-1 operation=activate state=locked state=stopped
    manual_journal op-1 'impossible transition locked -> stopped'
}

@test "journal: a skipped mandatory transition needs the operator" {
    journal op-1 operation=activate state=locked state=inventoried state=suspended state=drained state=stopped \
        state=swapped_old state=swapped_new state=completed
    manual_journal op-1 'impossible transition swapped_new -> completed'
}

@test "journal: the old shortcuts are no longer read as finished" {
    journal op-1 operation=activate state=locked state=completed
    manual_journal op-1 'impossible transition locked -> completed'
    rm -f "${J}/op-1"
    journal op-2 operation=rollback state=rolled_back
    manual_journal op-2 'does not start with state=locked'
}

@test "journal: duplicate or contradictory terminal states need the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}" state=rolled_back
    manual_journal op-1 'after the terminal state completed'
    rm -f "${J}/op-1"
    journal op-2 operation=activate "${COMPLETE[@]}" state=completed
    manual_journal op-2 'after the terminal state completed'
}

@test "journal: a repeated state is not a valid transition" {
    journal op-1 operation=activate state=locked state=locked
    manual_journal op-1 'impossible transition locked -> locked'
}

@test "journal: a malformed record needs the operator" {
    journal op-1 operation=activate 'garbage line' "${COMPLETE[@]}"
    manual_journal op-1 'malformed record 2'
}

@test "journal: an unknown record key needs the operator" {
    journal op-1 operation=activate future=value "${COMPLETE[@]}"
    manual_journal op-1 'unknown record future'
}

@test "journal: an empty journal needs the operator" {
    journal op-1
    manual_journal op-1 'empty journal'
}

@test "journal: a missing or contradictory operation needs the operator" {
    journal op-1 "${COMPLETE[@]}"
    manual_journal op-1 'no operation record'
    rm -f "${J}/op-1"
    journal op-2 operation=activate operation=rollback "${COMPLETE[@]}"
    manual_journal op-2 'contradictory operation records'
    rm -f "${J}/op-2"
    journal op-3 operation=install "${COMPLETE[@]}"
    manual_journal op-3 'unknown operation install'
}

@test "journal: a NUL byte in a journal needs the operator" {
    mkdir -p "${J}"
    printf '%s\n' operation=activate "${COMPLETE[@]:0:5}" >"${J}/op-1"
    printf 'state=swapped\0old\n' >>"${J}/op-1"
    manual_journal op-1 'NUL byte'
}

@test "journal: a hidden journal is not ignored" {
    journal .op-1 operation=activate state=locked state=inventoried
    run_check
    assert_failure 10
    finding MANUAL 'recovery.journal'
    assert_output --partial "unexpected name '.op-1'"
}

@test "journal: a journal with an unexpected name needs the operator, not an internal error" {
    journal 'op 1' operation=activate state=locked state=inventoried
    run_check
    assert_failure 10
    [[ "${stderr}" != *'internal error'* ]]
    assert_output --partial "unexpected name 'op 1'"
}

@test "journal: a symbolic link or a directory in the journal directory needs the operator" {
    journal real operation=activate "${COMPLETE[@]}"
    ln -s real "${J}/op-link"
    manual_journal op-link 'not a regular file'
    rm -f "${J}/op-link"
    mkdir "${J}/op-dir"
    manual_journal op-dir 'not a regular file'
}

@test "journal: a journal directory that is a symbolic link needs the operator" {
    mkdir -p "${ROOT}/srv/elsewhere"
    ln -s /srv/elsewhere "${J}"
    run_check
    assert_failure 10
    run finding_line recovery.journals
    assert_output --regexp '^MANUAL +recovery\.journals '
}

@test "journal: an unreadable journal directory blocks success (exit 2)" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    chmod 000 "${J}"
    run_check
    assert_failure 2
    run finding_line recovery.journals
    assert_output --regexp '^UNVERIFIED +recovery\.journals \[denied\]'
    assert_output --partial 'required evidence'
}

@test "journal: an unreadable journal blocks success (exit 2)" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    chmod 000 "${J}/op-1"
    run_check
    assert_failure 2
    finding UNVERIFIED 'recovery.journal:op-1'
}

@test "journal: an unreadable journal next to an unfinished one is manual work (exit 10)" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    chmod 000 "${J}/op-1"
    journal op-2 operation=activate state=locked state=inventoried state=suspended state=drained state=stopped
    run_check
    assert_failure 10
    finding UNVERIFIED 'recovery.journal:op-1'
    finding MANUAL 'recovery.journal:op-2'
}

@test "journal: an unsearchable state directory blocks success (exit 2)" {
    chmod 000 "${ROOT}/var/lib/cwp-php-builder"
    run_check
    assert_failure 2
    run finding_line recovery.journals
    assert_output --regexp '^UNVERIFIED +recovery\.journals \[denied\]'
}

@test "journal: an unfinished valid journal names its last confirmed state" {
    journal op-1 operation=activate build=0123456789ab state=locked state=inventoried state=suspended \
        state=drained state=stopped state=swapped_old
    manual_journal op-1 'at state swapped_old'
}

@test "journal: failed end states need the operator" {
    journal op-1 operation=activate state=locked state=inventoried state=suspended state=drained state=stopped \
        state=rolling_back state=rollback_failed
    manual_journal op-1 'rollback_failed'
    rm -f "${J}/op-1"
    journal op-2 operation=activate state=locked state=inventoried state=suspended state=drained state=stopped \
        state=swapped_old state=swapped_new state=started state=verified state=resumed state=app_recovery_failed
    manual_journal op-2 'app_recovery_failed'
}

@test "journal: check never modifies, repairs or truncates a journal" {
    journal op-1 operation=activate state=locked state=inventoried
    mkdir -p "${J}"
    printf 'state=susp' >>"${J}/op-1"
    local before after
    before="$(cd "${J}" && stat -c '%n %s %a %Y %i' -- * && sha256sum -- *)"
    run_check
    assert_failure 10
    after="$(cd "${J}" && stat -c '%n %s %a %Y %i' -- * && sha256sum -- *)"
    [[ "${before}" == "${after}" ]]
}

# --- P04-A2: the journal grammar (lib/target.sh) --------------------------------
# Each case pairs a valid history that passes (the control) with the same
# history changed in exactly one record, which needs the operator. The
# journal is never changed by check.

ABORTED=(state=locked state=inventoried state=suspended state=resuming_abort state=aborted)
ROLLED=(state=locked state=inventoried state=suspended state=drained state=stopped state=rolling_back state=rolled_back)

# valid_then_manual <message part> <records...>: the control passes with
# the valid history op-1; replacing op-1 by <records> needs the operator,
# and the file is left unchanged.
valid_then_manual() {
    local part="$1" before
    shift
    run_check
    assert_success
    no_finding MANUAL recovery.journal
    rm -f "${J}/op-1"
    journal op-1 "$@"
    before="$(
        stat -c '%s %Y %i' "${J}/op-1"
        sha256sum <"${J}/op-1"
    )"
    manual_journal op-1 "${part}"
    [[ "$(
        stat -c '%s %Y %i' "${J}/op-1"
        sha256sum <"${J}/op-1"
    )" == "${before}" ]]
}

@test "journal grammar: valid histories with and without a build record pass" {
    journal op-1 operation=activate build=0123456789abcdef "${COMPLETE[@]}"
    journal op-2 operation=rollback "${ROLLED[@]}"
    journal op-3 operation=recover build=abcdefabcdef "${ABORTED[@]}"
    run_check
    assert_success
    [[ "$(finding_line recovery.journals)" == 'INFO '*'3 finished'* ]]
}

@test "journal grammar: a build record after a terminal state needs the operator (re-review afterbuild)" {
    journal op-1 operation=activate "${ABORTED[@]}"
    valid_then_manual 'record 7 recorded after the terminal state aborted' \
        operation=activate "${ABORTED[@]}" build=abcdef123456
}

@test "journal grammar: a repeated operation after a terminal state needs the operator (re-review again)" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'recorded after the terminal state completed' \
        operation=activate "${COMPLETE[@]}" operation=activate
}

@test "journal grammar: any record after a terminal state needs the operator" {
    journal op-1 operation=rollback "${ROLLED[@]}"
    valid_then_manual 'recorded after the terminal state rolled_back' \
        operation=rollback "${ROLLED[@]}" 'garbage'
}

@test "journal grammar: an operation value of two words needs the operator (re-review twoops)" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'malformed operation in record 1' \
        'operation=activate rollback' "${COMPLETE[@]}"
}

@test "journal grammar: an operation name that is not approved needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'unknown operation activation in record 1' operation=activation "${COMPLETE[@]}"
}

@test "journal grammar: an operation value with surrounding blanks needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'malformed operation in record 1' 'operation=activate ' "${COMPLETE[@]}"
}

@test "journal grammar: a duplicate operation record needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'duplicate or contradictory operation records (record 2)' \
        operation=activate operation=activate "${COMPLETE[@]}"
}

@test "journal grammar: a record before the operation record needs the operator" {
    journal op-1 operation=activate build=0123456789ab "${COMPLETE[@]}"
    valid_then_manual 'no operation record before record 1 (build)' \
        build=0123456789ab operation=activate "${COMPLETE[@]}"
}

@test "journal grammar: a duplicate or misplaced build record needs the operator" {
    journal op-1 operation=activate build=0123456789ab "${COMPLETE[@]}"
    valid_then_manual 'build record 3 outside the header' \
        operation=activate build=0123456789ab build=0123456789ab "${COMPLETE[@]}"
    rm -f "${J}/op-1"
    journal op-1 operation=activate state=locked build=0123456789ab state=inventoried
    manual_journal op-1 'build record 3 outside the header'
}

@test "journal grammar: a build id that is not lowercase hexadecimal needs the operator" {
    journal op-1 operation=activate build=0123456789ab "${COMPLETE[@]}"
    valid_then_manual 'malformed build record 2' operation=activate build=0123456789xyz "${COMPLETE[@]}"
}

@test "journal grammar: a malformed record after valid records needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'malformed record 6' \
        operation=activate state=locked state=inventoried state=suspended state=drained 'State=stopped' \
        state=swapped_old state=swapped_new state=started state=verified state=resumed state=completed
}

@test "journal grammar: an illegal transition late in the history needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'impossible transition verified -> completed in record 11' \
        operation=activate state=locked state=inventoried state=suspended state=drained state=stopped \
        state=swapped_old state=swapped_new state=started state=verified state=completed
}

@test "journal grammar: contradictory terminal evidence needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'recorded after the terminal state completed' \
        operation=activate "${COMPLETE[@]}" state=rolled_back
}

@test "journal grammar: an incomplete final record after a valid terminal state needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    run_check
    assert_success
    printf 'state=compl' >>"${J}/op-1"
    manual_journal op-1 'incomplete final record'
}

@test "journal grammar: an unknown record type after a valid history needs the operator" {
    journal op-1 operation=activate "${COMPLETE[@]}"
    valid_then_manual 'unknown record note in record 2' operation=activate note=x "${COMPLETE[@]}"
}

@test "journal grammar: a terminal failure state is valid but needs the operator, never success" {
    journal op-1 operation=rollback state=locked state=inventoried state=suspended state=drained state=stopped \
        state=rolling_back state=rollback_failed
    run_check
    assert_failure 10
    [[ "$(finding_line recovery.journal:op-1)" == 'MANUAL '*'rollback_failed'* ]]
}

@test "journal grammar: an unreadable journal next to a valid one is missing evidence, not manual work" {
    ((EUID != 0)) || skip 'root reads any file'
    journal op-1 operation=activate "${COMPLETE[@]}"
    journal op-2 operation=activate "${COMPLETE[@]}"
    chmod 000 "${J}/op-2"
    run_check
    assert_failure 2
    finding UNVERIFIED recovery.journal:op-2
    no_finding MANUAL recovery.journal
}
