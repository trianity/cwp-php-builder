#!/usr/bin/env bats
# Secrets never reach a log file, the terminal or a report (CR-P04-017;
# architecture §6, AC-35). Every sink is filtered before it is written:
# formatted log lines, the output of commands run with cpb_log_run (both
# streams, before persistence), the replay of its last lines on failure,
# error and hint messages, and report findings and state lines.
#
# Synthetic data only: every secret value contains EXAMPLE_ONLY, and no
# sink may contain that marker.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/log.sh
    source "${CPB_REPO_ROOT}/lib/log.sh"
    LOG="${BATS_TEST_TMPDIR}/run.log"
}

# Supported secret forms, one per line (mixed case, quoting, separators).
SECRETS=(
    'password=EXAMPLE_ONLY_1'
    'PASSWORD=EXAMPLE_ONLY_2'
    'Db_Password: EXAMPLE_ONLY_3'
    'passwd = EXAMPLE_ONLY_4'
    'MYSQL_PWD_PASSPHRASE="EXAMPLE_ONLY with spaces"'
    "api_key='EXAMPLE_ONLY single quoted'"
    'X-Api-Key: EXAMPLE_ONLY_5'
    'client_SECRET=EXAMPLE_ONLY_6'
    'AUTH_TOKEN=EXAMPLE_ONLY_7'
    'private_key=EXAMPLE_ONLY_8'
    'credentials: EXAMPLE_ONLY_9'
    '{"password": "EXAMPLE_ONLY json", "Token":"EXAMPLE_ONLY_10"}'
    'Authorization: Bearer EXAMPLE_ONLY.jwt-11'
    'authorization: Basic EXAMPLE_ONLY12=='
    'fetch https://cwpuser:EXAMPLE_ONLY_13@mirror.example.invalid/repo'
    'mysql --password EXAMPLE_ONLY_14 --user root'
    'tool --api-key=EXAMPLE_ONLY_15'
)

@test "redaction: every supported form is redacted in one line" {
    local s out
    for s in "${SECRETS[@]}"; do
        out="$(cpb_sanitize "${s}")"
        [[ "${out}" != *EXAMPLE_ONLY* ]] || {
            printf 'not redacted: %s -> %s\n' "${s}" "${out}" >&2
            return 1
        }
        [[ "${out}" == *'<redacted>'* ]]
    done
}

@test "redaction: the key, separator and surrounding text stay readable" {
    run cpb_sanitize 'connect PASSWORD="EXAMPLE_ONLY a b" host=db.example.invalid port=3306'
    assert_output 'connect PASSWORD=<redacted> host=db.example.invalid port=3306'
    run cpb_sanitize 'https://cwpuser:EXAMPLE_ONLY@mirror.example.invalid/x'
    assert_output 'https://cwpuser:<redacted>@mirror.example.invalid/x'
    run cpb_sanitize 'Authorization: Bearer EXAMPLE_ONLY'
    refute_output --partial EXAMPLE_ONLY
    assert_output --partial 'Authorization:'
}

@test "redaction: text without secrets is unchanged" {
    run cpb_sanitize 'rpm -V clean; 3 files; /opt/alt/php-fpm85/usr ok'
    assert_output 'rpm -V clean; 3 files; /opt/alt/php-fpm85/usr ok'
}

@test "redaction: a private key block is removed" {
    run cpb_sanitize $'-----BEGIN OPENSSH PRIVATE KEY-----\nEXAMPLE_ONLY_line1\nEXAMPLE_ONLY_line2\n-----END OPENSSH PRIVATE KEY-----\nafter'
    refute_output --partial EXAMPLE_ONLY
    assert_output --partial 'after'
}

@test "redaction: control characters cannot hide or forge text" {
    run cpb_sanitize $'pass\033[8mword=EXAMPLE_ONLY\033[0m\rforged'
    refute_output --partial $'\033'
    refute_output --partial $'\r'
    run cpb_sanitize $'token\x00=EXAMPLE_ONLY'
    refute_output --partial EXAMPLE_ONLY
}

@test "redaction: log lines are redacted whatever the key case" {
    local s
    for s in "${SECRETS[@]}"; do
        run cpb_log_line INFO build "${s}"
        refute_output --partial EXAMPLE_ONLY
    done
}

