#!/usr/bin/env bats
# Profile resolution (lib/resolve.sh, lib/configure.sh): profile contract,
# cross-references, configure arguments, dependency selection, extension
# classification and plan completeness. Uses the basic fixture profiles.
# policy-file-allow: CPB001,CPB011,CPB013,CPB020 negative samples that the validator must reject
# shellcheck disable=SC2016 # samples are literal profile text on purpose

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    local lib
    for lib in util profile version matrix configure resolve; do
        # shellcheck source=/dev/null
        source "${CPB_REPO_ROOT}/lib/${lib}.sh"
    done
    copy_profiles
}

# resolve [version] [os]: resolve against $PROFILES and print the model.
resolve() {
    cpb_resolve "${PROFILES}" '<profiles>' "${1:-8.5.14}" "${2:-}"
    cpb_resolve_dump
}

# edit <profile file> <sed arguments...>
edit() {
    local file="${PROFILES}/$1"
    shift
    sed -i "$@" "${file}"
}

# replace_line <profile file> <exact old line> <new line...>: literal
# replacement, for values that sed would interpret.
replace_line() {
    local file="${PROFILES}/$1" old="$2" line found=0
    shift 2
    local -a out=()
    while IFS= read -r line; do
        if [[ "${line}" == "${old}" ]]; then
            out+=("$@")
            found=1
        else
            out+=("${line}")
        fi
    done <"${file}"
    ((found == 1)) || return 1
    printf '%s\n' "${out[@]}" >"${file}"
}

# expect_profile_error <message fragment>: resolve fails with exit 8.
expect_profile_error() {
    run --separate-stderr resolve
    assert_failure 8
    assert_output ''
    if [[ "${stderr}" != *"$1"* ]]; then
        printf 'expected stderr to contain: %s\nstderr: %s\n' "$1" "${stderr}" >&2
        return 1
    fi
}

# --- valid profile -----------------------------------------------------------

@test "resolve: the fixture profiles resolve to the requested target" {
    run resolve
    assert_success
    assert_line 'target os=el9 arch=x86_64 php=8.5.14 minor=8.5'
    assert_line 'source sha256=45cfff3c339db19426abc6f7e87a5a1b3993e28e1b3b5fa41d20541c6bd5e75e url=https://example.org/distributions/php-8.5.14.tar.xz'
    assert_line 'profile os=<profiles>/os/el9.sh php=<profiles>/php/8.5.sh versions=<profiles>/php/8.5.versions'
}

@test "resolve: configure arguments keep the profile order exactly" {
    run resolve
    assert_success
    run grep '^configure ' <<<"${output}"
    assert_output "$(printf 'configure %s\n' \
        --prefix=/opt/alt/php-fpm85/usr \
        --with-config-file-path=/opt/alt/php-fpm85/usr/php \
        --with-config-file-scan-dir=/opt/alt/php-fpm85/usr/php/php.d \
        --with-libdir=lib64 --enable-fpm --with-openssl --with-zlib --with-sodium \
        --enable-mbstring)"
}

@test "resolve: an unsupported minor version exits 7 before any profile is read" {
    rm "${PROFILES}/os/el9.sh" "${PROFILES}/php/8.5.sh"
    run --separate-stderr resolve 8.4.1
    assert_failure 7
    [[ "${stderr}" == *'PHP 8.4 is not supported (supported: el9 8.5)'* ]]
}

@test "resolve: an unknown patch version exits 7" {
    run --separate-stderr resolve 8.5.99
    assert_failure 7
    [[ "${stderr}" == *'unknown PHP version 8.5.99 (known for 8.5: 8.5.13 8.5.14)'* ]]
}

@test "resolve: an unsupported OS and PHP combination exits 7" {
    run --separate-stderr resolve 8.5.14 el10
    assert_failure 7
    [[ "${stderr}" == *"unsupported combination 'el10 8.5'"* ]]
}

# --- missing and invalid profiles ---------------------------------------------

@test "profile: a missing OS profile is an invalid profile reference" {
    rm "${PROFILES}/os/el9.sh"
    expect_profile_error "support-matrix lists 'el9 8.5' but <profiles>/os/el9.sh: not a regular file"
}

@test "profile: a missing PHP profile is an invalid profile reference" {
    rm "${PROFILES}/php/8.5.sh"
    expect_profile_error "support-matrix lists 'el9 8.5' but <profiles>/php/8.5.sh: not a regular file"
}

