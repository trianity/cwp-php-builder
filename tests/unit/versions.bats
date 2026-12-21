#!/usr/bin/env bats
# Version argument syntax, support matrix and version manifest
# (lib/version.sh, lib/matrix.sh).
# policy-file-allow: CPB020 negative samples: non-HTTPS source URLs must be rejected

bats_require_minimum_version 1.5.0

# Digests below are sha256 of the text "fixture php-<version>" (no newline):
# real digests of fixture text, never of a PHP archive.
SHA13=22f68496260535c3b6bcf5c38aa7ff54d6b4e84c1c9dd0b07ba77c036f67659e
SHA14=45cfff3c339db19426abc6f7e87a5a1b3993e28e1b3b5fa41d20541c6bd5e75e
URL13=https://example.org/distributions/php-8.5.13.tar.xz
URL14=https://example.org/distributions/php-8.5.14.tar.xz

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/profile.sh
    source "${CPB_REPO_ROOT}/lib/profile.sh"
    # shellcheck source=lib/version.sh
    source "${CPB_REPO_ROOT}/lib/version.sh"
    # shellcheck source=lib/matrix.sh
    source "${CPB_REPO_ROOT}/lib/matrix.sh"
    DATA="${BATS_TEST_TMPDIR}/data"
}

write_data() {
    printf '%s\n' "$@" >"${DATA}"
    chmod 644 "${DATA}"
}

# --- version argument -------------------------------------------------------

@test "version: exact versions give their minor version" {
    run cpb_version_minor 8.5.14
    assert_success
    assert_output 8.5
    run cpb_version_minor 10.0.0
    assert_output 10.0
}

@test "version: malformed versions are rejected" {
    local v
    for v in '' 8 8.5 8.5. 8.5.14.1 v8.5.14 8.5.14-rc1 8.5.14RC1 08.5.14 8.05.14 \
        8.5.014 ' 8.5.14' '8.5.14 ' $'8.5.14\n' 8..14 8.5.x '8.5.*' 12345.0.0 '٨.5.14'; do
        run cpb_version_minor "${v}"
        assert_failure 1
    done
}

@test "version: validation does not depend on the caller's locale" {
    local loc
    loc="$(native_utf8_locale)"
    [[ -n "${loc}" ]] || skip 'no non-C UTF-8 locale installed'
    LC_ALL="${loc}"
    run cpb_version_minor '٨.5.14'
    assert_failure 1
    run cpb_version_minor '8.5.1４'
    assert_failure 1
    write_data 'él9 8.5'
    run --separate-stderr read_matrix
    assert_failure 8
}

@test "version: build.sh rejects malformed versions as a usage error" {
    local v
    for v in 8.5 8.5.14.1 v8.5.14 8.5.14-rc1 08.5.14 '8.5.14 ' ''; do
        run --separate-stderr "${BUILD_SH}" plan "${v}"
        assert_failure 1
        assert_output ''
        [[ "${stderr}" == *"malformed version '${v}'"* ]]
    done
}

# --- support matrix ----------------------------------------------------------

read_matrix() {
    cpb_matrix_read "${DATA}" support-matrix
    printf '%s\n' "${CPB_MATRIX[@]}"
}

@test "matrix: entries are read in order; comments and blank lines are ignored" {
    write_data '# os php' '' 'el9 8.5' 'el10	8.6' '  # indented comment'
    run read_matrix
    assert_success
    assert_output $'el9 8.5\nel10 8.6'
}

@test "matrix: malformed lines are rejected" {
    local line
    for line in 'el9' 'el9 8.5 extra' 'EL9 8.5' 'el-9 8.5' '9el 8.5' 'el9 8.5.14' \
        'el9 08.5' 'el9 8' 'el9 8.5 # trailing comment' '../x 8.5'; do
        write_data "${line}"
        run --separate-stderr read_matrix
        assert_failure 8
        [[ "${stderr}" == *'support-matrix:1: '* ]]
    done
}

