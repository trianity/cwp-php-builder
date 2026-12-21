#!/usr/bin/env bats
# The repository profiles: support matrix, profiles/os/el9.sh,
# profiles/php/8.5.sh and profiles/php/8.5.versions, and the reviewed golden
# plan in tests/fixtures/plan/el9-8.5.14.txt.

bats_require_minimum_version 1.5.0

GOLDEN="${BATS_TEST_DIRNAME}/../fixtures/plan/el9-8.5.14.txt"

setup() {
    load test_helper
}

plan_8514() {
    run --separate-stderr "${BUILD_SH}" plan 8.5.14
}

# section <title>: print the lines of one plan section from $output.
section() {
    awk -v title="$1" '$0 == title {on = 1; next} on && /^$/ {exit} on {print}' <<<"${output}"
}

# capability <id>: print one capability block of the requirements contract.
capability() {
    section 'Requirements contract' |
        awk -v id="$1" '$1 == id && /^  [^ ]/ {on = 1; print; next} on && /^    / {print; next} {on = 0}'
}

@test "el9: the plan matches the reviewed golden file exactly" {
    plan_8514
    assert_success
    [[ -z "${stderr}" ]]
    diff -u "${GOLDEN}" - <<<"${output}"
}

@test "el9: the support matrix lists exactly el9 8.5" {
    run grep -vE '^[[:space:]]*(#|$)' "${CPB_REPO_ROOT}/profiles/support-matrix"
    assert_output 'el9 8.5'
}

@test "el9: PHP 8.5.14 resolves to the php.net archive and its published sha256" {
    plan_8514
    assert_success
    assert_line '  url:                 https://www.php.net/distributions/php-8.5.14.tar.xz'
    assert_line '  sha256:              1aa2b57cb65747377cb76c54c21780b6fb5b1906af431f8e2812e5ab3435e17e'
}

@test "el9: the version manifest records provenance for every entry" {
    run grep -c '^# provenance 8.5.14:' "${CPB_REPO_ROOT}/profiles/php/8.5.versions"
    assert_output 1
    run grep -E '^# .*D95C03BC702BE9515344AE3374E44BC9067701A5' "${CPB_REPO_ROOT}/profiles/php/8.5.versions"
    assert_success
}

@test "el9: other versions are not silently resolved" {
    local v
    for v in 8.5.13 8.5.15 8.4.17 8.6.0; do
        run --separate-stderr "${BUILD_SH}" plan "${v}"
        assert_failure 7
        assert_output ''
    done
}

@test "el9: target, prefix and service follow the CWP contract" {
    plan_8514
    assert_line '  os:                  el9 (AlmaLinux 9)'
    assert_line '  architecture:        x86_64'
    assert_line '  thread safety:       nts'
    assert_line '  profile source:      repository'
    assert_line '  prefix:              /opt/alt/php-fpm85/usr'
    assert_line '  service:             php-fpm85'
    assert_line '  unit file:           /usr/lib/systemd/system/php-fpm85.service'
}

@test "el9: required configure options are present" {
    plan_8514
    run section 'Configure arguments (44, one array element each, in order)'
    assert_success
    local opt
    for opt in --prefix=/opt/alt/php-fpm85/usr --with-config-file-path=/opt/alt/php-fpm85/usr/php \
        --with-config-file-scan-dir=/opt/alt/php-fpm85/usr/php/php.d --with-libdir=lib64 \
        --enable-fpm --with-fpm-systemd --with-openssl --with-zlib --with-curl --with-zip \
        --enable-mbstring --enable-intl --enable-gd --with-jpeg --with-webp --with-avif \
        --with-freetype --with-pdo-mysql=mysqlnd --with-mysqli \
        --with-mysql-sock=/var/lib/mysql/mysql.sock --with-sodium --with-password-argon2 \
        --enable-pcntl --enable-posix --enable-sockets --enable-bcmath --enable-soap; do
        assert_line --regexp "^ +[0-9]+  ${opt}\$"
    done
}