# leaky <rc>: a command that prints every secret form on stdout and stderr,
# in multi-line output, then exits with <rc>
leaky() {
    local s
    for s in "${SECRETS[@]}"; do
        printf 'out: %s\n' "${s}"
        printf 'err: %s\n' "${s}" >&2
    done
    printf -- '-----BEGIN RSA PRIVATE KEY-----\nEXAMPLE_ONLY_pem\n-----END RSA PRIVATE KEY-----\n'
    printf 'final line without newline token=EXAMPLE_ONLY_last'
    return "$1"
}

@test "redaction: a failing command's output is filtered in the log and in the replay" {
    cpb_log_open "${LOG}"
    run --separate-stderr cpb_log_run build leaky 4
    assert_failure 4
    grep -q 'command failed with status 4' "${LOG}"
    [[ "${stderr}" == *'out: password=<redacted>'* ]]
    [[ "${stderr}" != *EXAMPLE_ONLY* ]]
    [[ "${output}" != *EXAMPLE_ONLY* ]]
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
    grep -q 'err: PASSWORD=<redacted>' "${LOG}"
    grep -q 'final line without newline token=<redacted>' "${LOG}"
}

@test "redaction: a successful command's output is filtered and its status kept" {
    cpb_log_open "${LOG}"
    run --separate-stderr cpb_log_run build leaky 0
    assert_success
    [[ -z "${stderr}" ]]
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
}

@test "redaction: the status survives pipefail and errexit in the caller" {
    cpb_log_open "${LOG}"
    run bash -c 'set -Eeuo pipefail; source "$1/lib/util.sh"; source "$1/lib/log.sh"; cpb_log_open "$2"
        rc=0; cpb_log_run build bash -c "echo token=EXAMPLE_ONLY; exit 7" 2>/dev/null || rc=$?; echo "rc=${rc}"' _ \
        "${CPB_REPO_ROOT}" "${LOG}"
    assert_success
    assert_output 'rc=7'
}

@test "redaction: error and hint messages are redacted before the terminal" {
    run --separate-stderr cpb_err 'cannot connect with Password=EXAMPLE_ONLY'
    [[ "${stderr}" == 'build.sh: error: cannot connect with Password=<redacted>' ]]
    run --separate-stderr cpb_hint 'retry with --api-key EXAMPLE_ONLY'
    [[ "${stderr}" != *EXAMPLE_ONLY* ]]
    run --separate-stderr cpb_die 3 $'secret:\tEXAMPLE_ONLY'
    assert_failure 3
    [[ "${stderr}" != *EXAMPLE_ONLY* ]]
}

# --- P04-A2 (CR-P04-017): values with blanks, hyphens and line ends -------------

# san <text>: the sanitized text in OUT
san() { cpb_sanitize_to OUT "$1"; }

@test "redaction: an option value of two words is redacted whole (re-review)" {
    # as written to a log by "run: $*", the quotes are gone
    san 'run: tool --token two EXAMPLE_ONLY'
    [[ "${OUT}" == 'run: tool --token <redacted>' ]]
    san 'run: tool --token "two EXAMPLE_ONLY" --prefix=/opt'
    [[ "${OUT}" == 'run: tool --token <redacted> --prefix=/opt' ]]
    # control: an option without a key word is untouched
    san 'run: tool --prefix two words'
    [[ "${OUT}" == 'run: tool --prefix two words' ]]
}

@test "redaction: an option value that starts with a hyphen is redacted (re-review)" {
    san 'tool --password -EXAMPLE_ONLY-x --user root'
    [[ "${OUT}" == 'tool --password <redacted>' ]]
    san 'tool --Secret --EXAMPLE_ONLY'
    [[ "${OUT}" == 'tool --Secret <redacted>' ]]
}

@test "redaction: unquoted values with blanks are redacted to the end of the line" {
    san 'password=two EXAMPLE_ONLY words'
    [[ "${OUT}" == 'password=<redacted>' ]]
    san 'Api_Key: EXAMPLE_ONLY and more'
    [[ "${OUT}" == 'Api_Key: <redacted>' ]]
}

@test "redaction: case, blanks and separators" {
    local t
    for t in 'PASSWORD=EXAMPLE_ONLY' 'PassWord = EXAMPLE_ONLY' $'password\t=\tEXAMPLE_ONLY' \
        'password:=EXAMPLE_ONLY' 'password => EXAMPLE_ONLY' $'token:\tEXAMPLE_ONLY' \
        $'--token\tEXAMPLE_ONLY' '"Secret" : "EXAMPLE_ONLY"' "'token'='EXAMPLE_ONLY'"; do
        san "${t}"
        [[ "${OUT}" != *EXAMPLE_ONLY* && "${OUT}" == *'<redacted>'* ]] || {
            printf 'leaked: %q -> %s\n' "${t}" "${OUT}" >&2
            return 1
        }
    done
}