@test "profile: a missing version manifest is an invalid profile reference" {
    rm "${PROFILES}/php/8.5.versions"
    expect_profile_error "support-matrix lists 'el9 8.5' but <profiles>/php/8.5.versions: not a regular file"
}

@test "profile: a missing support matrix is invalid profile data" {
    rm "${PROFILES}/support-matrix"
    expect_profile_error '<profiles>/support-matrix: not a regular file'
}

@test "profile: syntax errors are reported with file and line" {
    edit os/el9.sh 's/^OS_ARCH=x86_64$/OS_ARCH=$(uname -m)/'
    expect_profile_error '<profiles>/os/el9.sh:7: not a literal assignment'
}

@test "profile: every mandatory OS key is required" {
    local key
    for key in OS_ID OS_NAME OS_ARCH OS_LIBDIR OS_REPOSITORIES OS_PACKAGES; do
        copy_profiles_fresh
        if grep -q "^${key}=(\$" "${PROFILES}/os/el9.sh"; then
            edit os/el9.sh "/^${key}=(\$/,/^)\$/d"
        else
            edit os/el9.sh "/^${key}=/d"
        fi
        expect_profile_error "<profiles>/os/el9.sh: missing required key ${key}"
    done
}

@test "profile: every mandatory PHP key is required" {
    local key
    for key in PHP_MINOR PHP_SUPPORTED_OS PHP_THREAD_SAFETY PHP_SOURCE_URL_PREFIX PHP_PREFIX \
        PHP_INI_DIR PHP_INI_SCAN_DIR PHP_FPM_CONF PHP_FPM_POOL_DIR PHP_FPM_USERS_DIR \
        PHP_SOCKET_DIR PHP_SERVICE PHP_UNIT_FILE PHP_CONFIGURE_ARGS PHP_EXTENSIONS; do
        copy_profiles_fresh
        if grep -q "^${key}=(\$" "${PROFILES}/php/8.5.sh"; then
            edit php/8.5.sh "/^${key}=(\$/,/^)\$/d"
        else
            edit php/8.5.sh "/^${key}=/d"
        fi
        expect_profile_error "<profiles>/php/8.5.sh: missing required key ${key}"
    done
}

copy_profiles_fresh() {
    rm -rf "${PROFILES}"
    copy_profiles
}

@test "profile: required arrays must not be empty" {
    edit os/el9.sh '/^OS_PACKAGES=($/,/^)$/c OS_PACKAGES=()'
    expect_profile_error '<profiles>/os/el9.sh: OS_PACKAGES must not be empty'
}

@test "profile: keys are owned by their profile" {
    printf 'PHP_MINOR=8.5\n' >>"${PROFILES}/os/el9.sh"
    expect_profile_error "<profiles>/os/el9.sh:57: unknown key 'PHP_MINOR'"
}

@test "profile: OS_ID must match the profile file" {
    edit os/el9.sh 's/^OS_ID=el9$/OS_ID=el10/'
    expect_profile_error "<profiles>/os/el9.sh: OS_ID 'el10' does not match the profile name 'el9'"
}

@test "profile: PHP_MINOR must match the profile file" {
    edit php/8.5.sh 's/^PHP_MINOR=8.5$/PHP_MINOR=8.6/'
    expect_profile_error "<profiles>/php/8.5.sh: PHP_MINOR '8.6' does not match the profile name '8.5'"
}

@test "profile: the PHP profile must list the target OS" {
    edit php/8.5.sh 's/^PHP_SUPPORTED_OS=(el9)$/PHP_SUPPORTED_OS=(el10)/'
    expect_profile_error "conflicting declarations: support-matrix lists 'el9 8.5' but PHP_SUPPORTED_OS in <profiles>/php/8.5.sh does not include el9"
}

@test "profile: malformed scalar values are rejected" {
    local case
    for case in 'os/el9.sh|s/^OS_ARCH=x86_64$/OS_ARCH="x86 64"/|OS_ARCH' \
        'os/el9.sh|s/^OS_LIBDIR=lib64$/OS_LIBDIR=lib32/|OS_LIBDIR' \
        'os/el9.sh|s/^OS_NAME=.*$/OS_NAME=""/|OS_NAME' \
        'php/8.5.sh|s/^PHP_THREAD_SAFETY=nts$/PHP_THREAD_SAFETY=zts/|PHP_THREAD_SAFETY'; do
        copy_profiles_fresh
        edit "${case%%|*}" "$(cut -d'|' -f2 <<<"${case}")"
        expect_profile_error "invalid ${case##*|}"
    done
}

