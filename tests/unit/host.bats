#!/usr/bin/env bats
# shellcheck disable=SC2016 # fake tools are literal shell text on purpose
# lib/host.sh: the only way discovery reads host files and runs host tools.
# Production: tools come from the trusted directories only, with a clean
# environment. Tests: --test-root maps every path and tool into a fixture
# tree; it is honoured only for a non-root user with the explicit switch
# (P04 additional requirement 2).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/host.sh
    source "${CPB_REPO_ROOT}/lib/host.sh"
    ROOT="${BATS_TEST_TMPDIR}/root"
    mkdir -p "${ROOT}/bin" "${ROOT}/etc"
}

fake() {
    local name="$1"
    shift
    printf '#!/bin/bash\n%s\n' "$@" >"${ROOT}/bin/${name}"
    chmod 0755 "${ROOT}/bin/${name}"
}

@test "host: production maps paths to themselves" {
    cpb_host_init ''
    run cpb_host_path /etc/os-release
    assert_output /etc/os-release
    [[ "${CPB_TEST_ROOT}" == '' ]]
}

@test "host: a test root maps paths into the fixture tree" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    run cpb_host_path /etc/os-release
    assert_output "${ROOT}/etc/os-release"
}

@test "host: an inherited switch alone does not enable test mode" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init ''
    [[ -z "${CPB_TEST_ROOT}" ]]
    run cpb_host_path /etc/os-release
    assert_output /etc/os-release
}

@test "host: a test root without the switch is refused" {
    run cpb_host_init "${ROOT}"
    assert_failure
}

@test "host: a test root is refused for root" {
    ((EUID == 0)) || skip 'needs EUID 0; run in a user namespace (supplementary stage)'
    CPB_TEST_ALLOW_TEST_ROOT=1 run cpb_host_init "${ROOT}"
    assert_failure
}

@test "host: the simulated identity is read from the fixture, defaulting to the real one" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    [[ "${CPB_EUID}" == "${EUID}" ]]
    printf 'euid=0\n' >"${ROOT}/identity"
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    [[ "${CPB_EUID}" == 0 ]]
    [[ "${CPB_EUID_SOURCE}" == simulated ]]
}

@test "host: a malformed simulated identity is refused" {
    printf 'euid=root\n' >"${ROOT}/identity"
    CPB_TEST_ALLOW_TEST_ROOT=1 run cpb_host_init "${ROOT}"
    assert_failure
}

@test "host: production finds tools only in the trusted directories" {
    cpb_host_init ''
    fake uname 'echo planted'
    PATH="${ROOT}/bin:${PATH}" cpb_tool_find uname
    [[ "${CPB_TOOL}" == /usr/bin/uname || "${CPB_TOOL}" == /bin/uname ]]
}

@test "host: test mode finds tools only in the fixture" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    run cpb_tool_find uname
    assert_failure
    fake uname 'echo x86_64'
    cpb_tool_find uname
    [[ "${CPB_TOOL}" == "${ROOT}/bin/uname" ]]
}

@test "host: tool names are plain names" {
    cpb_host_init ''
    run cpb_tool_find ../bin/sh
    assert_failure
    run cpb_tool_find /bin/sh
    assert_failure
}

@test "host: capture keeps stdout, stderr and status apart" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t 'echo out1; echo err1 >&2; echo out2; echo err2 >&2; exit 3'
    cpb_capture t || true
    [[ "${CPB_OUT}" == $'out1\nout2' ]]
    [[ "${CPB_ERR}" == $'err1\nerr2' ]]
    [[ "${CPB_RC}" == 3 ]]
    [[ "${CPB_EV}" == failed ]]
}

@test "host: capture classifies a missing tool" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    run cpb_capture absent-tool
    assert_failure
    cpb_capture absent-tool || true
    [[ "${CPB_EV}" == tool-missing ]]
}

@test "host: capture classifies permission denials" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t 'echo "t: cannot open /x: Permission denied" >&2; exit 1'
    cpb_capture t || true
    [[ "${CPB_EV}" == denied ]]
}

@test "host: capture of a success is ok and output survives special characters" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t "printf '%s\\n' 'a \$(b) \`c\` \"d\" --cpb-x--'"
    cpb_capture t
    [[ "${CPB_EV}" == ok ]]
    [[ "${CPB_OUT}" == 'a $(b) `c` "d" --cpb-x--' ]]
}