@test "el9: prohibited and obsolete configure options are absent" {
    local forbidden='--with-external-pcre' # policy-allow: CPB013 the test asserts its absence
    plan_8514
    run section 'Configure arguments (44, one array element each, in order)'
    local opt
    for opt in "${forbidden}" --without-pcre-jit --enable-opcache --with-imap --with-imap-ssl \
        --with-kerberos --with-pspell --with-zlib-dir --enable-zts --enable-maintainer-zts; do
        refute_line --regexp "^ +[0-9]+  ${opt}(=.*)?\$"
    done
    refute_output --partial '/usr/local'
    refute_output --partial 'opensslso'
}

@test "el9: every configure option exists in the PHP 8.5.14 configure script" {
    # The option list was read from the configure script of the verified
    # 8.5.14 archive. Autoconf accepts --enable-x and --disable-x (and
    # --with-x and --without-x) for every option it declares, whichever form
    # the help text shows.
    local list="${BATS_TEST_DIRNAME}/../fixtures/php-8.5.14-configure-options.txt" name other
    plan_8514
    assert_success
    run section 'Configure arguments (44, one array element each, in order)'
    assert_success
    while read -r _ name; do
        name="${name%%=*}"
        [[ "${name}" == --prefix ]] && continue # standard autoconf option
        case "${name}" in
        --enable-*) other="--disable-${name#--enable-}" ;;
        --disable-*) other="--enable-${name#--disable-}" ;;
        --with-*) other="--without-${name#--with-}" ;;
        --without-*) other="--with-${name#--without-}" ;;
        esac
        grep -qxF -e "${name}" -e "${other}" "${list}" ||
            fail "${name} is not an option of the PHP 8.5.14 configure script"
    done <<<"${output}"
}

@test "el9: extensions keep the required set; memcache stays required and distinct from memcached" {
    plan_8514
    run section Extensions
    assert_line '  built in:            opcache'
    assert_line '    imap        git   required     1.1.2    pin: pending  open: Q-02, D-1'
    assert_line '    redis       pecl  required     6.3.0    pin: pending'
    assert_line '    imagick     pecl  required     3.8.1    pin: pending'
    assert_line '    apcu        pecl  required     5.1.28   pin: pending'
    assert_line '    memcache    pecl  required     8.2      pin: pending  open: Q-01, D-2'
    assert_line '    pspell      pecl  conditional  1.0.1    pin: pending  open: Q-07'
    assert_line '    memcached   pecl'
}

@test "el9: V1 observations are recorded as observed, not as requirements" {
    plan_8514
    run section 'V1 observations'
    assert_line '  installed, needed:        gcc gcc-c++ make autoconf pkgconf-pkg-config libxml2-devel libcurl-devel libc-client libpq'
    assert_line '  installed, not needed:    automake'
    assert_line '  absent, needed:           sqlite-devel openssl-devel oniguruma-devel libicu-devel libzip-devel libsodium-devel libavif-devel uw-imap-devel ImageMagick-devel aspell-devel systemd-devel libpq-devel libargon2-devel libtidy-devel'
    assert_line '  absent, not needed:       libtool bison re2c cmake postgresql-server'
}

@test "el9: PCRE2 is bundled, and no private runtime library is planned" {
    plan_8514
    run section 'Runtime dependency strategy'
    assert_line '  bundled with PHP:    pcre2 (bundled with php-src 8.5.14, JIT enabled; no system or private PCRE2)'
    assert_line '  private runtime libraries planned: none (1 pending decision)'
    assert_line --regexp '^  libzip +distribution-rpm +appstream '
    assert_line --regexp '^  libc-client +pending +- +from uw-imap-devel '
    refute_output --partial '/opt/php-build-deps'
}