@test "profile: the prefix and service must follow the CWP contract for the minor version" {
    edit php/8.5.sh 's|^PHP_PREFIX=.*$|PHP_PREFIX=/opt/alt/php-fpm84/usr|'
    expect_profile_error "PHP_PREFIX must be /opt/alt/php-fpm85/usr"
    copy_profiles_fresh
    edit php/8.5.sh 's|^PHP_SERVICE=.*$|PHP_SERVICE=php-fpm|'
    expect_profile_error "PHP_SERVICE must be php-fpm85"
    copy_profiles_fresh
    edit php/8.5.sh 's|^PHP_UNIT_FILE=.*$|PHP_UNIT_FILE=/etc/systemd/system/php-fpm85.service|'
    expect_profile_error "PHP_UNIT_FILE must be /usr/lib/systemd/system/php-fpm85.service"
}

@test "profile: installation paths must be normalized and inside the prefix" {
    local value
    for value in /opt/alt/php-fpm85/usr/../php /opt/alt/php-fpm85/usr//php /opt/alt/php-fpm85/usr/php/ \
        php /opt/alt/php-fpm84/usr/php /opt/alt/php-fpm85/usr /opt/alt/php-fpm85/usr/./php; do
        copy_profiles_fresh
        edit php/8.5.sh "s|^PHP_INI_DIR=.*\$|PHP_INI_DIR=${value}|"
        expect_profile_error "PHP_INI_DIR must be a normalized absolute path inside PHP_PREFIX"
    done
}

@test "profile: the source URL prefix must be HTTPS and cover the manifest" {
    edit php/8.5.sh 's|^PHP_SOURCE_URL_PREFIX=.*$|PHP_SOURCE_URL_PREFIX=http://example.org/distributions/|'
    expect_profile_error 'PHP_SOURCE_URL_PREFIX must be an https:// URL ending with /'
    copy_profiles_fresh
    edit php/8.5.sh 's|^PHP_SOURCE_URL_PREFIX=.*$|PHP_SOURCE_URL_PREFIX=https://example.org/other/|'
    expect_profile_error "conflicting declarations: source URL of 8.5.13 is not below PHP_SOURCE_URL_PREFIX"
}

@test "profile: CWP-managed locations are never referenced" {
    local value
    for value in /usr/local/cwp/.conf/php-fpm_conf/x /usr/local/cwpsrv/htdocs/x; do
        copy_profiles_fresh
        edit php/8.5.sh "s|^    --enable-mbstring\$|    --with-foo=${value}|"
        expect_profile_error "references a CWP-managed location"
    done
}

# --- records and references ---------------------------------------------------

@test "profile: records with the wrong number of fields are rejected" {
    edit os/el9.sh 's/^    "make|build-tool|baseos|assumed|upstream|build"$/    "make|build-tool|baseos|assumed|upstream"/'
    expect_profile_error "OS_PACKAGES record 'make|build-tool|baseos|assumed|upstream': expected 6 fields (name|class|repo|repo-basis|need-basis|for)"
}

@test "profile: enumerated record fields are validated" {
    local case
    for case in 's/make|build-tool|/make|tool|/|class' \
        's/make|build-tool|baseos|assumed|/make|build-tool|baseos|maybe|/|repo basis' \
        's/make|build-tool|baseos|assumed|upstream|/make|build-tool|baseos|assumed|folklore|/|need basis' \
        's/upstream|build"$/upstream|opt:with-foo"/|for token' \
        's/"baseos|distribution|/"baseos|default|/|repository policy' \
        's/"FX-2|observation|/"FX-2|someday|/|open item status' \
        's/"FX-2|/"fx-2|/|open item id' \
        's/"openssl-libs|distribution-rpm|/"openssl-libs|static|/|runtime strategy'; do
        copy_profiles_fresh
        edit os/el9.sh "${case%|*}"
        expect_profile_error "invalid ${case##*|}"
    done
}