@test "matrix: duplicate entries are rejected" {
    write_data 'el9 8.5' 'el9 8.5'
    run --separate-stderr read_matrix
    assert_failure 8
    [[ "${stderr}" == *"support-matrix:2: duplicate entry 'el9 8.5' (first at line 1)"* ]]
}

@test "matrix: an empty matrix is rejected" {
    write_data '# nothing supported'
    run --separate-stderr read_matrix
    assert_failure 8
    [[ "${stderr}" == *'support-matrix: no supported combinations'* ]]
}

select_os() {
    cpb_matrix_read "${DATA}" support-matrix
    cpb_matrix_select "$@"
    printf '%s\n' "${CPB_TARGET_OS}"
}

@test "matrix: the only OS for a minor version is selected by default" {
    write_data 'el9 8.5' 'el10 8.6'
    run select_os 8.5 ''
    assert_success
    assert_output el9
}

@test "matrix: an explicit OS that supports the minor version is selected" {
    write_data 'el9 8.5' 'el10 8.5'
    run select_os 8.5 el10
    assert_success
    assert_output el10
}

@test "matrix: an unsupported minor version is not resolvable" {
    write_data 'el9 8.5'
    run --separate-stderr select_os 8.4 ''
    assert_failure 7
    [[ "${stderr}" == *'PHP 8.4 is not supported (supported: el9 8.5)'* ]]
}

@test "matrix: an unsupported OS and PHP combination is not resolvable" {
    write_data 'el9 8.5' 'el10 8.6'
    run --separate-stderr select_os 8.5 el10
    assert_failure 7
    [[ "${stderr}" == *"unsupported combination 'el10 8.5' (supported: el9 8.5, el10 8.6)"* ]]
}

@test "matrix: several OS profiles for one minor version need --os" {
    write_data 'el9 8.5' 'el10 8.5'
    run --separate-stderr select_os 8.5 ''
    assert_failure 7
    [[ "${stderr}" == *'several OS profiles support PHP 8.5 (el9, el10): choose one with --os'* ]]
}

@test "matrix: a malformed --os value is a usage error" {
    write_data 'el9 8.5'
    run --separate-stderr select_os 8.5 ../el9
    assert_failure 1
    [[ "${stderr}" == *"malformed OS id '../el9'"* ]]
}

# --- version manifest --------------------------------------------------------

read_manifest() {
    cpb_manifest_read "${DATA}" 8.5.versions 8.5
    local v
    for v in "${CPB_VERSIONS[@]}"; do
        printf '%s %s %s\n' "${v}" "${CPB_VERSION_SHA256[${v}]}" "${CPB_VERSION_URL[${v}]}"
    done
}

@test "manifest: valid entries are read in order" {
    write_data '# version sha256 url' "8.5.13 ${SHA13} ${URL13}" '' "8.5.14  ${SHA14}	${URL14}"
    run read_manifest
    assert_success
    assert_output "8.5.13 ${SHA13} ${URL13}"$'\n'"8.5.14 ${SHA14} ${URL14}"
}

@test "manifest: missing fields are rejected" {
    write_data "8.5.14 ${SHA14}"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *'8.5.versions:1: expected 3 fields (version sha256 url), found 2'* ]]
}

@test "manifest: unexpected fields are rejected" {
    write_data "8.5.14 ${SHA14} ${URL14} extra"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *'expected 3 fields (version sha256 url), found 4'* ]]
}

@test "manifest: malformed versions are rejected" {
    write_data "8.5.014 ${SHA14} ${URL14}"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *"8.5.versions:1: malformed version '8.5.014'"* ]]
}

@test "manifest: a version of another minor version is a conflicting declaration" {
    write_data "8.4.14 ${SHA14} https://example.org/distributions/php-8.4.14.tar.xz"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *"8.5.versions:1: version 8.4.14 does not belong to PHP 8.5"* ]]
}

