#!/usr/bin/env bats
# "build.sh plan": output contract, determinism and side-effect freedom.
# Uses the basic fixture profiles through the test-only --profile-dir switch;
# tests/unit/profiles-el9.bats covers the real profiles and the golden file.
# policy-file-allow: CPB010 names of failing stub commands for the side-effect tests

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    copy_profiles
}

# section <title>: print the lines of one plan section from $output.
section() {
    awk -v title="$1" '$0 == title {on = 1; next} on && /^$/ {exit} on {print}' <<<"${output}"
}

# --- output contract -------------------------------------------------------------

@test "plan: a valid plan goes to stdout, nothing to stderr, exit 0" {
    run_fixture_plan 8.5.14
    assert_success
    [[ -z "${stderr}" ]]
    assert_line 'PHP-FPM build plan'
}

@test "plan: status separates a valid plan from an execution-ready one" {
    run_fixture_plan 8.5.14
    assert_success
    run section Status
    assert_line '  plan:                valid'
    assert_line '  complete:            no, 4 blocking items (see "Blocking items")'
    assert_line '  host prerequisites:  not verified by plan (the check command verifies them, roadmap P04)'
    assert_line '  execution-ready:     no'
}

@test "plan: a complete plan is still not declared execution-ready" {
    sed -i '/c-client/d; /"FX-1|/d' "${PROFILES}/os/el9.sh"
    sed -i '/"imap|/d; /"memcache|/d' "${PROFILES}/php/8.5.sh"
    sed -i '/^    "mail|/d; s/|apcu,memcache|/|apcu|/' "${PROFILES}/requirements/el9-8.5.sh"
    run_fixture_plan 8.5.14
    assert_success
    run section Status
    assert_line '  complete:            yes'
    assert_line '  execution-ready:     not determined by plan (requires the check command, roadmap P04)'
    refute_output --partial 'execution-ready:     yes'
}

@test "plan: target, profiles and source archive" {
    run_fixture_plan 8.5.14
    assert_success
    assert_line '  os:                  el9 (Fixture Linux 9)'
    assert_line '  architecture:        x86_64'
    assert_line '  php version:         8.5.14'
    assert_line '  thread safety:       nts'
    assert_line '  profile source:      test override (--profile-dir)'
    assert_line '  os profile:          <profile-dir>/os/el9.sh'
    assert_line '  php profile:         <profile-dir>/php/8.5.sh'
    assert_line '  version manifest:    <profile-dir>/php/8.5.versions'
    assert_line '  url:                 https://example.org/distributions/php-8.5.14.tar.xz'
    assert_line '  sha256:              45cfff3c339db19426abc6f7e87a5a1b3993e28e1b3b5fa41d20541c6bd5e75e'
    assert_line '  verified by plan:    no (the fetch phase verifies the digest before extraction, roadmap P05)'
}

@test "plan: installation, service and configuration paths" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Installation (CWP contract)'
    assert_line '  prefix:              /opt/alt/php-fpm85/usr'
    assert_line '  cli binary:          /opt/alt/php-fpm85/usr/bin/php'
    assert_line '  fpm binary:          /opt/alt/php-fpm85/usr/sbin/php-fpm'
    assert_line '  php.ini directory:   /opt/alt/php-fpm85/usr/php'
    assert_line '  ini scan directory:  /opt/alt/php-fpm85/usr/php/php.d'
    assert_line '  fpm configuration:   /opt/alt/php-fpm85/usr/etc/php-fpm.conf'
    assert_line '  pool directory:      /opt/alt/php-fpm85/usr/etc/php-fpm.d'
    assert_line '  user pools:          /opt/alt/php-fpm85/usr/etc/php-fpm.d/users (CWP-owned, never written)'
    assert_line '  socket directory:    /opt/alt/php-fpm85/usr/var/sockets'
    assert_line '  service:             php-fpm85'
    assert_line '  unit file:           /usr/lib/systemd/system/php-fpm85.service'
}

@test "plan: repositories and their policy" {
    run_fixture_plan 8.5.14
    assert_success
    run section Repositories
    assert_output "$(printf '%s\n' \
        '  baseos         distribution  fixture base repository' \
        '  appstream      distribution  fixture application stream' \
        '  epel           approved      fixture approved extra repository' \
        '  approved repositories are verified, never enabled, by the builder (Q-03)')"
}

