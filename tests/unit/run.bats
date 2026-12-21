#!/usr/bin/env bats
# policy-file-allow: CPB003,CPB010,CPB020 samples check that legacy material and violations are handled
# shellcheck disable=SC2016 # samples are literal shell text on purpose
#
# Tests for tests/run.sh, the local L1/L2 entry point. Each test points run.sh
# at a throw-away project in $SANDBOX through CPB_ROOT.

load test_helper

setup() {
    make_sandbox
    RUN="${CPB_REPO_ROOT}/tests/run.sh"
    EMPTY_TOOLS="${BATS_TEST_TMPDIR}/no-tools"
    mkdir -p "${EMPTY_TOOLS}/bin"
}

clean_script() {
    write_file "$1" '#!/bin/bash' 'set -euo pipefail' '' 'main() {' "    printf '%s\\n' \"ok\"" '}' '' 'main "$@"'
}

run_in_sandbox() {
    run env CPB_ROOT="${SANDBOX}" "${RUN}" "$@"
}

@test "--help lists the stages" {
    run "${RUN}" --help
    assert_success
    assert_output --partial 'syntax shellcheck shfmt policy unit'
}

@test "unknown stage is a usage error" {
    run_in_sandbox nonsense
    assert_failure 2
}

@test "missing pinned tool fails fast with a hint" {
    clean_script lib/ok.sh
    run env CPB_ROOT="${SANDBOX}" CPB_TOOLS_DIR="${EMPTY_TOOLS}" "${RUN}" shellcheck
    assert_failure 3
    assert_output --partial 'tests/tools/fetch-tools.sh'
}

@test "syntax and policy stages need no fetched tools" {
    clean_script lib/ok.sh
    run env CPB_ROOT="${SANDBOX}" CPB_TOOLS_DIR="${EMPTY_TOOLS}" "${RUN}" syntax policy
    assert_success
    assert_output --partial 'RESULT: PASS'
}

@test "clean project passes all static stages" {
    clean_script lib/ok.sh
    clean_script build.sh
    run_in_sandbox syntax shellcheck shfmt policy
    assert_success
    assert_output --partial 'PASS shellcheck'
    assert_output --partial 'PASS shfmt'
    assert_output --partial 'RESULT: PASS'
}

@test "syntax error fails the syntax stage" {
    write_file lib/bad.sh '#!/bin/bash' 'if then'
    run_in_sandbox syntax
    assert_failure 1
    assert_output --partial 'FAIL syntax'
    assert_output --partial 'lib/bad.sh'
}

@test "ShellCheck finding fails the shellcheck stage" {
    write_file lib/bad.sh '#!/bin/bash' 'rm -rf $1/tmp'
    run_in_sandbox shellcheck
    assert_failure 1
    assert_output --partial 'SC2086'
    assert_output --partial 'FAIL shellcheck'
}

@test "formatting difference fails the shfmt stage" {
    write_file lib/bad.sh '#!/bin/bash' 'main() {' '  echo two-space' '}'
    run_in_sandbox shfmt
    assert_failure 1
    assert_output --partial 'FAIL shfmt'
}

@test "bats files are format-checked as bats" {
    write_file tests/unit/x.bats '#!/usr/bin/env bats' '' '@test "x" {' '  true' '}'
    run_in_sandbox shfmt
    assert_failure 1
    assert_output --partial 'tests/unit/x.bats'
}

@test "policy violation fails the policy stage" {
    write_file lib/bad.sh '#!/bin/bash' 'ldconfig'
    run_in_sandbox policy
    assert_failure 1
    assert_output --partial 'lib/bad.sh:2:CPB010:'
    assert_output --partial 'FAIL policy'
}

@test "every requested stage runs even after a failure" {
    write_file lib/bad.sh '#!/bin/bash' 'ldconfig' 'if then'
    run_in_sandbox syntax policy
    assert_failure 1
    assert_output --partial 'FAIL syntax'
    assert_output --partial 'FAIL policy'
    assert_output --partial 'RESULT: FAIL'
}

@test "legacy builders and hooks are not gated" {
    clean_script lib/ok.sh
    write_file hooks/el9/8.5/pre_run/php85.sh '#!/bin/bash' 'cd /usr/local/src' '  ldconfig' 'rm -rf $1'
    write_file builders/build-php-fpm85-el9.sh '#!/bin/bash' 'curl http://example.org/x'
    run_in_sandbox syntax shellcheck shfmt policy
    assert_success
}

@test "unit stage runs bats tests of the project" {
    write_file tests/unit/ok.bats '#!/usr/bin/env bats' '' '@test "passes" {' '    true' '}'
    run_in_sandbox unit
    assert_success
    assert_output --partial 'PASS unit'
}

@test "failing bats test fails the unit stage" {
    write_file tests/unit/bad.bats '#!/usr/bin/env bats' '' '@test "fails" {' '    false' '}'
    run_in_sandbox unit
    assert_failure 1
    assert_output --partial 'FAIL unit'
}

@test "unit stage without tests fails" {
    clean_script lib/ok.sh
    run_in_sandbox unit
    assert_failure 1
    assert_output --partial 'no unit tests'
}

@test "legacy report is informational and written to the given file" {
    clean_script lib/ok.sh
    write_file hooks/el9/8.5/pre_run/php85.sh '#!/bin/bash' 'ldconfig' 'rm -rf $1'
    run_in_sandbox --legacy-report "${BATS_TEST_TMPDIR}/legacy.txt"
    assert_success
    run cat "${BATS_TEST_TMPDIR}/legacy.txt"
    assert_output --partial 'informational'
    assert_output --partial 'SC2086'
    assert_output --partial 'CPB010'
    assert_output --partial 'hooks/el9/8.5/pre_run/php85.sh'
}