@test "el9: unresolved decisions are visible and block completeness" {
    plan_8514
    assert_line '  complete:            no, 7 blocking items (see "Blocking items")'
    assert_line '  execution-ready:     no'
    local id
    for id in package:uw-imap-devel pin:imap pin:redis pin:imagick pin:apcu pin:memcache pin:pspell; do
        assert_line --regexp "^  ${id} +"
    done
    for id in D-1 Q-01 Q-02 Q-03 Q-07 Q-09 Q-10 D-2 D-4 D-6 D-8 D-10 O-01 O-05 O-06 O-07 O-10 O-12 O-20; do
        assert_line --regexp "^  ${id} +"
    done
}

@test "el9: no implicit CWP prerequisite appears in the plan" {
    plan_8514
    assert_success
    # Confirmed observations may describe the CWP panel; nothing else may
    # depend on CWP trees or services.
    run awk '/^Confirmed observations$/ {skip = 1; next} skip && /^$/ {skip = 0; next} !skip {print}' <<<"${output}"
    refute_output --partial '/usr/local/cwp'
    refute_output --partial 'cwpsrv'
    refute_output --partial 'php-fpm_conf'
    refute_output --partial 'centos-webpanel'
    refute_output --partial 'cdn-cwp'
}
@test "el9: the plan works without network access" {
    # unshare -rn: a new user and network namespace without any network. The
    # caller is mapped to root there, so --profile-dir would be refused; the
    # repository profiles are used instead.
    unshare -rn true 2>/dev/null || skip 'unprivileged network namespaces are not available'
    run --separate-stderr "${BUILD_SH}" plan 8.5.14
    assert_success
    local outside="${output}"
    run --separate-stderr unshare -rn "${BUILD_SH}" plan 8.5.14
    assert_success
    assert_equal "${output}" "${outside}"
}

# --- PostgreSQL (operator requirement, Prompt 03A) and MySQL ------------------------

# copy_real_profiles: copy the repository profiles to $PROFILES for a
# negative test; the checkout itself is never modified.
copy_real_profiles() {
    PROFILES="${BATS_TEST_TMPDIR}/real-profiles"
    rm -rf "${PROFILES}"
    cp -R "${CPB_REPO_ROOT}/profiles" "${PROFILES}"
    chmod -R o-w "${PROFILES}"
}

# expect_real_profile_error <message fragment>: the modified copy is rejected
# with exit 8 before any plan output.
expect_real_profile_error() {
    run_fixture_plan 8.5.14
    assert_failure 8
    assert_output ''
    [[ "${stderr}" == *"$1"* ]] || fail "expected stderr to contain: $1"$'\n'"stderr: ${stderr}"
}

@test "el9: pgsql and pdo_pgsql are required, bundled and mandatory" {
    plan_8514
    assert_success
    run section Extensions
    assert_line '    pgsql       --with-pgsql'
    assert_line '    pdo_pgsql   --with-pdo-pgsql'
    refute_line --regexp '^    (pgsql|pdo_pgsql) +pecl'
    plan_8514
    run capability postgresql
    assert_output "$(printf '%s\n' \
        "$(printf '  %-20s %-12s %s' postgresql required 'operator decision (P03A): PostgreSQL for a planned Laravel application; AC-38, AC-39')" \
        "$(printf '    %-20s%s' extensions: 'pgsql pdo_pgsql')" \
        "$(printf '    %-20s%s' configure: '--with-pgsql --with-pdo-pgsql')" \
        "$(printf '    %-20s%s' 'build packages:' libpq-devel)" \
        "$(printf '    %-20s%s' 'runtime libraries:' libpq)")"
}

@test "el9: both PostgreSQL configure arguments are present exactly once" {
    plan_8514
    run section 'Configure arguments (44, one array element each, in order)'
    assert_success
    [[ "$(grep -cE '^ +[0-9]+  --with-pgsql$' <<<"${output}")" == 1 ]]
    [[ "$(grep -cE '^ +[0-9]+  --with-pdo-pgsql$' <<<"${output}")" == 1 ]]
    refute_output --regexp '--with-(pdo-)?pgsql='
}