@test "plan: build packages are grouped, classified and marked with their evidence" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Build packages'
    assert_output "$(printf '%s\n' \
        '  build-tool' \
        '    autoconf                    appstream  need: upstream  V1: absent' \
        '    gcc                         appstream  need: upstream  V1: installed' \
        '    make                        baseos     need: upstream  V1: installed' \
        '  devel-header' \
        '    libsodium-devel             epel       need: upstream  V1: not observed' \
        '    openssl-devel               appstream  need: upstream  V1: not observed' \
        '    zlib-devel                  baseos     need: upstream  V1: not observed' \
        '  private-decision' \
        '    c-client-devel              -          need: dep-map   V1: not observed' \
        '  repository assignments: assumed (none observed)')"
}

@test "plan: packages that are not needed are listed with the reason" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Declared but not needed'
    assert_line '  libmemcached-devel: extension memcached is optional and not selected'
    assert_line '  libtidy-devel: configure option --with-tidy is not used'
}

@test "plan: V1 observations are point-in-time evidence, never proof of need" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'V1 observations'
    assert_output "$(printf '%s\n' \
        '  source:                   fixture observation, point in time' \
        '  installed, needed:        gcc make' \
        '  installed, not needed:    automake' \
        '  absent, needed:           autoconf' \
        '  absent, not needed:       bison' \
        '  an observation is not a verified prerequisite; the check command re-checks every package')"
}

@test "plan: the runtime dependency strategy is visible" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Runtime dependency strategy'
    assert_line '  order:  1 distribution RPM, 2 approved-repository RPM, 3 locally built versioned RPM, 4 isolated private library'
    assert_line '  private runtime libraries planned: none (1 pending decision)'
    assert_line '  openssl-libs          distribution-rpm   baseos     from openssl-devel      system OpenSSL'
    assert_line '  libsodium             approved-repo-rpm  epel       from libsodium-devel'
    assert_line '  c-client              pending            -          from c-client-devel     source undecided (FX-1)'
    assert_line '  bundled with PHP:    pcre2 (bundled with php-src, JIT enabled)'
}

@test "plan: workspace, staging and state locations are planned, not created" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Locations (planned; plan creates nothing)'
    assert_line '  builder state:       /var/lib/cwp-php-builder'
    assert_line '  source cache:        /var/lib/cwp-php-builder/cache/45cfff3c339db19426abc6f7e87a5a1b3993e28e1b3b5fa41d20541c6bd5e75e'
    assert_line '  workspace:           /var/lib/cwp-php-builder/work/<run-id>'
    assert_line '  staging root:        /var/lib/cwp-php-builder/work/<run-id>/stage'
    assert_line '  candidate:           /opt/alt/php-fpm85/usr.new-<build-id>'
    assert_line '  previous:            /opt/alt/php-fpm85/usr.prev-<operation-id>'
    assert_line '  failed candidates:   /opt/alt/php-fpm85/usr.failed-<operation-id>'
    assert_line '  build artifacts:     /var/lib/cwp-php-builder/builds/<build-id>'
    assert_line '  operation journal:   /var/lib/cwp-php-builder/journal/<operation-id>'
    assert_line '  manifests:           /var/lib/cwp-php-builder/manifests/php-fpm85'
}

@test "plan: storage is planned per filesystem without inspecting this host" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Locations (planned; plan creates nothing)'
    assert_line '  workspace choice:    default above, or an explicitly configured alternative validated by check (P04)'
    assert_line '  filesystems:         inspected by check (P04) at the nearest existing parent of a missing path, never assumed: mount identity, type, free space and inodes, read-only, noexec, quotas, SELinux, parent ownership and permissions, symlink safety'
    assert_line '  storage:             peak need computed per filesystem by check (P04), shared mounts counted once'
    assert_line '  activation:          candidate and previous trees stay on the filesystem of the live prefix; rename only, never a cross-filesystem copy'
    refute_output --partial 'xfs'
    refute_output --partial 'workspace decision'
}

@test "plan: configure arguments are numbered, one element per line, in order" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Configure arguments (9, one array element each, in order)'
    assert_output "$(printf '%s\n' \
        '   1  --prefix=/opt/alt/php-fpm85/usr' \
        '   2  --with-config-file-path=/opt/alt/php-fpm85/usr/php' \
        '   3  --with-config-file-scan-dir=/opt/alt/php-fpm85/usr/php/php.d' \
        '   4  --with-libdir=lib64' \
        '   5  --enable-fpm' \
        '   6  --with-openssl' \
        '   7  --with-zlib' \
        '   8  --with-sodium' \
        '   9  --enable-mbstring')"
}

