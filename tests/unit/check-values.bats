#!/usr/bin/env bats
# CR-P04-005 (P04-A2): values read from the host are validated before they
# become an arithmetic operand, an array key or part of a finding ID or
# state key. Decimal text with leading zeros is decimal (never octal), and
# a value that cannot be used is reported under a fixed ID: it is never an
# internal error and never hides other evidence. Each case runs:
#   - alone, in an otherwise valid environment (positive control first);
#   - next to an unfinished journal, which must keep exit 10;
#   - with unrelated optional evidence missing (nproc failing or csf
#     unreadable), which must not change the outcome.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

teardown() {
    chmod -R u+rwx "${ROOT}" 2>/dev/null || true
}

GB=1073741824

interrupted() {
    put var/lib/cwp-php-builder/journal/op-1 operation=activate state=locked state=inventoried
}

no_internal_error() {
    [[ "${stderr}" != *'internal error'* && "${stderr}" != *'syntax error'* && "${stderr}" != *'value too great'* ]] || {
        printf 'unexpected stderr: %s\n' "${stderr}" >&2
        return 1
    }
}

# the three variants: <setup function> <assert function> <expected exit>
three_ways() {
    "$1"
    run_check
    assert_failure_or_success "$3"
    no_internal_error
    "$2"
    interrupted
    run_check
    assert_failure 10
    no_internal_error
    "$2"
    [[ "$(finding_line recovery.journal:op-1)" == MANUAL* ]]
    rm -f "${ROOT}/var/lib/cwp-php-builder/journal/op-1"
    chmod 000 "${ROOT}/etc/csf/csf.pignore"
    run_check
    assert_failure_or_success "$3"
    no_internal_error
    "$2"
    [[ "$(finding_line cwp.csf)" == UNVERIFIED* ]]
}

assert_failure_or_success() {
    if (($1 == 0)); then assert_success; else assert_failure "$1"; fi
}

root_df() { # <avail field text>
    set_mounts "/|/dev/mapper/almalinux-root|xfs|rw,relatime,noquota|253:0|$((50 * GB))|$1|23068672|22000000"
}

# --- df: available bytes with a leading zero (re-review: exit 1) ----------------

zero_df() { root_df 042949672960; }
zero_df_seen() {
    [[ "$(finding_line fs.capacity:253:0)" == 'PASS '*'available 40960 MiB'* ]]
}

@test "values: df available bytes with a leading zero are decimal" {
    root_df 42949672960
    run_check
    assert_success
    zero_df_seen
    three_ways zero_df zero_df_seen 0
}

zero_small_df() { root_df 0987654321; }
zero_small_seen() {
    [[ "$(finding_line fs.capacity:253:0)" == 'FAIL '*'insufficient storage: available 941 MiB'* ]]
}

@test "values: the re-review value 0987654321 is 941 MiB, not an octal error" {
    three_ways zero_small_df zero_small_seen 2
}

huge_df() { root_df 1234567890123456789012; }
huge_seen() {
    [[ "$(finding_line fs.capacity:253:0)" == 'FAIL '*'[malformed]'*'free space unknown'* ]]
}

@test "values: an implausibly long df value is malformed, never an overflow" {
    three_ways huge_df huge_seen 2
}

# --- nproc: 08 (re-review: a bash error) ----------------------------------------

nproc_08() { put data/nproc 08; }
nproc_08_seen() {
    [[ "$(finding_line platform.jobs)" == 'INFO '*'min(8 CPUs'* ]]
    [[ "$(finding_line platform.cpus)" != UNVERIFIED* ]]
}

@test "values: nproc printing 08 is 8 CPUs" {
    put data/nproc 8
    run_check
    assert_success
    nproc_08_seen
    three_ways nproc_08 nproc_08_seen 0
}

nproc_0() { put data/nproc 000; }
nproc_0_seen() {
    [[ "$(finding_line platform.cpus)" == 'UNVERIFIED '*'[malformed]'*'unexpected output: 000'* ]]
}

@test "values: nproc printing 000 is malformed, never zero CPUs" {
    three_ways nproc_0 nproc_0_seen 0
}

# --- /proc/meminfo with leading zeros -------------------------------------------

mem_zero() {
    put proc/meminfo 'MemTotal:        08000000 kB' 'MemAvailable:    06000000 kB'
}
mem_zero_seen() {
    [[ "$(finding_line platform.memory)" == 'PASS '*'available memory 5859 MiB'* ]]
}

@test "values: meminfo values with leading zeros are decimal" {
    three_ways mem_zero mem_zero_seen 0
}

# --- unit names (re-review: bad-fpm?.service, exit 1) ---------------------------

bad_unit() { add data/systemd/list-units 'bad-fpm?.service loaded active running synthetic'; }
bad_unit_seen() {
    [[ "$(finding_line cwp.services)" == 'WARN '*'[malformed]'*'1 service names'*'(1 of them look like FPM services)'* ]]
    [[ "${output}" != *'bad-fpm?'* ]]
}

@test "values: a malformed unit name is reported under a fixed ID, never as an ID" {
    run_check
    assert_success
    [[ -z "$(finding_line cwp.services)" ]]
    three_ways bad_unit bad_unit_seen 0
}

# --- recovery tree and mapped library names -------------------------------------

odd_tree() { mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.failed-a b"; }
odd_tree_seen() {
    [[ "$(finding_line recovery.tree)" == 'WARN '*'[malformed]'*'unusual name (usr.failed-a b)'* ]]
}

@test "values: a recovery tree with an unusual name is reported, never an internal error" {
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr.failed-op-2"
    run_check
    assert_success
    [[ "$(finding_line recovery.tree:usr.failed-op-2)" == INFO* ]]
    [[ -z "$(finding_line recovery.tree)" ]]
    three_ways odd_tree odd_tree_seen 0
}

odd_map() {
    local pid
    pid="$(grep -h '^MainPID=' "${ROOT}"/data/systemd/cwp-phpfpm.service | cut -d= -f2)"
    add "proc/${pid}/maps" "7f0000300000-7f0000400000 r-xp 00000000 fd:00 1004 /usr/lib64/libodd?.so.1"
}
odd_map_seen() {
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'WARN '*'[incompatible]'*'a mapped library with an unusual name'* ]]
    # it cannot be hashed under its name: the fingerprint is incomplete,
    # which is required evidence, as for any unhashable element
    [[ "$(finding_line fingerprint.environment)" == 'UNVERIFIED '*'1 elements could not be hashed'*'required evidence'* ]]
}

@test "values: a mapped library with an unusual name is an anomaly, never a state key" {
    run_check
    assert_success
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == PASS* ]]
    three_ways odd_map odd_map_seen 2
}

# --- quota rows with leading zeros ----------------------------------------------

zero_quota() {
    set_mounts "/|/dev/mapper/almalinux-root|xfs|rw,usrquota|253:0|$((50 * GB))|42949672960|23068672|22000000"
    put data/quota/user 'Disk quotas for user root (uid 0): ' \
        '     Filesystem  blocks   quota   limit   grace   files   quota   limit   grace' \
        '/dev/mapper/almalinux-root  01048576  0  02097152  -  100  0  0  -'
}
zero_quota_seen() {
    [[ "$(finding_line fs.quota:253:0)" == 'FAIL '*'user quota of root'*'1024 MiB left'* ]]
}

@test "values: quota numbers with leading zeros are decimal" {
    three_ways zero_quota zero_quota_seen 2
}