@test "redaction: quoted values end at their own quote, escapes included" {
    san 'password="EXAMPLE_ONLY \"inner\" words" user=root'
    [[ "${OUT}" == 'password=<redacted> user=root' ]]
    san "token='EXAMPLE_ONLY words' user=root"
    [[ "${OUT}" == 'token=<redacted> user=root' ]]
}

@test "redaction: an unterminated quote is redacted to the end of the text" {
    san 'password="EXAMPLE_ONLY never closed user=root'
    [[ "${OUT}" == 'password=<redacted>' ]]
    san $'password="EXAMPLE_ONLY\nsecond EXAMPLE_ONLY line'
    [[ "${OUT}" == 'password=<redacted>' ]]
}

@test "redaction: a quoted secret over two lines is redacted in one text (re-review)" {
    san $'password="EXAMPLE_ONLY first\nEXAMPLE_ONLY continued" after'
    [[ "${OUT}" == 'password=<redacted> after' ]]
}

@test "redaction: a key at the end of a line takes the next line as its value" {
    san $'password:\n  EXAMPLE_ONLY on the next line\nlast'
    [[ "${OUT}" == 'password:\n  <redacted>\nlast' ]]
}

# multi <status>: a command whose secrets span lines
multi() {
    printf 'before\n'
    printf 'password="EXAMPLE_ONLY first\n'
    printf 'EXAMPLE_ONLY continued" tail\n'
    printf -- '--token\n'
    printf 'EXAMPLE_ONLY next line\n'
    printf "api_key='EXAMPLE_ONLY\n"
    printf "EXAMPLE_ONLY'\n"
    printf 'after\n'
    return "$1"
}

@test "redaction: a quoted secret split over lines is never persisted or replayed (re-review)" {
    cpb_log_open "${LOG}"
    local before
    before="$(find "${BATS_TEST_TMPDIR}" "${TMPDIR:-/tmp}" -maxdepth 1 -type f -newer "${LOG}" 2>/dev/null | sort)"
    run --separate-stderr cpb_log_run build multi 3
    assert_failure 3
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
    [[ "${stderr}" != *EXAMPLE_ONLY* ]]
    grep -qx 'before' "${LOG}"
    grep -qx 'password=<redacted> tail' "${LOG}"
    grep -qx -- '--token\\n<redacted>' "${LOG}"
    grep -qx 'after' "${LOG}"
    # no temporary file was written: the filter streams into the log
    run bash -c 'find "$1" "$2" -maxdepth 1 -type f -newer "$3" 2>/dev/null | grep -v -x -F "$3" | sort' _ \
        "${BATS_TEST_TMPDIR}" "${TMPDIR:-/tmp}" "${LOG}"
    # (bats keeps the captured stderr in its own separate-stderr-* file)
    [[ "$(grep -v -E '/separate-stderr-[^/]*$' <<<"${output}" | grep -v -x -F -- "${before}")" == '' ]] || {
        printf 'new files: %s\n' "${output}" >&2
        return 1
    }
    run grep -rl EXAMPLE_ONLY "${BATS_TEST_TMPDIR}"
    assert_failure
}

@test "redaction: the stream filter keeps the status and the line order" {
    cpb_log_open "${LOG}"
    run cpb_log_run build multi 0
    assert_success
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
    [[ "$(grep -n -x 'after' "${LOG}" | cut -d: -f1)" -gt "$(grep -n -x 'before' "${LOG}" | cut -d: -f1)" ]]
}

endless() {
    printf 'password="EXAMPLE_ONLY never closed\n'
    local i
    for ((i = 0; i < 300; i++)); do printf 'EXAMPLE_ONLY line %s\n' "${i}"; done
    return 5
}

@test "redaction: a secret value that never ends withholds the rest of the stream" {
    cpb_log_open "${LOG}"
    run --separate-stderr cpb_log_run build endless 5
    assert_failure 5
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
    grep -q 'a secret value does not end; the rest of this output is withheld' "${LOG}"
}

@test "redaction: a secret at the end of the stream without a line end is redacted" {
    cpb_log_open "${LOG}"
    run cpb_log_run build bash -c 'printf "token=\"EXAMPLE_ONLY open"'
    assert_success
    run grep -c EXAMPLE_ONLY "${LOG}"
    assert_output 0
}
