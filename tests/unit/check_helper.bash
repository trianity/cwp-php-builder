# policy-file-allow: CPB011 fixtures reproduce the CWP linker configuration and /usr/local library copies
# Fixture host for the check tests (L3). Loaded with: load check_helper
# shellcheck shell=bash
#
# check_host builds $ROOT, a healthy CWP host as seen by the fake tools in
# tests/fixtures/check/bin: simulated root, AlmaLinux 9 x86_64, one XFS root
# filesystem, a provisioned lock, every selected package of the "check"
# fixture profile installed and verified, the protected vendor package
# intact, the CWP panel FPM services running, cwpsvc resolvable and no
# target installation. Tests then change one aspect and run check.

CHECK_PROFILES="${CPB_REPO_ROOT}/tests/fixtures/profiles/check"
CHECK_BIN="${CPB_REPO_ROOT}/tests/fixtures/check/bin"
export CHECK_PROFILES CHECK_BIN

# Selected packages of the check fixture profile (see its plan).
CHECK_PACKAGES=(autoconf gcc make libsodium-devel openssl-devel zlib-devel c-client-devel)
CHECK_RUNTIME=(openssl-libs libsodium c-client)
PANEL_EXE=/usr/local/cwp/php71/sbin/php-fpm

# put <path relative to the host root> <line...>
put() {
    mkdir -p "$(dirname "${ROOT}/$1")"
    if (($# > 1)); then
        printf '%s\n' "${@:2}" >"${ROOT}/$1"
    else
        : >"${ROOT}/$1"
    fi
}

# add <path> <line...>: append lines
add() {
    mkdir -p "$(dirname "${ROOT}/$1")"
    printf '%s\n' "${@:2}" >>"${ROOT}/$1"
}

set_identity() { put identity "euid=$1"; }
set_installed() { put "data/rpm/installed/$1" "$1|${2:-0:1.0-1.el9}|${3:-x86_64}"; }
set_missing() { rm -f "${ROOT}/data/rpm/installed/$1"; }
set_available() { add data/dnf/available "$1|${2:-1.0-1.el9}|${3:-x86_64}|${4:-appstream}"; }
set_verify() { put "data/rpm/verify/$1" "${@:2}"; }
set_files() { put "data/rpm/files/$1" "${@:2}"; }
set_owner() { add data/rpm/owners "$1|$2"; }
fail_tool() { put "data/fail/$1" "${2:-$1: Permission denied}"; }
remove_tool() { rm -f "${ROOT}/bin/$1"; }
# set_mounts <line...>: "target|source|fstype|options|maj:min|size|avail|itotal|iavail"
set_mounts() { put data/mounts "$@"; }
# set_unit <unit> <key=value...>
set_unit() { put "data/systemd/$1" "Id=$1" "${@:2}"; }

# panel_unit <unit> <pid> <config>: a running panel FPM service
panel_unit() {
    local unit="$1" pid="$2" conf="$3"
    set_unit "${unit}" LoadState=loaded ActiveState=active SubState=running "MainPID=${pid}" \
        "ExecStart={ path=${PANEL_EXE} ; argv[]=${PANEL_EXE} --nodaemonize --fpm-config ${conf} ; ignore_errors=no ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }" \
        "FragmentPath=/usr/lib/systemd/system/${unit}" Restart=always KillSignal=15 \
        'ActiveEnterTimestamp=Mon 2026-12-21 10:00:00 UTC' OnFailure= DropInPaths=
    add data/systemd/list-units "${unit} loaded active running fixture panel FPM"
    proc_process "${pid}" "${PANEL_EXE}" "${PANEL_EXE} --nodaemonize --fpm-config ${conf}"
}

# proc_process <pid> <exe> <cmdline words>: a synthetic /proc entry
proc_process() {
    local pid="$1" exe="$2"
    mkdir -p "${ROOT}/proc/${pid}"
    ln -sfn "${exe}" "${ROOT}/proc/${pid}/exe"
    # shellcheck disable=SC2086 # split the command line into words on purpose
    printf '%s\0' $3 >"${ROOT}/proc/${pid}/cmdline"
    put "proc/${pid}/maps" \
        "7f0000000000-7f0000100000 r-xp 00000000 fd:00 1001 /usr/lib64/libssl.so.3.5.10" \
        "7f0000100000-7f0000200000 r-xp 00000000 fd:00 1002 /usr/lib64/libcrypto.so.3.5.10" \
        "7f0000200000-7f0000300000 r-xp 00000000 fd:00 1003 /usr/local/lib/libpcre2-8.so.0.14.0"
}

# fake_php <path> <version line> [modules...]: an executable PHP for -v,
# -n -m and --ini (answered from <path>.ini) inside the fixture tree.
# Side-effect sentinels: every run is appended to data/sentinel/php, every
# run that loads the startup configuration (no -n) to
# data/sentinel/php-startup. Passive evidence beside it: <prefix>/bin/
# php-config with the version (see php_config).
fake_php() {
    local path="$1" version="$2" modules
    shift 2
    mkdir -p "$(dirname "${ROOT}${path}")"
    modules="$(printf ' %q' "${@:-Core}")"
    cat >"${ROOT}${path}" <<FAKE
#!/bin/bash
mkdir -p $(printf '%q' "${ROOT}/data/sentinel")
printf '%s %s\\n' $(printf '%q' "${path}") "\$*" >>$(printf '%q' "${ROOT}/data/sentinel/php")
[[ " \$* " == *' -n '* ]] || printf '%s\\n' $(printf '%q' "${path}") >>$(printf '%q' "${ROOT}/data/sentinel/php-startup")
case "\$*" in
-v) echo $(printf '%q' "${version}") ;;
'-n -m') printf '%s\\n' '[PHP Modules]'${modules} '' '[Zend Modules]' ;;
--ini) cat "\$0.ini" 2>/dev/null || exit 1 ;;
*) exit 1 ;;
esac
FAKE
    chmod 0755 "${ROOT}${path}"
    local prefix="${path%/*}"
    prefix="${prefix%/*}"
    if [[ "${version}" =~ ^PHP\ ([0-9]+\.[0-9]+\.[0-9]+) && ! -e "${ROOT}${prefix}/bin/php-config" ]]; then
        php_config "${prefix}" "${BASH_REMATCH[1]}"
    fi
}

