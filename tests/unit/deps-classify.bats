#!/usr/bin/env bats
# policy-file-allow: CPB011 synthetic evidence names the /usr/local library directory
# lib/deps.sh: the four-phase evidence classifier (AC-62, AC-63 model,
# D-PCRE-05) against the permanent fixtures in tests/fixtures/deps. The
# fixtures' own "verdict" keys are the expectations and are ignored by the
# classifier.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/deps.sh
    source "${CPB_REPO_ROOT}/lib/deps.sh"
    FIX="${CPB_REPO_ROOT}/tests/fixtures/deps"
}

expected() { grep -E '^verdict=' "$1" | cut -d= -f2; }

# classify_text <lines...>: classify synthetic evidence
classify_text() {
    printf '%s\n' "$@" >"${BATS_TEST_TMPDIR}/e.evidence"
    cpb_dep_classify "${BATS_TEST_TMPDIR}/e.evidence"
}

@test "classify: contaminated (matrix D) is a violation naming each disagreeing phase" {
    cpb_dep_classify "${FIX}/contaminated/libpcre2-8.evidence"
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/contaminated/libpcre2-8.evidence")" ]]
    local all
    all="$(printf '%s\n' "${DEP_REASONS[@]}")"
    [[ "${all}" == *'header: directory /usr/local/include is not /usr/include'* ]]
    [[ "${all}" == *'header: version A is not B'* ]]
    [[ "${all}" == *'runtime: directory /usr/local/lib is not /usr/lib64'* ]]
    [[ "${all}" == *'runtime: version C is not B'* ]]
    [[ "${all}" == *'runtime: no owning package'* ]]
    [[ "${all}" != *'metadata:'* ]]
    [[ "${all}" != *'link:'* ]]
}

@test "classify: the clean control with a host-only shadow is a host warning" {
    cpb_dep_classify "${FIX}/clean/libpcre2-8.evidence"
    [[ "${DEP_VERDICT}" == host-warning ]]
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/clean/libpcre2-8.evidence")" ]]
}

@test "classify: one SONAME across builds is decided by path and version (matrix E)" {
    cpb_dep_classify "${FIX}/contaminated/libpcre2-8.evidence"
    [[ "${DEP_VERDICT}" == violation ]]
    cpb_dep_classify "${FIX}/clean/libpcre2-8.evidence"
    [[ "${DEP_VERDICT}" != violation ]]
}

@test "classify: PCRE2 without the required JIT is a violation (matrix I)" {
    cpb_dep_classify "${FIX}/no-jit/libpcre2-8.evidence"
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/no-jit/libpcre2-8.evidence")" ]]
    [[ "$(printf '%s\n' "${DEP_REASONS[@]}")" == *'runtime: jit 0 is not 1'* ]]
}

@test "classify: the AVIF build input contamination is a violation although the runtime is intact" {
    cpb_dep_classify "${FIX}/avif/libavif.evidence"
    [[ "${DEP_VERDICT}" == violation ]]
    local all
    all="$(printf '%s\n' "${DEP_REASONS[@]}")"
    [[ "${all}" == *'metadata: version A is not the installed RPM version B'* ]]
    [[ "${all}" == *'header: RPM-owned file modified'* ]]
    [[ "${all}" == *'link: development symlink ABI 15 is not 16'* ]]
    [[ "${all}" != *'runtime:'* ]]
}

@test "classify: several binaries with one SONAME are told apart by owner and digest" {
    cpb_dep_classify "${FIX}/avif/providers.evidence"
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/avif/providers.evidence")" ]]
    local all
    all="$(printf '%s\n' "${DEP_REASONS[@]}")"
    [[ "${all}" == *'b: /opt/php-build-deps/lib64/libavif.so.16.1.1 has no owning package: never a candidate input'* ]]
    [[ "${all}" == *'a: /usr/lib64/libavif.so.16.1.1 owned by libavif'* ]]
}

@test "classify: a transitive system PCRE2 with bundled PHP PCRE2 is reported, not a violation (matrix P)" {
    cpb_dep_classify "${FIX}/transitive/php.evidence"
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/transitive/php.evidence")" ]]
    [[ "$(printf '%s\n' "${DEP_REASONS[@]}")" == *'libpcre2-8.so.0 via libselinux.so.1 from pcre2'* ]]
}