@test "profile: duplicate declarations are rejected" {
    local case
    for case in 'os/el9.sh|/"gcc|build-tool/p|duplicate package gcc' \
        'os/el9.sh|/"epel|approved/p|duplicate repository epel' \
        'php/8.5.sh|/"apcu|pecl/p|duplicate extension apcu' \
        'os/el9.sh|/"openssl-libs|/p|duplicate runtime library openssl-libs' \
        'php/8.5.sh|/"--with-imap|/p|duplicate unsupported option --with-imap' \
        'os/el9.sh|s/^OS_OBSERVED_PRESENT=(gcc make automake)$/OS_OBSERVED_PRESENT=(gcc make gcc)/|duplicate observed package gcc'; do
        copy_profiles_fresh
        edit "${case%%|*}" "$(cut -d'|' -f2- <<<"${case}" | sed 's/|[^|]*$//')"
        expect_profile_error "${case##*|}"
    done
}

@test "profile: an open item declared by both profiles is a duplicate" {
    edit php/8.5.sh 's/"FX-3|pending|/"FX-1|pending|/'
    edit php/8.5.sh 's/|pending|FX-3"$/|pending|FX-1"/'
    expect_profile_error 'duplicate open item FX-1'
}

@test "profile: a package in an undeclared repository is an invalid reference" {
    edit os/el9.sh 's/"libsodium-devel|devel-header|epel|/"libsodium-devel|devel-header|remi|/'
    expect_profile_error "package libsodium-devel references undeclared repository 'remi'"
}

@test "profile: only private-decision packages may lack a repository" {
    edit os/el9.sh 's/"make|build-tool|baseos|/"make|build-tool|-|/'
    expect_profile_error "package make needs a repository (only private-decision packages may use -)"
    copy_profiles_fresh
    edit os/el9.sh 's/"c-client-devel|private-decision|-|/"c-client-devel|private-decision|epel|/'
    expect_profile_error "private-decision package c-client-devel must not name a repository"
}

@test "profile: runtime libraries must reference a declared package and a matching repository" {
    edit os/el9.sh 's/|openssl-devel|system OpenSSL"/|openssl-dev|system OpenSSL"/'
    expect_profile_error "runtime library openssl-libs references undeclared package 'openssl-dev'"
    copy_profiles_fresh
    edit os/el9.sh 's/"libsodium|approved-repo-rpm|epel|/"libsodium|distribution-rpm|epel|/'
    expect_profile_error "runtime library libsodium: strategy distribution-rpm needs a distribution repository"
    copy_profiles_fresh
    edit os/el9.sh 's/"openssl-libs|distribution-rpm|baseos|/"openssl-libs|approved-repo-rpm|baseos|/'
    expect_profile_error "runtime library openssl-libs: strategy approved-repo-rpm needs an approved repository"
    copy_profiles_fresh
    edit os/el9.sh 's/"c-client|pending|-|/"c-client|pending|epel|/'
    expect_profile_error "runtime library c-client: strategy pending must not name a repository"
}

@test "profile: a package cannot be both observed present and absent" {
    edit os/el9.sh 's/^OS_OBSERVED_ABSENT=(autoconf bison)$/OS_OBSERVED_ABSENT=(autoconf gcc)/'
    expect_profile_error 'conflicting declarations: gcc is observed both present and absent'
}

@test "profile: observations need a source" {
    edit os/el9.sh '/^OS_OBSERVATION_SOURCE=/d'
    expect_profile_error 'OS_OBSERVATION_SOURCE is required when observations are listed'
}

@test "profile: extensions must reference declared open items" {
    edit php/8.5.sh 's/|pending|FX-3"$/|pending|FX-9"/'
    expect_profile_error "extension memcache references undeclared open item FX-9"
}

@test "profile: a conditional extension needs an open item that states its condition" {
    edit php/8.5.sh 's/|pending|FX-1"$/|pending|-"/'
    expect_profile_error "conditional extension imap needs an open item"
}

@test "profile: a bundled extension must be enabled by the configure arguments" {
    edit php/8.5.sh '/^    --with-sodium$/d'
    expect_profile_error "bundled extension sodium needs configure option --with-sodium"
}