@test "plan: the extension plan separates build kinds and requirements" {
    run_fixture_plan 8.5.14
    assert_success
    run section Extensions
    assert_output "$(printf '%s\n' \
        '  built in:            opcache' \
        '  bundled (3, enabled by configure):' \
        '    openssl     --with-openssl' \
        '    sodium      --with-sodium' \
        '    mbstring    --enable-mbstring' \
        '  separately compiled:' \
        '    apcu        pecl  required     5.1.28   pin: sha256:e8f63f0fb2d0' \
        '    memcache    pecl  required     8.2      pin: pending  open: FX-3' \
        '    imap        git   conditional  1.1.2    pin: pending  open: FX-1' \
        '  optional, not selected:' \
        '    memcached   pecl')"
}

@test "plan: build and verification phases are listed with their roadmap prompt" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Build phases'
    assert_line --index 0 '   1  resolve         profiles, version and dependencies (this command)  P03'
    assert_line --regexp '^  13  artifact +manifest, artifact and configuration identity +P10$'
    assert_line --regexp '^  14  cleanup +'
    run_fixture_plan 8.5.14
    run section 'Activation phases (activate <build-id>, journaled, separate from the build)'
    assert_success
    assert_line --index 0 --regexp '^   1  lock_journal +'
    assert_line --regexp '^   5  drain +.*bounded timeout'
    assert_line --regexp '^   7  swap +'
    assert_line --regexp '^  12  report +'
    run_fixture_plan 8.5.14
    run section 'Activation phases (activate <build-id>, journaled, separate from the build)'
    assert_line --regexp "^   4  suspend +workers, scheduled jobs, the target's Monit check +P11B$"
    assert_line --regexp '^  10  resume +restore workers, jobs, recorded Monit state +P11B$'
    assert_line --regexp '^  11  integrate +csf.pignore and Monit only on explicit opt-in +P11C$'
    run_fixture_plan 8.5.14
    run section 'Verification phases'
    assert_line --partial 'stage_verify'
    assert_line --partial 'candidate_test'
    assert_line --partial 'live_verify'
}

@test "plan: blockers, pending decisions and observations are listed" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Blocking items'
    assert_output "$(printf '%s\n' \
        '  FX-1                    fixture: c-client source undecided' \
        '  package:c-client-devel  private-decision package has no approved source' \
        '  pin:memcache            source pin missing for memcache 8.2' \
        '  pin:imap                source pin missing for imap 1.1.2')"
    run_fixture_plan 8.5.14
    run section 'Pending decisions (a documented default applies)'
    assert_output '  FX-3                    fixture: memcache compatibility decided by a build'
    run_fixture_plan 8.5.14
    run section 'Outstanding observations'
    assert_output '  FX-2                    fixture: repositories not observed'
}

@test "plan: never claims that a prerequisite is satisfied" {
    run_fixture_plan 8.5.14
    assert_success
    refute_output --regexp 'verified:[[:space:]]+yes'
    refute_output --partial 'satisfied'
    refute_output --partial 'execution-ready:     yes'
}

# --- exit codes through the CLI ----------------------------------------------------

@test "plan: an unsupported minor version exits 7 with nothing on stdout" {
    run_fixture_plan 8.4.30
    assert_failure 7
    assert_output ''
    [[ "${stderr}" == *'PHP 8.4 is not supported'* ]]
}

@test "plan: an unknown patch version exits 7" {
    run_fixture_plan 8.5.12
    assert_failure 7
    assert_output ''
    [[ "${stderr}" == *'unknown PHP version 8.5.12'* ]]
}

@test "plan: an unsupported --os exits 7" {
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${PROFILES}" --os el10 plan 8.5.14
    assert_failure 7
    assert_output ''
}

@test "plan: invalid profile data exits 8 with nothing on stdout" {
    sed -i 's/^OS_LIBDIR=lib64$/OS_LIBDIR=lib32/' "${PROFILES}/os/el9.sh"
    run_fixture_plan 8.5.14
    assert_failure 8
    assert_output ''
    [[ "${stderr}" == *'<profile-dir>/os/el9.sh: invalid OS_LIBDIR'* ]]
}

@test "plan: a missing profile directory exits 8" {
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${BATS_TEST_TMPDIR}/none" plan 8.5.14
    assert_failure 8
    [[ "${stderr}" == *'profile directory not found'* ]]
}

