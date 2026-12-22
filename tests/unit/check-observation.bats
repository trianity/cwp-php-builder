#!/usr/bin/env bats
# Observation and error model (CR-P04-005, architecture §2.1): every normal
# outcome of an external observation (failure, timeout, missing tool, empty
# or malformed output) is a reportable finding, discovery continues, the
# report is complete, and the exit code follows 10 > 2 > 0. Only a defect of
# the builder itself is an internal error (exit 1).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

# A stopped (unfinished) activation journal in $ROOT: manual intervention,
# exit 10.
stopped_journal() {
    put var/lib/cwp-php-builder/journal/op-1 operation=activate build=b1 state=locked state=inventoried \
        state=suspended state=drained state=stopped
}

# mode_apply <root> <tool> <mode>
mode_apply() {
    local root="$1" tool="$2" mode="$3"
    mkdir -p "${root}/data/fail" "${root}/data/empty" "${root}/data/garbage"
    case "${mode}" in
    failed) printf '%s: synthetic failure\n' "${tool}" >"${root}/data/fail/${tool}" && echo 3 >"${root}/data/fail/${tool}.rc" ;;
    timeout) printf '%s: synthetic timeout\n' "${tool}" >"${root}/data/fail/${tool}" && echo 124 >"${root}/data/fail/${tool}.rc" ;;
    missing) rm -f "${root}/bin/${tool}" ;;
    empty) : >"${root}/data/empty/${tool}" ;;
    garbage)
        printf '%s\n' ' leading space row' '=value-without-key' 'key-without-value=' '|||' '[]' \
            $'control\x01char' 'a b c d e f g h i j k l m n o p q r s t' '0:0 / - - -' \
            '/ /dev/x xfs rw 0:0' '1 2 3' 'S.5....T.  ' 'PHP' >"${root}/data/garbage/${tool}"
        ;;
    esac
}

# matrix <tool>: for each outcome, with and without an unfinished journal,
# run check on its own copy of the fixture (in parallel), then assert a
# complete report, no internal error and the expected precedence.
matrix() {
    local tool="$1" mode j dir rc result
    local -a dirs=()
    # shellcheck disable=SC2153 # ROOT is set by check_host
    for mode in failed timeout missing empty garbage; do
        for j in 0 1; do
            dir="${BATS_TEST_TMPDIR}/${mode}-${j}"
            cp -a "${ROOT}" "${dir}"
            mode_apply "${dir}" "${tool}" "${mode}"
            ((j == 0)) || ROOT="${dir}" stopped_journal
            dirs+=("${dir}")
            (
                rc=0
                CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 "${BUILD_SH}" \
                    --profile-dir "${CHECK_PROFILES}" --test-root "${dir}" check 8.5.14 \
                    >"${dir}.out" 2>"${dir}.err" || rc=$?
                echo "${rc}" >"${dir}.rc"
            ) &
        done
    done
    wait
    for dir in "${dirs[@]}"; do
        rc="$(<"${dir}.rc")"
        result="$(tail -n1 "${dir}.out")"
        if grep -q 'internal error' "${dir}.err" || ! grep -q '^\[fingerprint\]$' "${dir}.out"; then
            printf '%s: incomplete report or internal error (exit %s)\nstderr: %s\nlast: %s\n' \
                "${dir##*/}" "${rc}" "$(cat "${dir}.err")" "${result}" >&2
            return 1
        fi
        case "${dir}" in
        *-1)
            if [[ "${rc}" != 10 || "${result}" != 'result: MANUAL INTERVENTION REQUIRED (exit 10)' ]]; then
                printf '%s: expected exit 10 with the journal, got %s (%s)\n' "${dir##*/}" "${rc}" "${result}" >&2
                return 1
            fi
            ;;
        *)
            case "${rc}|${result}" in
            '0|result: PASS' | '2|result: FAIL (exit 2)' | '10|result: MANUAL INTERVENTION REQUIRED (exit 10)') ;;
            *)
                printf '%s: exit %s does not match the result line %s\n' "${dir##*/}" "${rc}" "${result}" >&2
                return 1
                ;;
            esac
            ;;
        esac
    done
}