@test "profile: separately compiled extensions need a version, an HTTPS source and a pin" {
    local apcu='    "apcu|pecl|required|5.1.28|https://example.org/pecl/apcu-5.1.28.tgz|sha256:e8f63f0fb2d0fc2e4a1cd1e307b5a24d419643abbeb7df1b64b875dd940c6673|-"'
    local zeros case
    printf -v zeros '%064d' 0
    for case in "version@@${apcu/|5.1.28|/|-|}" \
        "source@@${apcu/https:/http:}" \
        "source@@${apcu/apcu-5.1.28.tgz/apcu.tgz}" \
        "pin@@${apcu/|sha256:/|sha1:}" \
        "pin@@${apcu/|sha256:e8f63f0f*|-\"/|sha256:${zeros}|-\"}"; do
        copy_profiles_fresh
        replace_line php/8.5.sh "${apcu}" "${case#*@@}"
        expect_profile_error "extension apcu: invalid ${case%%@@*}"
    done
}

# --- configure arguments -------------------------------------------------------

@test "configure: contract options are required" {
    local opt
    for opt in --prefix --with-config-file-path --with-config-file-scan-dir --with-libdir --enable-fpm; do
        copy_profiles_fresh
        edit php/8.5.sh "/^    ${opt}\(=.*\)\?\$/d"
        expect_profile_error "required configure option missing: ${opt}"
    done
}

@test "configure: contract option values must match the profile" {
    edit php/8.5.sh 's|^    --with-libdir=lib64$|    --with-libdir=lib|'
    expect_profile_error "configure option --with-libdir=lib must be --with-libdir=lib64"
    copy_profiles_fresh
    edit php/8.5.sh 's|^    --prefix=.*$|    --prefix=/opt/alt/php-fpm85|'
    expect_profile_error "configure option --prefix=/opt/alt/php-fpm85 must be --prefix=/opt/alt/php-fpm85/usr"
}

@test "configure: prohibited options are rejected" {
    local opt
    for opt in --with-external-pcre --with-external-pcre=/usr --without-pcre-jit --enable-zts \
        --with-openssl=/usr/local/opensslso --with-curl=/usr/local --with-iconv=/usr/local/lib; do
        copy_profiles_fresh
        edit php/8.5.sh "s|^    --enable-mbstring\$|    ${opt}|"
        expect_profile_error "prohibited configure option ${opt}"
    done
}

@test "configure: options removed for the PHP minor version are rejected" {
    edit php/8.5.sh 's|^    --enable-mbstring$|    --with-imap|'
    expect_profile_error "configure option --with-imap is not supported by PHP 8.5: fixture: IMAP is not bundled"
    copy_profiles_fresh
    edit php/8.5.sh 's|^    --enable-mbstring$|    --enable-opcache=yes|'
    expect_profile_error "configure option --enable-opcache=yes is not supported by PHP 8.5"
}

@test "configure: conflicting and repeated options are rejected" {
    edit php/8.5.sh 's|^    --enable-mbstring$|    --enable-mbstring\n    --disable-mbstring|'
    expect_profile_error "conflicting configure options --enable-mbstring and --disable-mbstring"
    copy_profiles_fresh
    edit php/8.5.sh 's|^    --with-zlib$|    --with-zlib\n    --with-zlib|'
    expect_profile_error "conflicting configure options --with-zlib and --with-zlib"
    copy_profiles_fresh
    edit php/8.5.sh 's|^    --with-sodium$|    --with-sodium\n    --without-sodium|'
    expect_profile_error "conflicting configure options --with-sodium and --without-sodium"
}

@test "configure: every argument is one option with a safe value" {
    local arg
    for arg in '"--with-foo=a b"' '"--with-foo=a;b"' '"--with-foo=a|b"' '"--with-foo=a&b"' \
        '"--with-foo=a>b"' 'CFLAGS=-O3' 'LDFLAGS=-L/opt/x' '-with-foo' '--' '"--With-Foo"' \
        '""' '"--with-foo=a\"b"' "'--with-foo=\$(id)'" "'--with-foo=\`id\`'" "'--with-foo=a''b'"; do
        copy_profiles_fresh
        replace_line php/8.5.sh '    --enable-mbstring' "    ${arg}"
        run --separate-stderr resolve
        assert_failure 8
        [[ "${stderr}" == *'malformed configure argument'* || "${stderr}" == *'not a literal'* ]]
    done
}

# --- dependencies ----------------------------------------------------------------