@test "classify: PHP needing libpcre2 is a violation even with a transitive explanation" {
    classify_text php.needed.pcre2=yes php.pcre.bundled=no transitive.library=libpcre2-8.so.0 \
        transitive.via=libselinux.so.1 transitive.owner=pcre2
    [[ "${DEP_VERDICT}" == violation ]]
}

@test "classify: an FPM configuration error is not a PCRE2 failure (matrix Q)" {
    cpb_dep_classify "${FIX}/misclassification/fpm.evidence"
    [[ "${DEP_VERDICT}" == "$(expected "${FIX}/misclassification/fpm.evidence")" ]]
}

@test "classify: a failure with a broken PCRE capability stays a PCRE2 failure" {
    classify_text failure=fpm-config pcre.functional=failed pcre.jit=1
    [[ "${DEP_VERDICT}" == pcre2-failure ]]
}

@test "classify: missing provenance fails closed" {
    classify_text dependency=libx expected.includedir=/usr/include expected.libdir=/usr/lib64 \
        header.path=/usr/include/x.h link.path=/usr/lib64/libx.so.1 link.owner= runtime.path=/usr/lib64/libx.so.1 runtime.owner=libx
    [[ "${DEP_VERDICT}" == fail-closed ]]
    [[ "$(printf '%s\n' "${DEP_REASONS[@]}")" == *'link: provenance unavailable'* ]]
}

@test "classify: an unavailable phase fails closed" {
    classify_text dependency=libx expected.includedir=/usr/include metadata.state=unavailable
    [[ "${DEP_VERDICT}" == fail-closed ]]
}

@test "classify: prefix trap: /usr/local/include is not /usr/include" {
    classify_text dependency=libx expected.includedir=/usr/include header.path=/usr/local/include/x.h
    [[ "${DEP_VERDICT}" == violation ]]
}

@test "classify: a sibling directory with a common prefix is not the expected directory" {
    classify_text dependency=libx expected.libdir=/usr/lib64 link.path=/usr/lib64x/libx.so.1 link.owner=libx
    [[ "${DEP_VERDICT}" == violation ]]
}

@test "classify: phases that need compilation are pending, not passed" {
    classify_text dependency=libx expected.includedir=/usr/include metadata.includedir=/usr/include \
        header.state=pending link.state=pending runtime.state=pending
    [[ "${DEP_VERDICT}" == pending ]]
}

@test "classify: all phases agreeing pass" {
    classify_text dependency=libx expected.includedir=/usr/include expected.libdir=/usr/lib64 expected.version=1 \
        metadata.version=1 metadata.includedir=/usr/include header.path=/usr/include/x.h header.version=1 \
        link.path=/usr/lib64/libx.so.1 link.version=1 link.owner=libx runtime.path=/usr/lib64/libx.so.1 \
        runtime.version=1 runtime.owner=libx
    [[ "${DEP_VERDICT}" == pass ]]
}

@test "classify: unknown evidence keys are rejected as malformed" {
    classify_text dependency=libx header.colour=blue
    [[ "${DEP_VERDICT}" == malformed ]]
}

@test "classify: pre-existing RPM differences are told apart from changes by a run (matrix J)" {
    cpb_rpmv_compare "${FIX}/rpm-verify/modified-symlinks.before" "${FIX}/rpm-verify/modified-symlinks.after"
    [[ "${RPMV_PREEXISTING}" == 3 && "${RPMV_CAUSED}" == 0 && "${RPMV_RESOLVED}" == 0 ]]
    cpb_rpmv_compare "${FIX}/rpm-verify/clean.before" "${FIX}/rpm-verify/modified-symlinks.after"
    [[ "${RPMV_PREEXISTING}" == 0 && "${RPMV_CAUSED}" == 3 ]]
    cpb_rpmv_compare "${FIX}/rpm-verify/modified-symlinks.before" "${FIX}/rpm-verify/clean.before"
    [[ "${RPMV_RESOLVED}" == 3 ]]
}