@test "plan: a world-writable profile directory exits 8" {
    chmod o+w "${PROFILES}"
    run_fixture_plan 8.5.14
    assert_failure 8
    [[ "${stderr}" == *'<profile-dir>: must not be writable by other users'* ]]
}

@test "plan: a relative --profile-dir is taken from the working directory" {
    cd "${BATS_TEST_TMPDIR}"
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir profiles plan 8.5.14
    assert_success
    assert_line '  os profile:          <profile-dir>/os/el9.sh'
}

# --- determinism -------------------------------------------------------------------

@test "plan: repeated invocations are byte-identical" {
    run_fixture_plan 8.5.14
    local first="${output}"
    run_fixture_plan 8.5.14
    assert_success
    assert_equal "${output}" "${first}"
}

@test "plan: output does not depend on the working directory" {
    run_fixture_plan 8.5.14
    local first="${output}"
    local dir
    for dir in / "${BATS_TEST_TMPDIR}" "${CPB_REPO_ROOT}/lib"; do
        cd "${dir}"
        run_fixture_plan 8.5.14
        assert_success
        assert_equal "${output}" "${first}"
    done
}

@test "plan: output does not depend on locale, time zone or umask" {
    run_fixture_plan 8.5.14
    local first="${output}" loc
    loc="$(native_utf8_locale)"
    LC_ALL="${loc:-C.UTF-8}" LANG="${loc:-C.UTF-8}" TZ=Pacific/Kiritimati run_fixture_plan 8.5.14
    assert_success
    assert_equal "${output}" "${first}"
    (
        umask 077
        run_fixture_plan 8.5.14
        assert_equal "${output}" "${first}"
    )
}

@test "plan: output is printable ASCII without trailing whitespace" {
    run_fixture_plan 8.5.14
    assert_success
    run env LC_ALL=C grep -n -e '[^[:print:]]' -e '[[:space:]]$' <<<"${output}"
    assert_failure 1
    assert_output ''
}

@test "plan: output contains no host-specific paths" {
    run_fixture_plan 8.5.14
    assert_success
    refute_output --partial "${CPB_REPO_ROOT}"
    refute_output --partial "${BATS_TEST_TMPDIR}"
    refute_output --partial "${HOME}"
}

# --- side effects ------------------------------------------------------------------

# make_stubs: a directory of commands that record their use and fail.
make_stubs() {
    STUBS="${BATS_TEST_TMPDIR}/stubs"
    MARKER="${BATS_TEST_TMPDIR}/stub-calls"
    mkdir -p "${STUBS}"
    local cmd
    for cmd in dnf yum rpm microdnf systemctl service gcc cc c++ g++ clang make cmake \
        autoconf phpize php php-fpm curl wget git tar xz gzip sudo su ldconfig mount \
        install cp mv rm mkdir touch chmod chown ln flock useradd; do
        printf '#!/bin/sh\necho "%s $*" >>"%s"\nexit 97\n' "${cmd}" "${MARKER}" >"${STUBS}/${cmd}"
        chmod 755 "${STUBS}/${cmd}"
    done
}

# run_with_stubs <plan arguments...>: the stubs come first on the PATH of
# build.sh only; Bats itself keeps the normal PATH.
run_with_stubs() {
    run --separate-stderr env PATH="${STUBS}:${PATH}" CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${BUILD_SH}" --profile-dir "${PROFILES}" plan "$@"
}

@test "side effects: no package manager, service, compiler, download or file tool is run" {
    run_fixture_plan 8.5.14
    local first="${output}"
    make_stubs
    run_with_stubs 8.5.14
    assert_success
    assert_equal "${output}" "${first}"
    [[ ! -e "${MARKER}" ]] || {
        cat "${MARKER}" >&2
        false
    }
}

@test "side effects: rejected input runs none of them either" {
    make_stubs
    local args
    for args in '8.4.1' '8.5.12' '8.5' '--os el10 8.5.14'; do
        # shellcheck disable=SC2086 # split the argument list on purpose
        run_with_stubs ${args}
        assert_failure
    done
    sed -i 's/^OS_LIBDIR=lib64$/OS_LIBDIR=lib32/' "${PROFILES}/os/el9.sh"
    run_with_stubs 8.5.14
    assert_failure 8
    [[ ! -e "${MARKER}" ]]
}