@test "dependencies: selected packages are grouped by class and sorted by name" {
    run resolve
    assert_success
    run grep '^package ' <<<"${output}"
    assert_output "$(printf '%s\n' \
        'package build-tool autoconf appstream' \
        'package build-tool gcc appstream' \
        'package build-tool make baseos' \
        'package devel-header libsodium-devel epel' \
        'package devel-header openssl-devel appstream' \
        'package devel-header zlib-devel baseos' \
        'package private-decision c-client-devel -')"
}

@test "dependencies: ordering does not depend on the profile order" {
    run resolve
    local before="${output}"
    # Reverse the order of the package records.
    awk '/^OS_PACKAGES=\($/ {print; inside=1; n=0; next}
         inside && /^\)$/ {for (i = n; i >= 1; i--) print rec[i]; print; inside=0; next}
         inside {rec[++n] = $0; next} {print}' "${PROFILES}/os/el9.sh" >"${BATS_TEST_TMPDIR}/el9.sh"
    cp "${BATS_TEST_TMPDIR}/el9.sh" "${PROFILES}/os/el9.sh"
    run resolve
    assert_success
    assert_equal "$(grep '^package ' <<<"${output}")" "$(grep '^package ' <<<"${before}")"
}

@test "dependencies: packages for unselected options and extensions are omitted with a reason" {
    run resolve
    assert_success
    assert_line 'omitted libtidy-devel: configure option --with-tidy is not used'
    assert_line 'omitted libmemcached-devel: extension memcached is optional and not selected'
}

@test "dependencies: a package needed by several features is listed once" {
    run resolve
    assert_success
    run grep -c '^package devel-header zlib-devel ' <<<"${output}"
    assert_output 1
}

@test "dependencies: a reference to an undeclared extension is omitted, not silently selected" {
    edit os/el9.sh 's/|ext:memcached"$/|ext:memcachd"/'
    run resolve
    assert_success
    assert_line 'omitted libmemcached-devel: extension memcachd is not declared by the PHP profile'
}

@test "dependencies: runtime libraries show their strategy and source" {
    run resolve
    assert_success
    assert_line 'runtime openssl-libs distribution-rpm baseos openssl-devel'
    assert_line 'runtime libsodium approved-repo-rpm epel libsodium-devel'
    assert_line 'runtime c-client pending - c-client-devel'
}

@test "dependencies: V1 observations are matched against the plan without being trusted" {
    run resolve
    assert_success
    assert_line 'observed gcc present'
    assert_line 'observed autoconf absent'
    assert_line 'observed automake present-not-required'
    assert_line 'observed bison absent-not-required'
}

@test "dependencies: unresolved dependencies are visible as blockers" {
    run resolve
    assert_success
    assert_line 'blocker FX-1 fixture: c-client source undecided'
    assert_line 'blocker package:c-client-devel private-decision package has no approved source'
    assert_line 'blocker pin:memcache source pin missing for memcache 8.2'
    assert_line 'blocker pin:imap source pin missing for imap 1.1.2'
    refute_line --partial 'pin:apcu'
    assert_line 'complete no'
}

@test "dependencies: without blockers the plan is complete" {
    edit os/el9.sh '/c-client/d; /"FX-1|/d'
    edit php/8.5.sh '/"imap|/d; /"memcache|/d'
    edit requirements/el9-8.5.sh '/^    "mail|/d; s/|apcu,memcache|/|apcu|/'
    run resolve
    assert_success
    refute_line --partial 'blocker '
    assert_line 'complete yes'
}

@test "dependencies: no implicit CWP prerequisites are part of the model" {
    run resolve
    assert_success
    refute_output --partial '/usr/local/cwp'
    refute_output --partial 'cwpsrv'
    refute_output --partial 'php-fpm_conf'
    refute_output --partial 'centos-webpanel'
}

# --- extensions -------------------------------------------------------------------

@test "extensions: classification by build kind and requirement" {
    run resolve
    assert_success
    run grep '^extension ' <<<"${output}"
    assert_output "$(printf '%s\n' \
        'extension opcache builtin required' \
        'extension openssl bundled required --with-openssl' \
        'extension sodium bundled required --with-sodium' \
        'extension mbstring bundled required --enable-mbstring' \
        'extension apcu pecl required 5.1.28 pinned' \
        'extension memcache pecl required 8.2 pending FX-3' \
        'extension imap git conditional 1.1.2 pending FX-1' \
        'extension memcached pecl optional not-selected')"
}