@test "observation: uname outcomes are findings, never internal errors" { matrix uname; }
@test "observation: nproc outcomes are findings, never internal errors" { matrix nproc; }
@test "observation: getenforce outcomes are findings, never internal errors" { matrix getenforce; }
@test "observation: rpm outcomes are findings, never internal errors" { matrix rpm; }
@test "observation: dnf outcomes are findings, never internal errors" { matrix dnf; }
@test "observation: findmnt outcomes are findings, never internal errors" { matrix findmnt; }
@test "observation: df outcomes are findings, never internal errors" { matrix df; }
@test "observation: quota outcomes are findings, never internal errors" {
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,usrquota|253:0|47244640256|42949672960|23068672|22000000'
    matrix quota
}
@test "observation: lsattr outcomes are findings, never internal errors" { matrix lsattr; }
@test "observation: matchpathcon outcomes are findings, never internal errors" {
    put data/getenforce Enforcing
    matrix matchpathcon
}
@test "observation: stat outcomes are findings, never internal errors" { matrix stat; }
@test "observation: systemctl outcomes are findings, never internal errors" { matrix systemctl; }
@test "observation: readlink outcomes are findings, never internal errors" { matrix readlink; }
@test "observation: getent outcomes are findings, never internal errors" { matrix getent; }
@test "observation: monit outcomes are findings, never internal errors" {
    set_installed monit 0:5.33.0-1.el9 x86_64
    set_unit monit.service LoadState=loaded ActiveState=active
    matrix monit
}
@test "observation: sha256sum outcomes are findings, never internal errors" { matrix sha256sum; }
@test "observation: gcc outcomes are findings, never internal errors" { matrix gcc; }
@test "observation: ld outcomes are findings, never internal errors" { matrix ld; }
@test "observation: pkg-config outcomes are findings, never internal errors" { matrix pkg-config; }

@test "observation: a failed tool keeps its status and first diagnostic line" {
    mode_apply "${ROOT}" uname failed
    run_check
    assert_failure 2
    run finding_line platform.arch
    assert_output --partial '[failed]'
    assert_output --partial 'exit 3'
    assert_output --partial 'uname: synthetic failure'
}

@test "observation: a real timeout is reported as timeout and discovery continues" {
    put data/hang/uname
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 CPB_TEST_TOOL_TIMEOUT=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_failure 2
    run finding_line platform.arch
    assert_output --partial '[timeout]'
    assert_output --partial 'timed out after 1 s'
}

@test "observation: an inaccessible service manager does not hide an unfinished journal" {
    fail_tool systemctl 'Failed to connect to bus: No such file or directory'
    stopped_journal
    run_check
    assert_failure 10
    finding MANUAL 'recovery.journal:op-1'
    assert_line 'result: MANUAL INTERVENTION REQUIRED (exit 10)'
}

@test "observation: a repository row with a leading space is malformed, not an internal error" {
    put data/dnf/repolist ' leading AlmaLinux' 'appstream AlmaLinux 9 - AppStream' 'baseos AlmaLinux 9 - BaseOS' \
        'epel Extra Packages for Enterprise Linux 9'
    run_check
    [[ "${stderr}" != *'internal error'* ]]
    assert_line --regexp '^result: '
}

@test "observation: a unit property line without a key is ignored, not an internal error" {
    add data/systemd/cwp-phpfpm.service '=orphan value'
    run_check
    [[ "${stderr}" != *'internal error'* ]]
    assert_line --regexp '^result: '
}

@test "observation: an abnormal shell termination is reported as an internal error (exit 1)" {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 CPB_TEST_INTERNAL_FAULT=unbound run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" check 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'internal error in check'* ]]
    [[ "${stderr}" == *'not a preflight result'* ]]
    refute_line --regexp '^result: '
}

@test "observation: every capture outcome is a valid evidence class" {
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/log.sh"
    source "${CPB_REPO_ROOT}/lib/report.sh"
    local ev
    for ev in ok failed denied timeout tool-missing untrusted absent malformed; do
        [[ "${ev}" =~ ${CPB_EVIDENCE_RE} ]]
    done
}

@test "observation: quota rows without grace columns are read, not an internal error" {
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,usrquota,grpquota|253:0|47244640256|42949672960|23068672|22000000'
    put data/quota/user 'Disk quotas for user root (uid 0): ' \
        '     Filesystem  blocks   quota   limit   grace   files   quota   limit   grace' \
        '/dev/mapper/almalinux-root 1000 0 2048000 50 0 0'
    put data/quota/group 'Disk quotas for group root (gid 0): none'
    run_check
    [[ "${stderr}" != *'internal error'* ]]
    run finding_line fs.quota:253:0
    assert_output --partial 'FAIL'
    assert_output --partial 'user quota of root'
}

@test "observation: a quota row with too few fields is malformed evidence" {
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,usrquota|253:0|47244640256|42949672960|23068672|22000000'
    put data/quota/user '/dev/mapper/almalinux-root 1000'
    run_check
    [[ "${stderr}" != *'internal error'* ]]
    run finding_line fs.quota:253:0
    assert_output --regexp '^UNVERIFIED +fs\.quota:253:0 \[malformed\]'
}

@test "observation: a failed quota query is not a pass" {
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,usrquota|253:0|47244640256|42949672960|23068672|22000000'
    put data/fail/quota 'quota: Cannot stat() mounted device: synthetic'
    echo 3 >"${ROOT}/data/fail/quota.rc"
    run_check
    run finding_line fs.quota:253:0
    assert_output --regexp '^UNVERIFIED +fs\.quota:253:0 \[failed\]'
    assert_output --partial 'exit 3'
}
