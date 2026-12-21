#!/usr/bin/env bats
# policy-file-allow: ALL this file generates deliberate violation samples
# shellcheck disable=SC2016 # samples are literal shell text on purpose
#
# L1 policy checks (tests/policy/check-policy.sh). Every sample is generated in
# a temporary directory; no fixture with a violation is committed.

load test_helper

setup() {
    make_sandbox
    CHECK="${CPB_REPO_ROOT}/tests/policy/check-policy.sh"
}

# assert_violation <rule> <shell line>
# Writes the line as line 3 of lib/sample.sh and expects exactly that rule.
assert_violation() {
    local rule="$1" line="$2"
    write_file lib/sample.sh '#!/bin/bash' 'set -euo pipefail' "${line}"
    run "${CHECK}" --root "${SANDBOX}" lib/sample.sh
    assert_failure 1
    assert_output --partial "lib/sample.sh:3:${rule}:"
}

# assert_clean <shell line>
assert_clean() {
    local line="$1"
    write_file lib/sample.sh '#!/bin/bash' 'set -euo pipefail' "${line}"
    run "${CHECK}" --root "${SANDBOX}" lib/sample.sh
    assert_success
    assert_output ''
}

@test "clean sample passes with no output" {
    write_file lib/ok.sh '#!/bin/bash' 'set -euo pipefail' \
        'curl --fail --proto =https -o php.tar.xz https://www.php.net/distributions/php-8.5.14.tar.xz' \
        'echo "fcgi://localhost"'
    run "${CHECK}" --root "${SANDBOX}" lib/ok.sh
    assert_success
    assert_output ''
}

@test "CPB001 generated CWP build configuration" {
    assert_violation CPB001 'cat /usr/local/cwp/.conf/php-fpm_conf/php85.conf'
}

@test "CPB002 live CWP hook tree" {
    assert_violation CPB002 'bash /usr/local/cwpsrv/htdocs/resources/conf/el9/php-fpm_selector/pre_run/8.5/imap-setup.sh'
}

@test "CPB002 live CWP /scripts helpers" {
    assert_violation CPB002 'sh /scripts/update_ioncube'
}

@test "CPB003 executing legacy hook material" {
    assert_violation CPB003 'bash hooks/el9/8.5/pre_run/gdavif.sh'
}

@test "CPB003 sourcing a legacy builder" {
    assert_violation CPB003 'source builders/build-php-fpm85-el9.sh'
}

@test "CPB010 ldconfig" {
    assert_violation CPB010 'ldconfig'
}

@test "CPB010 ldconfig with a path" {
    assert_violation CPB010 'make install && /sbin/ldconfig || true'
}

@test "CPB011 writing to /usr/local/lib" {
    assert_violation CPB011 'cp libpcre2-8.so.0 /usr/local/lib/'
}

@test "CPB011 linker configuration" {
    assert_violation CPB011 'echo /opt/x > /etc/ld.so.conf.d/x.conf'
}

@test "CPB012 LD_LIBRARY_PATH" {
    assert_violation CPB012 'export LD_LIBRARY_PATH=/opt/php-build-deps/lib'
}

@test "CPB012 LD_PRELOAD" {
    assert_violation CPB012 'LD_PRELOAD=/usr/lib64/libpcre2-8.so.0 php -v'
}

@test "CPB013 external PCRE" {
    assert_violation CPB013 './configure --prefix=/opt/alt/php-fpm85/usr --with-external-pcre'
}

@test "CPB020 plain HTTP download" {
    assert_violation CPB020 'curl -fsSL http://static.example.org/files/php.tar.gz -o php.tar.gz'
}

@test "CPB021 curl -k" {
    assert_violation CPB021 'curl -k -o x.tgz https://example.org/x.tgz'
}

@test "CPB021 curl --insecure" {
    assert_violation CPB021 'curl --insecure -o x.tgz https://example.org/x.tgz'
}

@test "CPB021 wget --no-check-certificate" {
    assert_violation CPB021 'wget --no-check-certificate https://example.org/x.tgz'
}

@test "CPB022 scheme-less download" {
    assert_violation CPB022 'wget static.example.com/files/php/addons/libavif-0.11.1.zip'
}

@test "CPB023 unpinned PECL download" {
    assert_violation CPB023 'curl -L https://pecl.php.net/get/redis -o redis.tgz'
}

@test "CPB023 unpinned PECL download in quotes" {
    assert_violation CPB023 'curl -L "https://pecl.php.net/get/ssh2" -o ssh2.tgz'
}

@test "CPB030 eval" {
    assert_violation CPB030 'eval "${cmd}"'
}

@test "CPB031 download piped to a shell" {
    assert_violation CPB031 'curl -fsSL https://example.org/install.sh | bash'
}

@test "pinned PECL download is allowed" {
    assert_clean 'curl -fsSL https://pecl.php.net/get/redis-6.3.0.tgz -o redis.tgz'
}

@test "similar but harmless words are allowed" {
    assert_clean 'evaluate_profile; ldconfig_note=0; ls /usr/local/libexec; echo "${LD_FLAGS_NOTE:-}"'
}

@test "full-line comments are ignored" {
    assert_clean '# never run ldconfig or touch /usr/local/lib here'
}