@test "el9: the PostgreSQL client library is represented, without a server or external repository" {
    plan_8514
    run section 'Build packages'
    assert_line --regexp '^    libpq-devel +appstream +need: upstream +V1: absent$'
    # V1 confirmed availability from AppStream (not installation), so only
    # the repository assignment of libpq-devel is observed.
    plan_8514
    run section 'Runtime dependency strategy'
    assert_line --regexp '^  libpq +distribution-rpm +appstream +from libpq-devel +client library only.*V1: installed'
    plan_8514
    # The server is never a build package or runtime dependency; it appears
    # only as a harness-only test backend and as observed absent.
    run section 'Build packages'
    refute_output --partial 'postgresql-server'
    plan_8514
    run section 'Runtime dependency strategy'
    refute_output --partial 'postgresql'
    plan_8514
    run section 'Integration test backends (disposable, harness only; never installed by the builder)'
    assert_output --partial 'postgresql-server'
    plan_8514
    refute_output --partial 'pgdg'
    refute_output --partial 'initdb'
    assert_line --regexp '^  O-19 +'
    assert_line --regexp '^  D-9 +'
}

@test "el9: MySQL support is unchanged" {
    plan_8514
    run section 'Configure arguments (44, one array element each, in order)'
    assert_line '  38  --with-mysqli'
    assert_line '  39  --with-pdo-mysql=mysqlnd'
    assert_line '  40  --with-mysql-sock=/var/lib/mysql/mysql.sock'
    plan_8514
    run section Extensions
    assert_line '    mysqli      --with-mysqli'
    assert_line '    pdo_mysql   --with-pdo-mysql'
    plan_8514
    run capability mysql
    assert_line --index 0 --regexp '^  mysql +required +AC-24; kept unchanged \(P03A\)$'
    assert_line "$(printf '    %-20s%s' extensions: 'mysqli pdo_mysql')"
    assert_line "$(printf '    %-20s%s' configure: '--with-mysqli --with-pdo-mysql=mysqlnd --with-mysql-sock=/var/lib/mysql/mysql.sock')"
}

@test "el9: missing PostgreSQL or MySQL configuration is rejected" {
    local contract='<profile-dir>/requirements/el9-8.5.sh: capability'
    copy_real_profiles
    sed -i '/^    --with-pgsql$/d' "${PROFILES}/php/8.5.sh"
    expect_real_profile_error 'bundled extension pgsql needs configure option --with-pgsql'

    copy_real_profiles
    sed -i '/^    "pgsql|bundled|/d' "${PROFILES}/php/8.5.sh"
    expect_real_profile_error "${contract} postgresql requires extension pgsql, which <profile-dir>/php/8.5.sh does not declare"

    copy_real_profiles
    sed -i 's/^    "pdo_pgsql|bundled|required|/    "pdo_pgsql|bundled|optional|/' "${PROFILES}/php/8.5.sh"
    expect_real_profile_error "${contract} postgresql requires extension pdo_pgsql as required, not optional"

    copy_real_profiles
    sed -i 's/^    --with-pdo-pgsql$/    --with-pdo-pgsql\n    --with-pdo-pgsql/' "${PROFILES}/php/8.5.sh"
    expect_real_profile_error 'conflicting configure options --with-pdo-pgsql and --with-pdo-pgsql'

    copy_real_profiles
    sed -i '/^    "mysqli|bundled|/d' "${PROFILES}/php/8.5.sh"
    expect_real_profile_error "${contract} mysql requires extension mysqli"
}

@test "el9: complete removal of pdo_pgsql from the PHP profile is rejected (review finding 2)" {
    copy_real_profiles
    sed -i '/pdo_pgsql/d; /^    --with-pdo-pgsql$/d' "${PROFILES}/php/8.5.sh"
    run grep -c 'pdo.pgsql' "${PROFILES}/php/8.5.sh"
    assert_output 0
    expect_real_profile_error '<profile-dir>/requirements/el9-8.5.sh: capability postgresql requires extension pdo_pgsql, which <profile-dir>/php/8.5.sh does not declare'
}