@test "host: tools run with a clean environment and no stdin" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t 'echo "path=$PATH lc=$LC_ALL secret=${CPB_SECRET:-unset}"; cat'
    CPB_SECRET=leak cpb_capture t <<<'stdin data'
    [[ "${CPB_OUT}" == "path=${CPB_TRUSTED_PATH} lc=C secret=unset" ]]
}

@test "host: arguments are passed verbatim" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t 'printf "<%s>" "$@"'
    cpb_capture t 'a b' '' '*' '-n'
    [[ "${CPB_OUT}" == '<a b><><*><-n>' ]]
}

@test "host: a hanging tool times out" {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_TOOL_TIMEOUT=1 cpb_host_init "${ROOT}"
    fake t 'exec sleep 30'
    cpb_capture t || true
    [[ "${CPB_EV}" == timeout ]]
}

@test "host: capture writes no file" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    fake t 'echo hi; echo there >&2'
    local tmp="${BATS_TEST_TMPDIR}/tmpdir"
    mkdir "${tmp}"
    TMPDIR="${tmp}" cpb_capture t
    [[ -z "$(ls -A "${tmp}")" ]]
}

@test "host: a trusted executable needs root-owned, unwritable path components" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    mkdir -p "${ROOT}/opt/x/bin"
    printf '#!/bin/bash\necho ran\n' >"${ROOT}/opt/x/bin/php"
    chmod 0755 "${ROOT}/opt/x/bin/php"
    # fake stat: path|uid|mode|type, as lib/host.sh asks for it
    fake stat 'p="${@: -1}"; case "$p" in /opt/x/bin) echo "0|777|directory";; */php) echo "0|755|regular file";; *) echo "0|755|directory";; esac'
    run cpb_trusted_exec /opt/x/bin/php -v
    assert_failure
    [[ "${output}" == *'/opt/x/bin is writable by group or others'* ]]
    fake stat 'p="${@: -1}"; case "$p" in */php) echo "1000|755|regular file";; *) echo "0|755|directory";; esac'
    run cpb_trusted_exec /opt/x/bin/php -v
    assert_failure
    [[ "${output}" == *'not owned by root'* ]]
    fake stat 'p="${@: -1}"; case "$p" in */php) echo "0|755|regular file";; *) echo "0|755|directory";; esac'
    cpb_trusted_exec /opt/x/bin/php -v
    [[ "${CPB_OUT}" == ran ]]
}

@test "host: a trusted executable must be an absolute path without dot segments" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    run cpb_trusted_exec opt/x/php
    assert_failure
    run cpb_trusted_exec /opt/../x/php
    assert_failure
}

@test "host: production ignores a planted tool earlier in PATH" {
    local marker="${BATS_TEST_TMPDIR}/planted-ran"
    fake getenforce "touch '${marker}'; echo Enforcing"
    local planted_path="${ROOT}/bin:${PATH}"
    PATH="${planted_path}" cpb_host_init ''
    PATH="${planted_path}" cpb_capture getenforce || true
    [[ ! -e "${marker}" ]]
}

@test "host: a file below a missing directory is absent when the nearest existing parent is searchable" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    cpb_read_file /etc/missing/deeper/file || true
    [[ "${CPB_EV}" == absent ]]
}

@test "host: a file below an unsearchable directory is denied, not absent" {
    CPB_TEST_ALLOW_TEST_ROOT=1 cpb_host_init "${ROOT}"
    mkdir -p "${ROOT}/etc/private"
    chmod 000 "${ROOT}/etc/private"
    cpb_read_file /etc/private/sub/file || true
    chmod 755 "${ROOT}/etc/private"
    [[ "${CPB_EV}" == denied ]]
}

@test "host: a relative path is malformed evidence, never an endless parent walk" {
    run timeout 10 bash -c 'source "$1/lib/util.sh"; source "$1/lib/host.sh"; cpb_host_init ""
        cpb_read_file "a b/c"; echo "$?|${CPB_EV}"
        cpb_php_build_info " leading space row"; echo "$?|${PB_EV}"' _ "${CPB_REPO_ROOT}"
    assert_success
    assert_line --index 0 '1|malformed'
    assert_line --index 1 '1|malformed'
}