@test "side effects: plan needs only bash, realpath, sort and stat" {
    run_fixture_plan 8.5.14
    local first="${output}" tool
    local bin="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "${bin}"
    for tool in bash realpath sort stat; do
        ln -s "$(command -v "${tool}")" "${bin}/${tool}"
    done
    run --separate-stderr env -i PATH="${bin}" CPB_TEST_ALLOW_PROFILE_DIR=1 \
        "${bin}/bash" "${BUILD_SH}" --profile-dir "${PROFILES}" plan 8.5.14
    assert_success
    assert_equal "${output}" "${first}"
}

@test "side effects: plan works on a read-only checkout and writes nothing" {
    local copy="${BATS_TEST_TMPDIR}/checkout" home="${BATS_TEST_TMPDIR}/home" tmp="${BATS_TEST_TMPDIR}/tmp"
    mkdir -p "${copy}" "${home}" "${tmp}"
    cp -R "${CPB_REPO_ROOT}/build.sh" "${CPB_REPO_ROOT}/lib" "${copy}/"
    cp -R "${PROFILES}" "${copy}/test-profiles"
    local before after
    chmod -R a-w "${copy}" "${home}" "${tmp}"
    before="$(cd "${copy}" && find . -printf '%p %s %m %T@\n' | LC_ALL=C sort)"
    HOME="${home}" TMPDIR="${tmp}" CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${copy}/build.sh" --profile-dir "${copy}/test-profiles" plan 8.5.14
    after="$(cd "${copy}" && find . -printf '%p %s %m %T@\n' | LC_ALL=C sort)"
    chmod -R u+w "${copy}" "${home}" "${tmp}"
    assert_success
    assert_equal "${after}" "${before}"
    run find "${home}" "${tmp}" -mindepth 1
    assert_success
    assert_output ''
}

@test "side effects: plan runs as an unprivileged user" {
    ((EUID != 0)) || skip 'the test suite runs as root'
    run_fixture_plan 8.5.14
    assert_success
}

@test "plan: the requirements contract is shown with its capabilities" {
    run_fixture_plan 8.5.14
    assert_success
    assert_line '  requirements:        <profile-dir>/requirements/el9-8.5.sh'
    run section 'Requirements contract'
    assert_line '  status:              declared by the profiles; nothing is verified on a host by plan'
    assert_line "$(printf '  %-20s %-12s %s' tls required 'fixture: TLS requirement')"
    assert_line "$(printf '    %-20s%s' 'runtime libraries:' openssl-libs)"
    assert_line "$(printf '  %-20s %-12s %s' mail conditional 'fixture: conditional on FX-1')"
}

@test "plan: integration test backends are listed as harness-only" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Integration test backends (disposable, harness only; never installed by the builder)'
    assert_success
    assert_output "$(printf '  %-20s %-20s %-20s %s' cache memcached memcached 'fixture disposable backend')"
}

@test "plan: confirmed observations have their own section" {
    run_fixture_plan 8.5.14
    run section 'Confirmed observations'
    assert_output '  FX-4                    fixture: confirmed observation'
}

@test "plan: live verification protects the CWP panel PHP" {
    run_fixture_plan 8.5.14
    run section 'Verification phases'
    assert_line '  live_verify     service active, pools, sockets, FastCGI, CLI, mapped OpenSSL of the running FPM master and workers, IMAP over TLS; CWP panel PHP: both panel FPM services not restarted, mapped libraries, hashes and linker configuration unchanged, panel answers (P11A)'
}

@test "plan: the target installation state is classified from evidence, not assumed" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Installation (CWP contract)'
    assert_line '  target state:        classified by check (P04) from evidence, never from directory existence alone'
    assert_line '  state classes:       FRESH_INSTALL CONFIG_ONLY EXISTING_CWP_BUILD EXISTING_CUSTOM_BUILD EXISTING_MANAGED_BUILD PARTIAL_INSTALL INCONSISTENT'
    assert_line '  ownership:           builder-owned only with a valid builder manifest; never inferred from paths'
    assert_line '  first installation:  needs no previous runtime, service, socket or rollback directory; rollback restores the original absence'
    assert_line '  directory creation:  only by an authorized installation phase (P11A), never by plan or check'
    run_fixture_plan 8.5.14
    run section 'Locations (planned; plan creates nothing)'
    assert_line --regexp '^  filesystems: +inspected by check \(P04\) at the nearest existing parent of a missing path, never assumed: '
}