@test "extensions: memcache and memcached stay distinct" {
    run resolve
    assert_success
    assert_line --partial 'extension memcache pecl required'
    assert_line 'extension memcached pecl optional not-selected'
}

# --- requirements contract --------------------------------------------------------

# copy_profiles_again: start over from an unmodified fixture tree.
copy_profiles_again() {
    rm -rf "${PROFILES}"
    copy_profiles
}

@test "contract: every capability of the requirements contract is listed" {
    run resolve
    assert_success
    run grep '^capability ' <<<"${output}"
    assert_output "$(printf '%s\n' \
        'capability tls required ext=openssl configure=--with-openssl packages=openssl-devel runtime=openssl-libs' \
        'capability crypto required ext=sodium configure=--with-sodium packages=libsodium-devel runtime=libsodium' \
        'capability cache required ext=apcu,memcache configure=--with-zlib packages=zlib-devel runtime=-' \
        'capability mail conditional ext=imap configure=- packages=c-client-devel runtime=c-client')"
}

@test "contract: a supported target needs a requirements contract" {
    rm "${PROFILES}/requirements/el9-8.5.sh"
    expect_profile_error "support-matrix lists 'el9 8.5' but <profiles>/requirements/el9-8.5.sh: not a regular file"
}

@test "contract: complete removal of a required extension is rejected" {
    edit php/8.5.sh '/^    "sodium|bundled|/d; /^    --with-sodium$/d'
    expect_profile_error '<profiles>/requirements/el9-8.5.sh: capability crypto requires extension sodium, which <profiles>/php/8.5.sh does not declare'
}

@test "contract: a required extension cannot be optional or conditional" {
    edit php/8.5.sh '/^    "apcu|/{s/|required|/|conditional|/; s/|-"$/|FX-3"/}'
    expect_profile_error 'capability cache requires extension apcu as required, not conditional'
    copy_profiles_again
    edit php/8.5.sh 's/^    "imap|git|conditional|/    "imap|git|optional|/'
    expect_profile_error 'capability mail requires extension imap as required or conditional, not optional'
}

@test "contract: a conditional capability accepts a required extension" {
    edit php/8.5.sh 's/^    "imap|git|conditional|/    "imap|git|required|/'
    run resolve
    assert_success
}

@test "contract: a required configure argument must be listed" {
    edit php/8.5.sh '/^    --with-zlib$/d'
    expect_profile_error 'capability cache requires configure argument --with-zlib, which <profiles>/php/8.5.sh does not list'
}

@test "contract: a required build package must be declared and selected" {
    edit os/el9.sh '/^    "zlib-devel|/d'
    expect_profile_error 'capability cache requires package zlib-devel, which <profiles>/os/el9.sh does not declare'
    copy_profiles_again
    edit os/el9.sh 's/opt:--with-sodium"$/opt:--with-nothing"/'
    expect_profile_error 'capability crypto requires package libsodium-devel, which <profiles>/os/el9.sh declares but does not select'
}

@test "contract: a required runtime library must be declared" {
    edit os/el9.sh '/^    "libsodium|/d'
    expect_profile_error 'capability crypto requires runtime library libsodium, which <profiles>/os/el9.sh does not declare'
}

@test "contract: removing both the build package and the runtime library is rejected" {
    edit os/el9.sh '/^    "libsodium-devel|/d; /^    "libsodium|/d'
    expect_profile_error 'capability crypto requires package libsodium-devel'
}