@test "manifest: malformed sha256 digests are rejected" {
    local sha
    for sha in "${SHA14:1}" "${SHA14}0" "${SHA14^^}" "g${SHA14:1}" "sha256:${SHA14}"; do
        write_data "8.5.14 ${sha} ${URL14}"
        run --separate-stderr read_manifest
        assert_failure 8
        [[ "${stderr}" == *"8.5.versions:1: malformed sha256"* ]]
    done
}

@test "manifest: placeholder digests are rejected" {
    local sha d
    for d in 0 f a; do
        printf -v sha '%064d' 0
        sha="${sha//0/${d}}"
        write_data "8.5.14 ${sha} ${URL14}"
        run --separate-stderr read_manifest
        assert_failure 8
        [[ "${stderr}" == *'8.5.versions:1: placeholder sha256'* ]]
    done
}

@test "manifest: non-HTTPS and malformed source URLs are rejected" {
    local url
    for url in http://example.org/php-8.5.14.tar.xz ftp://example.org/php-8.5.14.tar.xz \
        //example.org/php-8.5.14.tar.xz example.org/php-8.5.14.tar.xz \
        'https://user@example.org/php-8.5.14.tar.xz' 'https://example.org/php-8.5.14.tar.xz?x=1' \
        'https://example.org/php-8.5.14.tar.xz#f' 'https:///php-8.5.14.tar.xz' \
        'https://example.org/a/../php-8.5.14.tar.xz' HTTPS://example.org/php-8.5.14.tar.xz; do
        write_data "8.5.14 ${SHA14} ${url}"
        run --separate-stderr read_manifest
        assert_failure 8
        [[ "${stderr}" == *"8.5.versions:1: source URL must be a plain https:// URL"* ]]
    done
}

@test "manifest: an archive name that does not match the version is a conflict" {
    local url
    for url in "${URL13}" https://example.org/php-8.5.14.zip https://example.org/php-8.5.14.tar.xz/ \
        https://example.org/distributions/; do
        write_data "8.5.14 ${SHA14} ${url}"
        run --separate-stderr read_manifest
        assert_failure 8
        [[ "${stderr}" == *"8.5.versions:1: archive name does not match version 8.5.14"* ]]
    done
}

@test "manifest: duplicate versions are rejected even when identical" {
    write_data "8.5.14 ${SHA14} ${URL14}" "8.5.14 ${SHA14} ${URL14}"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *"8.5.versions:2: duplicate version 8.5.14 (first at line 1)"* ]]
}

@test "manifest: one digest for two versions is a conflict" {
    write_data "8.5.13 ${SHA14} ${URL13}" "8.5.14 ${SHA14} ${URL14}"
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *"8.5.versions:2: sha256 already declared for 8.5.13"* ]]
}

@test "manifest: an empty manifest is rejected" {
    write_data '# no releases'
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *'8.5.versions: no versions'* ]]
}

@test "manifest: carriage returns are rejected" {
    write_data "8.5.14 ${SHA14} ${URL14}"$'\r'
    run --separate-stderr read_manifest
    assert_failure 8
    [[ "${stderr}" == *'8.5.versions:1: carriage return'* ]]
}

find_version() {
    cpb_manifest_read "${DATA}" 8.5.versions 8.5
    cpb_manifest_find "$1"
    printf '%s %s\n' "${CPB_SOURCE_SHA256}" "${CPB_SOURCE_URL}"
}

@test "manifest: an exact version is resolved to its digest and URL" {
    write_data "8.5.13 ${SHA13} ${URL13}" "8.5.14 ${SHA14} ${URL14}"
    run find_version 8.5.13
    assert_success
    assert_output "${SHA13} ${URL13}"
}

@test "manifest: an unknown patch version is not resolvable, and no newer release is chosen" {
    write_data "8.5.13 ${SHA13} ${URL13}" "8.5.14 ${SHA14} ${URL14}"
    local v
    for v in 8.5.12 8.5.15; do
        run --separate-stderr find_version "${v}"
        assert_failure 7
        assert_output ''
        [[ "${stderr}" == *"unknown PHP version ${v} (known for 8.5: 8.5.13 8.5.14)"* ]]
    done
}