@test "el9: removing libpq-devel and libpq is rejected (review finding 1)" {
    copy_real_profiles
    sed -i '/^    "libpq-devel|/d; /^    "libpq|/d' "${PROFILES}/os/el9.sh"
    run grep -c '"libpq' "${PROFILES}/os/el9.sh"
    assert_output 0
    expect_real_profile_error '<profile-dir>/requirements/el9-8.5.sh: capability postgresql requires package libpq-devel, which <profile-dir>/os/el9.sh does not declare'
}

@test "el9: removing only the libpq runtime library is rejected (review finding 1)" {
    copy_real_profiles
    sed -i '/^    "libpq|/d' "${PROFILES}/os/el9.sh"
    expect_real_profile_error '<profile-dir>/requirements/el9-8.5.sh: capability postgresql requires runtime library libpq, which <profile-dir>/os/el9.sh does not declare'
}

@test "el9: the requirements contract lists the approved capabilities" {
    plan_8514
    assert_success
    assert_line '  requirements:        profiles/requirements/el9-8.5.sh'
    run awk '/^  [a-z]/ && $1 !~ /:$/ {print $1, $2}' <<<"$(section 'Requirements contract')"
    assert_output "$(printf '%s\n' 'tls required' 'images required' 'imap required' 'redis required' \
        'imagick required' 'memcache required' 'apcu required' 'sodium-argon2 required' \
        'opcache required' 'mysql required' 'intl-zip-mbstring required' \
        'process-control required' 'pspell conditional' 'postgresql required')"
}

@test "el9: O-03 is confirmed evidence, and per-binary resolution stays open" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-03 +.*/usr/local library directories.*libpcre2-8'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-03 '
    plan_8514
    run section 'Pending decisions (a documented default applies)'
    assert_line --regexp '^  D-10 +.*CLI, FPM and extensions'
}

# --- O-04 package sources, Redis and Valkey (operator evidence and decisions) ------

@test "el9: O-04 repository evidence is recorded as observed, release numbers are not" {
    plan_8514
    run section 'Build packages'
    assert_line --regexp '^    ImageMagick-devel +epel +need: dep-map '
    assert_line --regexp '^    libargon2-devel +epel +need: upstream '
    assert_line --regexp '^    libavif-devel +epel +need: upstream '
    assert_line --regexp '^    libsodium-devel +epel +need: upstream '
    assert_line --regexp '^    libtidy-devel +epel +need: upstream '
    assert_line --regexp '^    aspell-devel +crb +need: dep-map '
    assert_line --regexp '^    oniguruma-devel +crb +need: upstream '
    assert_line --regexp '^    uw-imap-devel +- +need: dep-map '
    assert_line '  repository assignments: assumed, except observed for: libargon2-devel libavif-devel libpq-devel libsodium-devel libtidy-devel oniguruma-devel ImageMagick-devel aspell-devel'
    run grep -E '2007f-30|6\.9\.13\.61|13\.23-3' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: the CWP uw-imap-devel package is a candidate, not an approved source" {
    plan_8514
    run section 'Repositories'
    refute_output --partial 'cwp'
    plan_8514
    run section 'Pending decisions (a documented default applies)'
    assert_line --regexp '^  D-1 +.*preferred candidate.*fingerprint'
    plan_8514
    run section 'Blocking items'
    assert_line --regexp '^  package:uw-imap-devel +'
    refute_line --regexp '^  D-1 '
}