@test "contract: the contract file is validated" {
    local file=requirements/el9-8.5.sh
    edit "${file}" 's/^REQ_OS=el9$/REQ_OS=el10/'
    expect_profile_error "<profiles>/requirements/el9-8.5.sh: REQ_OS 'el10' does not match the target el9"
    copy_profiles_again
    edit "${file}" 's/^REQ_PHP_MINOR=8.5$/REQ_PHP_MINOR=8.4/'
    expect_profile_error "<profiles>/requirements/el9-8.5.sh: REQ_PHP_MINOR '8.4' does not match the target 8.5"
    copy_profiles_again
    edit "${file}" 's/^    "tls|required|/    "tls|mandatory|/'
    expect_profile_error "invalid requirement 'mandatory' for capability tls"
    copy_profiles_again
    edit "${file}" 's/^    "tls|/    "TLS!|/'
    expect_profile_error "invalid capability name 'TLS!'"
    copy_profiles_again
    edit "${file}" 's/|fixture: TLS requirement"$/|"/'
    expect_profile_error 'capability tls needs a basis'
    copy_profiles_again
    edit "${file}" 's/^    "crypto|/    "tls|/'
    expect_profile_error 'duplicate capability tls'
    copy_profiles_again
    edit "${file}" 's/^    "tls|required|openssl|--with-openssl|openssl-devel|openssl-libs|/    "tls|required|-|-|-|-|/'
    expect_profile_error 'capability tls declares nothing'
    copy_profiles_again
    edit "${file}" 's/|openssl-devel|openssl-libs|/|openssl-devel,Bad!|openssl-libs|/'
    expect_profile_error "capability tls: invalid package name 'Bad!'"
    copy_profiles_again
    edit "${file}" 's/|--with-openssl|/|with-openssl|/'
    expect_profile_error "capability tls: invalid configure argument 'with-openssl'"
    copy_profiles_again
    edit "${file}" 's/^REQ_OS=el9$/REQ_OS=el9\nPHP_MINOR=8.5/'
    expect_profile_error "unknown key 'PHP_MINOR'"
    copy_profiles_again
    edit "${file}" '/^    "/d'
    expect_profile_error 'REQ_CAPABILITIES must not be empty'
}

# --- integration test backends and confirmed observations ---------------------------

@test "backends: disposable integration test backends are listed per capability" {
    run resolve
    assert_success
    assert_line 'backend cache memcached memcached'
}

@test "backends: a backend belongs to a capability of the requirements contract" {
    edit os/el9.sh 's/^    "cache|memcached|/    "nosuch|memcached|/'
    expect_profile_error '<profiles>/os/el9.sh: test backend for nosuch, which is not a capability of <profiles>/requirements/el9-8.5.sh'
}

@test "backends: records need valid names and one backend per capability" {
    edit os/el9.sh 's/^    "cache|memcached|memcached|/    "cache|memcached|bad name!|/'
    expect_profile_error "test backend for cache: invalid executable 'bad name!'"
    copy_profiles_again
    edit os/el9.sh 's/^    "cache|memcached|memcached|fixture disposable backend"$/&\n    "cache|valkey|valkey-server|second"/'
    expect_profile_error 'duplicate test backend for cache'
}

@test "protected: vendor packages are listed and never declared by the builder" {
    run resolve
    assert_success
    assert_line 'protected vendor-libs fixture-vendor'
    edit os/el9.sh 's/^    "vendor-libs|fixture-vendor|/    "zlib-devel|fixture-vendor|/'
    expect_profile_error '<profiles>/os/el9.sh: protected package zlib-devel is also declared in OS_PACKAGES'
    copy_profiles_again
    edit os/el9.sh 's/^    "vendor-libs|fixture-vendor|/    "c-client|fixture-vendor|/'
    expect_profile_error '<profiles>/os/el9.sh: protected package c-client is also declared in OS_RUNTIME_LIBRARIES'
}

@test "protected: records need valid names, a vendor and no duplicates" {
    edit os/el9.sh 's/^    "vendor-libs|fixture-vendor|/    "bad name!|fixture-vendor|/'
    expect_profile_error "protected package: invalid name 'bad name!'"
    copy_profiles_again
    edit os/el9.sh 's/^    "vendor-libs|fixture-vendor|/    "vendor-libs||/'
    expect_profile_error 'protected package vendor-libs needs a vendor'
    copy_profiles_again
    edit os/el9.sh 's/^    "vendor-libs|fixture-vendor|fixture protected vendor package"$/&\n    "vendor-libs|other|second"/'
    expect_profile_error 'duplicate protected package vendor-libs'
}

@test "items: confirmed observations are accepted and are not blockers" {
    run resolve
    assert_success
    refute_line --partial 'blocker FX-4'
}

@test "dependencies: an observed runtime library of a selected package counts as needed" {
    edit os/el9.sh 's/^OS_OBSERVED_PRESENT=(gcc make automake)$/OS_OBSERVED_PRESENT=(gcc make automake openssl-libs)/'
    run resolve
    assert_success
    assert_line 'observed openssl-libs present'
    assert_line 'observed automake present-not-required'
}