# php_config <prefix> <version> [ini_dir]: the php-config script that every
# PHP build installs as <prefix>/bin/php-config (passive version evidence;
# the real script has the same assignments).
php_config() {
    local prefix="$1" version="$2" ini_dir="${3:-$1/etc/php.d}"
    local -a v
    IFS=. read -r -a v <<<"${version}"
    # shellcheck disable=SC2016 # the real php-config has these literal assignments
    put "${prefix#/}/bin/php-config" '#! /bin/sh' '' "SED=\"/usr/bin/sed\"" "prefix=\"${prefix}\"" \
        'datarootdir="${prefix}/share"' 'exec_prefix="${prefix}"' "version=\"${version}\"" \
        "vernum=\"$(printf '%d%02d%02d' "${v[0]}" "${v[1]}" "${v[2]:-0}")\"" \
        "ini_path=\"${ini_dir%/*}\"" "ini_dir=\"${ini_dir}\"" 'extension_dir="${prefix}/lib/php/extensions"'
    chmod 0755 "${ROOT}${prefix}/bin/php-config"
}

check_host() {
    ROOT="${BATS_TEST_TMPDIR}/host"
    rm -rf "${ROOT}"
    mkdir -p "${ROOT}/bin"
    cp "${CHECK_BIN}"/* "${ROOT}/bin/"
    set_identity 0
    put etc/os-release 'NAME="AlmaLinux"' 'VERSION="9.9 (Fixture)"' 'ID="almalinux"' \
        'ID_LIKE="rhel centos fedora"' 'VERSION_ID="9.9"' 'PLATFORM_ID="platform:el9"' \
        'PRETTY_NAME="AlmaLinux 9.9 (Fixture)"'
    put proc/meminfo 'MemTotal:        8000000 kB' 'MemFree:         5000000 kB' \
        'MemAvailable:    6000000 kB'
    put data/nproc 4
    put data/getenforce Disabled
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,noquota|253:0|47244640256|42949672960|23068672|22000000' \
        '/tmp|tmpfs|tmpfs|rw,nosuid,nodev,noexec|0:40|2147483648|2147483648|524288|524000'
    mkdir -p "${ROOT}/var/lib/cwp-php-builder" "${ROOT}/opt" "${ROOT}/usr/lib/systemd/system" \
        "${ROOT}/tmp" "${ROOT}/etc/yum.repos.d"
    chmod 0700 "${ROOT}/var/lib/cwp-php-builder"
    put var/lib/cwp-php-builder/lock

    # packages and repositories
    mkdir -p "${ROOT}/data/rpm/installed" "${ROOT}/data/rpm/verify" "${ROOT}/data/dnf"
    put data/dnf/repolist 'appstream AlmaLinux 9 - AppStream' 'baseos AlmaLinux 9 - BaseOS' \
        'epel Extra Packages for Enterprise Linux 9'
    put data/dnf/available
    put etc/yum.repos.d/almalinux-baseos.repo '[baseos]' 'name=AlmaLinux 9 - BaseOS' 'enabled=1'
    put etc/yum.repos.d/almalinux-appstream.repo '[appstream]' 'name=AlmaLinux 9 - AppStream' 'enabled=1' \
        '[appstream-debuginfo]' 'name=debug' 'enabled=0'
    put etc/yum.repos.d/epel.repo '[epel]' 'name=EPEL 9' 'enabled = 1'
    local p
    for p in "${CHECK_PACKAGES[@]}" "${CHECK_RUNTIME[@]}"; do set_installed "${p}"; done
    set_installed vendor-libs 0:2.0-1 x86_64
    set_files vendor-libs /usr/local/lib/libpcre2-8.so.0.14.0 /etc/ld.so.conf.d/vendor-libs.conf
    put usr/local/lib/libpcre2-8.so.0.14.0 'vendor pcre2'
    set_owner /usr/local/lib/libpcre2-8.so.0.14.0 vendor-libs
    put etc/ld.so.conf 'include ld.so.conf.d/*.conf'
    put etc/ld.so.conf.d/vendor-libs.conf /usr/local/lib
    set_owner /etc/ld.so.conf.d/vendor-libs.conf vendor-libs

    # four-phase discovery inputs
    set_files openssl-devel /usr/include/openssl/ssl.h /usr/lib64/libssl.so /usr/lib64/pkgconfig/openssl.pc
    set_files openssl-libs /usr/lib64/libssl.so.3 /usr/lib64/libssl.so.3.5.10
    set_files libsodium-devel /usr/include/sodium.h /usr/lib64/libsodium.so /usr/lib64/pkgconfig/libsodium.pc
    set_files libsodium /usr/lib64/libsodium.so.26 /usr/lib64/libsodium.so.26.2.0
    set_files zlib-devel /usr/include/zlib.h /usr/lib64/libz.so /usr/lib64/pkgconfig/zlib.pc
    set_files c-client-devel /usr/include/imap/c-client.h /usr/lib64/libc-client.so
    set_files c-client /usr/lib64/libc-client.so.2007
    for p in usr/include/openssl/ssl.h usr/lib64/libssl.so usr/lib64/pkgconfig/openssl.pc \
        usr/lib64/libssl.so.3 usr/include/sodium.h usr/lib64/libsodium.so usr/lib64/pkgconfig/libsodium.pc \
        usr/lib64/libsodium.so.26 usr/include/zlib.h usr/lib64/libz.so usr/lib64/pkgconfig/zlib.pc \
        usr/include/imap/c-client.h usr/lib64/libc-client.so usr/lib64/libc-client.so.2007; do
        put "${p}" fixture
    done
    put data/pkgconfig/openssl path=/usr/lib64/pkgconfig/openssl.pc modversion=3.5.10 includedir=/usr/include libdir=/usr/lib64
    put data/pkgconfig/libsodium path=/usr/lib64/pkgconfig/libsodium.pc modversion=1.0.20 includedir=/usr/include libdir=/usr/lib64
    put data/pkgconfig/zlib path=/usr/lib64/pkgconfig/zlib.pc modversion=1.2.11 includedir=/usr/include libdir=/usr/lib64
    set_owner /usr/lib64/pkgconfig/openssl.pc openssl-devel
    set_owner /usr/lib64/pkgconfig/libsodium.pc libsodium-devel
    set_owner /usr/lib64/pkgconfig/zlib.pc zlib-devel
    put data/gcc/include-search '#include "..." search starts here:' '#include <...> search starts here:' \
        ' /usr/lib/gcc/x86_64-redhat-linux/11/include' ' /usr/local/include' ' /usr/include' 'End of search list.'
    put data/gcc/search-dirs 'install: /usr/lib/gcc/x86_64-redhat-linux/11/' \
        'libraries: =/usr/lib/gcc/x86_64-redhat-linux/11/:/usr/lib64/:/lib64/:/usr/lib/'
    put data/ld/verbose 'SEARCH_DIR("=/usr/x86_64-redhat-linux/lib64"); SEARCH_DIR("=/usr/lib64"); SEARCH_DIR("=/usr/local/lib64"); SEARCH_DIR("=/lib64"); SEARCH_DIR("=/usr/local/lib"); SEARCH_DIR("=/usr/lib");'

    # CWP: service account and panel FPM services
    put data/getent/passwd 'cwpsvc:x:1001:1002::/usr/local/cwpsrv:/sbin/nologin'
    put data/getent/group 'cwpsvc:x:1002:'
    put data/systemd/list-units
    panel_unit cwp-phpfpm.service 1234 /usr/local/cwp/php71/etc/php-fpm.conf
    panel_unit cwpsrv-phpfpm.service 1235 /usr/local/cwp/php71/etc/php-fpm-cwpsrv.conf
    set_unit cwp-phpfpm.service LoadState=loaded ActiveState=active SubState=running MainPID=1234 \
        "ExecStart={ path=${PANEL_EXE} ; argv[]=${PANEL_EXE} --nodaemonize --fpm-config /usr/local/cwp/php71/etc/php-fpm.conf ; ignore_errors=no }" \
        FragmentPath=/usr/lib/systemd/system/cwp-phpfpm.service Restart=always KillSignal=15 \
        'ActiveEnterTimestamp=Mon 2026-12-21 10:00:00 UTC' OnFailure=cwp-ai-robot@cwp-phpfpm.service DropInPaths=
    fake_php "${PANEL_EXE}" 'PHP 8.3.30 (fpm-fcgi) (built: Dec  1 2026 00:00:00)'
    put etc/csf/csf.conf 'TESTING = "0"'
    put etc/csf/csf.pignore "exe:${PANEL_EXE}" "exe:${PANEL_EXE}" 'exe:/usr/sbin/sshd'
    export ROOT
}

# run_check [extra args...]: check 8.5.14 against $ROOT with the check
# fixture profiles; stdout and stderr kept apart.
run_check() {
    CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" --test-root "${ROOT}" "$@" check 8.5.14
}

# finding <status> <id>: assert a finding line with this status and id
finding() {
    local line
    for line in "${lines[@]}"; do
        if [[ "${line}" =~ ^$1\ +$2\ \[ ]]; then
            return 0
        fi
    done
    printf 'no finding "%s %s" in:\n%s\n' "$1" "$2" "${output}" >&2
    return 1
}

# no_finding <status> <id-prefix>
no_finding() {
    local line
    for line in "${lines[@]}"; do
        if [[ "${line}" =~ ^$1\ +$2 ]]; then
            printf 'unexpected finding: %s\n' "${line}" >&2
            return 1
        fi
    done
}

# finding_line <id>: print the first finding line for <id>
finding_line() {
    local line
    for line in "${lines[@]}"; do
        if [[ "${line}" =~ ^[A-Z]+\ +$1\ \[ ]]; then
            printf '%s\n' "${line}"
            return 0
        fi
    done
    return 1
}
