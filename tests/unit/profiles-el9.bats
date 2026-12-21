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
    run section 'Configure arguments (42, one array element each, in order)'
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
    run section 'Configure arguments (42, one array element each, in order)'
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
    run section 'Configure arguments (42, one array element each, in order)'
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
    assert_line '  installed, needed:        gcc gcc-c++ make autoconf pkgconf-pkg-config'
    assert_line '  installed, not needed:    automake'
    assert_line '  absent, needed:           none'
    assert_line '  absent, not needed:       libtool bison re2c cmake'
}

@test "el9: PCRE2 is bundled, and no private runtime library is planned" {
    plan_8514
    run section 'Runtime dependency strategy'
    assert_line '  bundled with PHP:    pcre2 (bundled with php-src 8.5.14, JIT enabled; no system or private PCRE2)'
    assert_line '  private runtime libraries planned: none (1 pending decision)'
    assert_line --regexp '^  libzip +distribution-rpm +appstream '
    assert_line --regexp '^  c-client +pending +- +from uw-imap-devel '
    refute_output --partial '/opt/php-build-deps'
}

@test "el9: unresolved decisions are visible and block completeness" {
    plan_8514
    assert_line '  complete:            no, 8 blocking items (see "Blocking items")'
    assert_line '  execution-ready:     no'
    local id
    for id in D-1 package:uw-imap-devel pin:imap pin:redis pin:imagick pin:apcu pin:memcache pin:pspell; do
        assert_line --regexp "^  ${id} +"
    done
    for id in Q-01 Q-02 Q-03 Q-07 Q-09 Q-10 D-2 D-4 D-6 D-8 O-01 O-03 O-04 O-05 O-06 O-07 O-10 O-12 O-18; do
        assert_line --regexp "^  ${id} +"
    done
}

@test "el9: no implicit CWP prerequisite appears in the plan" {
    plan_8514
    assert_success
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
