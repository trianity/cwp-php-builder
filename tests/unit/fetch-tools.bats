#!/usr/bin/env bats
# policy-file-allow: CPB020 samples check that plain HTTP lock entries are rejected
#
# Tests for tests/tools/fetch-tools.sh. Downloads use local file:// fixtures,
# enabled only through CPB_TEST_ALLOW_FILE_URL=1; no network access.

load test_helper

setup() {
    FETCH="${CPB_REPO_ROOT}/tests/tools/fetch-tools.sh"
    FIX="${BATS_TEST_TMPDIR}/fixtures"
    mkdir -p "${FIX}"
    export CPB_TOOLS_DIR_UNDER_TEST="${BATS_TEST_TMPDIR}/tools"
}

# fn <function> <args...>: call a fetch-tools.sh function in a clean subshell.
fn() {
    run bash -c 'source "$1"; shift; "$@"' _ "${FETCH}" "$@"
}

# fetch <lock content lines...>: run the fetcher against a temporary lock.
fetch() {
    printf '%s\n' "$@" >"${BATS_TEST_TMPDIR}/tools.lock"
    run env CPB_TOOLS_LOCK="${BATS_TEST_TMPDIR}/tools.lock" \
        CPB_TOOLS_DIR="${CPB_TOOLS_DIR_UNDER_TEST}" CPB_TEST_ALLOW_FILE_URL=1 "${FETCH}"
}

sha() {
    sha256sum "$1" | cut -d' ' -f1
}

ZERO_SHA="sha256:$(printf '0%.0s' {1..64})"
ZERO_COMMIT="$(printf '0%.0s' {1..40})"

@test "valid archive, binary and git entries are accepted" {
    fn validate_lock_line shellcheck archive v1 https://example.org/a.tar.xz "${ZERO_SHA}"
    assert_success
    fn validate_lock_line shfmt binary v1 https://example.org/shfmt "${ZERO_SHA}"
    assert_success
    fn validate_lock_line bats-core git v1 https://example.org/b.git "${ZERO_COMMIT}"
    assert_success
}

@test "plain HTTP URL is rejected" {
    fn validate_lock_line shfmt binary v1 http://example.org/shfmt "${ZERO_SHA}"
    assert_failure
    assert_output --partial 'https'
}

@test "file URL is rejected outside tests" {
    run env -u CPB_TEST_ALLOW_FILE_URL bash -c 'source "$1"; validate_lock_line x binary v1 file:///tmp/x "$2"' _ "${FETCH}" "${ZERO_SHA}"
    assert_failure
    assert_output --partial 'file:// URLs are only allowed in tests'
}

@test "malformed pins and kinds are rejected" {
    fn validate_lock_line shfmt binary v1 https://example.org/x sha256:abc
    assert_failure
    fn validate_lock_line bats-core git v1 https://example.org/x.git abc123
    assert_failure
    fn validate_lock_line shfmt rpm v1 https://example.org/x "${ZERO_SHA}"
    assert_failure
    fn validate_lock_line Bad_Name binary v1 https://example.org/x "${ZERO_SHA}"
    assert_failure
}

@test "lock line with the wrong number of fields fails with its line number" {
    fetch '# comment' 'shfmt binary v1 https://example.org/x'
    assert_failure
    assert_output --partial 'tools.lock:2: expected 5 fields'
}

@test "verify_sha256 accepts a match and rejects a mismatch" {
    printf 'data' >"${FIX}/f"
    fn verify_sha256 "${FIX}/f" "sha256:$(sha "${FIX}/f")"
    assert_success
    fn verify_sha256 "${FIX}/f" "${ZERO_SHA}"
    assert_failure
    assert_output --partial 'sha256 mismatch'
}

@test "binary tool is installed, stamped and then up to date" {
    printf '#!/bin/sh\necho fake-shfmt\n' >"${FIX}/shfmt"
    local entry
    entry="shfmt binary v9 file://${FIX}/shfmt sha256:$(sha "${FIX}/shfmt")"
    fetch "${entry}"
    assert_success
    assert_output --partial 'shfmt v9: installed'
    run "${CPB_TOOLS_DIR_UNDER_TEST}/bin/shfmt"
    assert_output 'fake-shfmt'
    fetch "${entry}"
    assert_success
    assert_output --partial 'shfmt v9: up to date'
}

@test "checksum mismatch installs nothing" {
    printf '#!/bin/sh\necho evil\n' >"${FIX}/shfmt"
    fetch "shfmt binary v9 file://${FIX}/shfmt ${ZERO_SHA}"
    assert_failure
    assert_output --partial 'sha256 mismatch'
    [[ ! -e "${CPB_TOOLS_DIR_UNDER_TEST}/bin/shfmt" ]]
    [[ ! -e "${CPB_TOOLS_DIR_UNDER_TEST}/stamps/shfmt" ]]
}

@test "archive tool is extracted and installed" {
    mkdir -p "${FIX}/src/shellcheck-v9"
    printf '#!/bin/sh\necho fake-shellcheck\n' >"${FIX}/src/shellcheck-v9/shellcheck"
    chmod +x "${FIX}/src/shellcheck-v9/shellcheck"
    tar -C "${FIX}/src" -cJf "${FIX}/sc.tar.xz" shellcheck-v9
    fetch "shellcheck archive v9 file://${FIX}/sc.tar.xz sha256:$(sha "${FIX}/sc.tar.xz")"
    assert_success
    run "${CPB_TOOLS_DIR_UNDER_TEST}/bin/shellcheck"
    assert_output 'fake-shellcheck'
}

@test "git tool must resolve to the pinned commit" {
    local src="${FIX}/bats-core"
    mkdir -p "${src}/bin"
    printf '#!/bin/sh\necho fake-bats\n' >"${src}/bin/bats"
    chmod +x "${src}/bin/bats"
    git -C "${src}" init --quiet
    git -C "${src}" add -A
    git -C "${src}" -c user.name=t -c user.email=t@example.invalid commit --quiet -m init
    git -C "${src}" tag v9
    local head
    head="$(git -C "${src}" rev-parse HEAD)"

    fetch "bats-core git v9 file://${src} ${ZERO_COMMIT}"
    assert_failure
    assert_output --partial "resolves to ${head}"
    [[ ! -e "${CPB_TOOLS_DIR_UNDER_TEST}/lib/bats-core" ]]

    fetch "bats-core git v9 file://${src} ${head}"
    assert_success
    run "${CPB_TOOLS_DIR_UNDER_TEST}/bin/bats"
    assert_output 'fake-bats'
    [[ ! -e "${CPB_TOOLS_DIR_UNDER_TEST}/lib/bats-core/.git" ]]
}

@test "the committed lock file is valid" {
    run env -u CPB_TEST_ALLOW_FILE_URL bash -c 'source "$1"; read_lock "$2"' _ "${FETCH}" "${CPB_REPO_ROOT}/tests/tools/tools.lock"
    assert_success
    assert_line --index 0 --partial 'shellcheck archive'
    [[ "${#lines[@]}" -eq 5 ]]
}