@test "plan: pkg-config and OpenSSL linkage rules exclude private /usr/local trees" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Build environment (planned)'
    assert_line '  pkg-config:          PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR unset; system directories only; the /usr/local trees, including a private OpenSSL, are never searched'
    run_fixture_plan 8.5.14
    run section 'Verification phases'
    assert_line --regexp '^  stage_verify +.*DT_NEEDED, RPATH and RUNPATH of CLI, FPM and every shared extension.*OpenSSL 3 only \(header and runtime major 3, no 1\.1, no mixed majors, nothing from a private OpenSSL\), cURL SSL backend.*PHP PCRE2 proven bundled; a transitive libpcre or libpcre2 of a system library reported with its provider, not rejected'
    run_fixture_plan 8.5.14
    run section 'Verification phases'
    assert_line --regexp '^  live_verify +.*mapped OpenSSL of the running FPM master and workers.*IMAP over TLS'
}

@test "plan: protected vendor packages are listed with their rules" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Protected vendor packages (never installed, replaced or removed; rpm -V and file hashes before and after, updates detected as drift)'
    assert_output '  vendor-libs          fixture-vendor       fixture protected vendor package'
}

@test "plan: native dependencies are checked in four phases with canonical paths" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Build environment (planned)'
    assert_line '  dependency phases:   metadata (pkg-config), compiler header, link input, runtime library; each compared with the expected provider, root and version (P04-P06)'
    assert_line '  provenance:          canonical paths and package ownership, never file names or SONAMEs alone; pkg-config is not trusted alone; fail closed'
    assert_line '  search paths:        compiler and linker built-in search paths are discovered, never assumed cleared by env -i; host-wide configuration is never changed'
}

@test "plan: the approved dependency assurance decisions are stated" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Dependency assurance (approved: D-PCRE-01 to D-PCRE-05)'
    assert_line '  PHP PCRE2:           bundled, JIT required; external PCRE2 selection rejected; a transitive system PCRE2 is classified separately (D-PCRE-01)'
    assert_line '  host state:          vendor and system PCRE2, the linker configuration, vendor symlinks, unrelated headers, vendor libraries and the panel PHP are never modified; vendor repair and build hooks never run (D-PCRE-02)'
    assert_line '  isolation:           sanitized environment plus controlled header, pkg-config, configure, link and runtime resolution; mechanism pending (D-11, P05: verified search paths, provider allowlists or an isolated EL9 build root such as Mock; none mandatory yet) (D-PCRE-03)'
    assert_line '  input integrity:     rpm -V of every selected build input: headers, pkg-config and CMake metadata, symlinks and library files; pre-existing differences kept apart from builder changes; a contaminated input is rejected or replaced by an independently verified isolated alternative; RPMs are never repaired (F-21)'
    assert_line '  four-phase checks:   openssl-libs libsodium c-client (D-PCRE-04)'
    assert_line '  compatibility:       per dependency: provenance and capabilities, not exact patch equality (D-PCRE-04)'
    assert_line '  finding classes:     host inconsistency, unrelated vendor dependency, unexpected candidate dependency, unverified required dependency, confirmed candidate incompatibility (D-PCRE-05)'
    assert_line '  enforcement:         host findings are reported; a candidate is blocked by its own violations or when isolation, provenance or compatibility cannot be established (D-PCRE-05)'
}

@test "plan: pre-operation state and last known good are distinct" {
    run_fixture_plan 8.5.14
    run section 'Locations (planned; plan creates nothing)'
    assert_line '  pre-operation state: recorded before every operation; never promoted to last known good'
    assert_line '  last known good:     a validated, activated build id with its verification evidence; rollback results are verified, incomplete recovery is reported'
}

@test "plan: extensions use the target's own phpize and php-config by absolute path" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Build environment (planned)'
    assert_line '  phpize:              <staging root>/opt/alt/php-fpm85/usr/bin/phpize and php-config of the staged target, by absolute path; never an unqualified or global phpize or php-config'
}

@test "plan: the SELinux mode is detected, never changed, and Enforcing is not claimed untested" {
    run_fixture_plan 8.5.14
    assert_success
    run section 'Locations (planned; plan creates nothing)'
    assert_line '  SELinux:             mode detected by check (P04): Disabled, Permissive or Enforcing; never disabled or weakened; contexts preserved in staging, activation and rollback; Enforcing compatibility untested'
}