@test "el9: Redis support is the phpredis extension; the backend is profile data" {
    plan_8514
    run capability redis
    assert_line --index 0 --regexp '^  redis +required +AC-12; phpredis extension'
    assert_line "$(printf '    %-20s%s' extensions: redis)"
    plan_8514
    run section 'Integration test backends (disposable, harness only; never installed by the builder)'
    assert_output "$(printf '%s\n' \
        "$(printf '  %-20s %-20s %-20s %s' redis redis redis-server 'Redis on EL9; future EL10 profiles name valkey and valkey-server')" \
        "$(printf '  %-20s %-20s %-20s %s' memcache memcached memcached 'disposable instance on a Unix socket')" \
        "$(printf '  %-20s %-20s %-20s %s' postgresql postgresql-server postgres 'disposable cluster in a throw-away directory')")"
}

@test "el9: EL9 with PHP 8.5 stays the only supported combination" {
    run --separate-stderr "${BUILD_SH}" --os el10 plan 8.5.14
    assert_failure 7
    run find "${CPB_REPO_ROOT}/profiles" -name '*el10*'
    assert_output ''
}

@test "el9: O-01 and O-19 are confirmed; complete declarations stay regardless of the baseline" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-01 +'
    assert_line --regexp '^  O-19 +.*no PostgreSQL server'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-(01|19) '
    plan_8514
    # Installed on the baseline, still declared and selected.
    run section 'Build packages'
    assert_line --regexp '^    libxml2-devel +appstream +need: upstream +V1: installed$'
    assert_line --regexp '^    libcurl-devel +appstream +need: upstream +V1: installed$'
    plan_8514
    run section 'Runtime dependency strategy'
    assert_line --regexp '^  libpq +distribution-rpm +'
    assert_line --regexp '^  libc-client +pending +.*signature verified'
    run grep -E '13\.23|2007f-30|el9_8' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: D-1 records the verified signature and the outstanding fingerprint check" {
    plan_8514
    run section 'Pending decisions (a documented default applies)'
    assert_line --regexp '^  D-1 +.*key ID FD087BA9.*fingerprint'
    plan_8514
    run section 'Blocking items'
    assert_line --regexp '^  package:uw-imap-devel +'
}

@test "el9: O-18 is confirmed for the test server only, and Q-09 keeps the default" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-18 +test server only: .*not universal'
    plan_8514
    run section 'Pending decisions (a documented default applies)'
    assert_line --regexp '^  Q-09 +workspace: /var/lib/cwp-php-builder/work \(default\), or an explicitly configured alternative'
}

@test "el9: O-07 and O-20 are confirmed runtime evidence of the panel PHP" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-07 +.*cwp-phpfpm.*cwpsrv-phpfpm.*libpcre2-8.*actual runtime dependency'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-(07|20) '
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-20 +panel PHP version is read from the binary.*legacy name'
    run grep -E '3\.5\.10|0\.14\.0' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-06 is confirmed without numeric identities" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-06 +cwpsvc user and group exist.*resolved through NSS'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-06 '
    run grep -E '\b(987|986)\b' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-12 records Monit as optional and operator-owned, without versions" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-12 +Monit is optional .*CWP php-fpm85 template is a reference.*no application check configured.*PHP-FPM monitoring is registered only on explicit opt-in.*never installed, enabled or started by the builder'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-12 '
    plan_8514
    run section 'Build packages'
    refute_output --partial 'monit'
    run grep -E '6\.0\.0|cwp-monit-fast' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-21 records the csf.pignore baseline without the panel prefix" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-21 +csf.pignore lists the panel php-fpm executable twice.*reported, never removed.*no application PHP-FPM entry.*explicit operator approval'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-21 '
    run grep -E 'php71/sbin' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-22 records a fresh CWP and inherited INI files as evidence, not origin" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-22 +fresh CWP before any PHP selector run: /opt/alt absent; a global PHP \(8\.3 series\) with CLI, CGI, phpdbg, lsphp, phpize and php-config in the /usr/local bin directory, /usr/bin/php linking to it, and its configuration under another prefix without a bin directory.*a first installation is supported.*prebuild INI directory.*neither origin nor loaded modules are inferred from INI files'
    run grep -E 'without a global PHP binary' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
    run grep -E 'cdn|CDN' "${CPB_REPO_ROOT}/profiles/os/el9.sh" "${CPB_REPO_ROOT}/profiles/php/8.5.sh"
    assert_failure
}