@test "inline allow with a reason suppresses the rule" {
    assert_clean 'ldconfig -p # policy-allow: CPB010 read-only listing for diagnostics'
}

@test "inline allow without a reason is itself a violation" {
    assert_violation CPB000 'ldconfig -p # policy-allow: CPB010'
}

@test "inline allow for a different rule does not suppress" {
    assert_violation CPB010 'ldconfig # policy-allow: CPB020 wrong rule'
}

@test "file-level allow is honoured under tests/" {
    write_file tests/sample.bats '#!/usr/bin/env bats' '# policy-file-allow: CPB010 sample data' 'ldconfig'
    run "${CHECK}" --root "${SANDBOX}" tests/sample.bats
    assert_success
}

@test "file-level allow outside tests/ is a violation" {
    write_file lib/sample.sh '#!/bin/bash' '# policy-file-allow: CPB010 not allowed here' 'ldconfig'
    run "${CHECK}" --root "${SANDBOX}" lib/sample.sh
    assert_failure 1
    assert_output --partial 'lib/sample.sh:2:CPB000:'
    assert_output --partial 'lib/sample.sh:3:CPB010:'
}

@test "several violations are all reported with line numbers" {
    write_file lib/multi.sh '#!/bin/bash' 'ldconfig' 'echo ok' 'curl -k https://example.org/x'
    run "${CHECK}" --root "${SANDBOX}" lib/multi.sh
    assert_failure 1
    assert_output --partial 'lib/multi.sh:2:CPB010:'
    assert_output --partial 'lib/multi.sh:4:CPB021:'
}

@test "default discovery scans project files and skips legacy and docs" {
    write_file hooks/el9/8.5/pre_run/php85.sh '#!/bin/bash' 'ldconfig'
    write_file builders/build-php-fpm85-el9.sh '#!/bin/bash' 'curl http://example.org/x'
    write_file docs/notes.md 'Never run ldconfig.'
    write_file lib/bad.sh '#!/bin/bash' 'ldconfig'
    git -C "${SANDBOX}" add -A
    run "${CHECK}" --root "${SANDBOX}"
    assert_failure 1
    assert_output --partial 'lib/bad.sh:2:CPB010:'
    refute_output --partial 'hooks/'
    refute_output --partial 'builders/'
    refute_output --partial 'docs/'
}

@test "default discovery includes untracked new files" {
    write_file lib/new.sh '#!/bin/bash' 'ldconfig'
    run "${CHECK}" --root "${SANDBOX}"
    assert_failure 1
    assert_output --partial 'lib/new.sh:2:CPB010:'
}

@test "default discovery passes on a clean project" {
    write_file lib/ok.sh '#!/bin/bash' 'echo ok'
    write_file profiles/os/el9.sh 'PACKAGES="gcc make"'
    run "${CHECK}" --root "${SANDBOX}"
    assert_success
}

@test "CPB040 workflow with a push trigger" {
    write_file .github/workflows/ci.yml 'name: ci' 'on:' '  push:' '  workflow_dispatch:' 'jobs: {}'
    run "${CHECK}" --root "${SANDBOX}" .github/workflows/ci.yml
    assert_failure 1
    assert_output --partial '.github/workflows/ci.yml:3:CPB040:'
}

@test "CPB040 workflow with inline trigger list" {
    write_file .github/workflows/ci.yml 'name: ci' 'on: [push, workflow_dispatch]' 'jobs: {}'
    run "${CHECK}" --root "${SANDBOX}" .github/workflows/ci.yml
    assert_failure 1
    assert_output --partial '.github/workflows/ci.yml:2:CPB040:'
}

@test "CPB040 pull_request and schedule triggers" {
    write_file .github/workflows/ci.yml 'on:' '  workflow_dispatch:' '  pull_request:' '  schedule:' "    - cron: '0 0 * * *'" 'jobs: {}'
    run "${CHECK}" --root "${SANDBOX}" .github/workflows/ci.yml
    assert_failure 1
    assert_output --partial 'ci.yml:3:CPB040:'
    assert_output --partial 'ci.yml:4:CPB040:'
}

@test "CPB041 workflow without workflow_dispatch" {
    write_file .github/workflows/ci.yml 'name: ci' 'on:' '  release:' 'jobs: {}'
    run "${CHECK}" --root "${SANDBOX}" .github/workflows/ci.yml
    assert_failure 1
    assert_output --partial 'ci.yml:1:CPB041:'
}

@test "manual-dispatch-only workflow passes" {
    write_file .github/workflows/ci.yml 'name: checks' 'on:' '  workflow_dispatch:' 'jobs:' '  checks:' '    runs-on: ubuntu-latest'
    run "${CHECK}" --root "${SANDBOX}" .github/workflows/ci.yml
    assert_success
}

@test "workflows are part of default discovery" {
    write_file .github/workflows/ci.yml 'on: push' 'jobs: {}'
    run "${CHECK}" --root "${SANDBOX}"
    assert_failure 1
    assert_output --partial 'CPB040'
}

@test "missing file is a usage error" {
    run "${CHECK}" --root "${SANDBOX}" lib/does-not-exist.sh
    assert_failure 2
}

@test "unknown option is a usage error" {
    run "${CHECK}" --bogus
    assert_failure 2
}