@test "el9: O-23 records mixed OpenSSL majors in the CWP global PHP without versions" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-23 +global PHP CLI on a fresh CWP: .*OpenSSL 1\.1.*OpenSSL 3.*mixed OpenSSL majors in one process.*LiteSpeed lsphp has the same OpenSSL 1\.1 linkage and RPATH.*never repeated by a new artifact.*left as is'
    run grep -E '1\.1\.1t|8\.3\.38' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: cwp-php-libs is a protected vendor package, recorded as O-24 without versions" {
    plan_8514
    run section 'Protected vendor packages (never installed, replaced or removed; rpm -V and file hashes before and after, updates detected as drift)'
    assert_line --regexp '^  cwp-php-libs +cwp +.*linker configuration.*private OpenSSL 1\.1.*never used for a build'
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-24 +cwp-php-libs owns the CWP linker configuration.*pre-existing rpm -V differences are recorded'
    run grep -E '1\.0-2|libavif\.so\.15' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-25 records cross-phase PCRE2 contamination without host details" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-25 +production EL9 host: .*pkg-config, the compiler header, the link input and the runtime library came from different PCRE2 builds.*compiled and ran.*environment sanitization alone does not isolate dependencies'
}

@test "el9: libcurl is a verified runtime dependency and D-11 records the isolation mechanism" {
    plan_8514
    run section 'Dependency assurance (approved: D-PCRE-01 to D-PCRE-05)'
    assert_line --regexp '^  four-phase checks: +openssl-libs .*libcurl.* krb5-libs \(D-PCRE-04\)$'
    plan_8514
    run section 'Runtime dependency strategy'
    assert_line --regexp '^  libcurl +distribution-rpm +baseos +from libcurl-devel '
    plan_8514
    run section 'Pending decisions (a documented default applies)'
    assert_line --regexp '^  D-11 +build isolation mechanism.*no mandatory container without a separate decision'
}

@test "el9: production PCRE2 evidence is consolidated and anonymized" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-24 +.*rpm -V clean on a fresh install'
    assert_line --regexp '^  O-26 +production EL9 host: rpm -V cwp-php-libs reports changed PCRE2 symlink targets.*four PCRE2 generations.*Unable to start pcre module.*cause not established'
    run grep -E '2026-12-20|[0-9]{2}:[0-9]{2}:[0-9]{2}' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-10 confirms the compiled-in MySQL socket without hard-coded permissions" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-10 +compiled-in MySQL socket /var/lib/mysql/mysql.sock exists on the test server as a Unix socket owned by the mysql account.*never changed by the builder.*mysqli and pdo_mysql connectivity is tested functionally'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-10 '
    plan_8514
    run section 'Configure arguments (44, one array element each, in order)'
    assert_line --regexp '^ +[0-9]+  --with-mysql-sock=/var/lib/mysql/mysql.sock$'
    run grep -E '0777|\b777\b' "${CPB_REPO_ROOT}/profiles/php/8.5.sh"
    assert_failure
}

@test "el9: O-05 confirms AVIF build input contamination without versions" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-05 +production EL9 host: rpm -V libavif-devel reports RPM-owned headers, pkg-config and CMake metadata and the development symlink modified.*older ABI.*original runtime library intact.*more providers share a SONAME.*not attributed'
    plan_8514
    run section 'Outstanding observations'
    refute_line --regexp '^  O-05 '
    run grep -E '1\.1\.1-3|0\.11\.1|so\.1[56]' "${CPB_REPO_ROOT}/profiles/os/el9.sh"
    assert_failure
}

@test "el9: O-15 records SELinux disabled on the test server only" {
    plan_8514
    run section 'Confirmed observations'
    assert_line --regexp '^  O-15 +test server only: SELinux disabled; not generalized; detected at run time'
    plan_8514
    run section 'Outstanding observations'
    assert_output '  none'
}
