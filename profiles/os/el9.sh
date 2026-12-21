# shellcheck shell=bash
# shellcheck disable=SC2034 # profile data, read by lib/resolve.sh
#
# OS profile: AlmaLinux 9, x86_64.
#
# Data, not code: lib/profile.sh parses this file and never executes it.
# Contract: docs/architecture/profiles.md. Evidence and decisions:
# docs/architecture/dependency-strategy.md.
#
# Repository assignments are "observed" where V1 (O-04, O-19) confirmed
# availability from that repository, otherwise "assumed" from the
# dependency map. Availability does not imply installation, compatibility
# or approval of repository trust. Observed RPM versions and releases are
# not recorded here (docs/architecture/dependency-strategy.md).

OS_ID=el9
OS_NAME="AlmaLinux 9"
OS_ARCH=x86_64
OS_LIBDIR=lib64

# id|policy|description
# policy: distribution = part of a standard installation;
#         approved = operator-approved, must already be enabled (Q-03).
OS_REPOSITORIES=(
    "baseos|distribution|AlmaLinux 9 BaseOS"
    "appstream|distribution|AlmaLinux 9 AppStream"
    "crb|approved|AlmaLinux 9 CodeReady Linux Builder"
    "epel|approved|Extra Packages for Enterprise Linux 9"
)

# name|class|repo|repo-basis|need-basis|for
# need-basis: upstream = required by PHP 8.5.14 for a selected option or
#             extension (configure scripts read from the verified archive);
#             builder = required by this builder's own phases;
#             dep-map = documented in the dependency map, not re-verified.
# Not listed on purpose (PHP 8.5.14 release archive, read-only review):
#   bison, re2c   generated parsers and scanners ship in the archive
#   libtool       php-src and phpize bring their own libtool.m4 and ltmain.sh
#   automake      neither configure nor phpize uses it
#   cmake         no library is built from source
#   gettext-devel glibc provides libintl.h and bindtextdomain
OS_PACKAGES=(
    "gcc|build-tool|appstream|assumed|upstream|build"
    "gcc-c++|build-tool|appstream|assumed|upstream|opt:--enable-intl"
    "make|build-tool|baseos|assumed|upstream|build"
    "pkgconf-pkg-config|build-tool|baseos|assumed|upstream|build"
    "autoconf|build-tool|appstream|assumed|upstream|phpize"
    "tar|build-tool|baseos|assumed|builder|fetch"
    "xz|build-tool|baseos|assumed|builder|fetch"

    "libxml2-devel|devel-header|appstream|assumed|upstream|core"
    "sqlite-devel|devel-header|appstream|assumed|upstream|core"
    "openssl-devel|devel-header|appstream|assumed|upstream|opt:--with-openssl"
    "libcurl-devel|devel-header|appstream|assumed|upstream|opt:--with-curl"
    "zlib-devel|devel-header|appstream|assumed|upstream|opt:--with-zlib,ext:memcache"
    "bzip2-devel|devel-header|appstream|assumed|upstream|opt:--with-bz2"
    "libzip-devel|devel-header|appstream|assumed|upstream|opt:--with-zip"
    "oniguruma-devel|devel-header|crb|observed|upstream|opt:--enable-mbstring"
    "libicu-devel|devel-header|appstream|assumed|upstream|opt:--enable-intl"
    "gmp-devel|devel-header|appstream|assumed|upstream|opt:--with-gmp"
    "libtidy-devel|devel-header|epel|observed|upstream|opt:--with-tidy"
    "libxslt-devel|devel-header|appstream|assumed|upstream|opt:--with-xsl"
    "systemd-devel|devel-header|appstream|assumed|upstream|opt:--with-fpm-systemd"
    "libpng-devel|devel-header|appstream|assumed|upstream|opt:--enable-gd"
    "libjpeg-turbo-devel|devel-header|appstream|assumed|upstream|opt:--with-jpeg"
    "freetype-devel|devel-header|appstream|assumed|upstream|opt:--with-freetype"
    "libwebp-devel|devel-header|appstream|assumed|upstream|opt:--with-webp"
    "libXpm-devel|devel-header|appstream|assumed|upstream|opt:--with-xpm"
    "libavif-devel|devel-header|epel|observed|upstream|opt:--with-avif"
    "libsodium-devel|devel-header|epel|observed|upstream|opt:--with-sodium"
    "libargon2-devel|devel-header|epel|observed|upstream|opt:--with-password-argon2"
    # V1 (December 2026): libpq and libpq-devel, major version 13, are
    # available from appstream; libpq-devel contains /usr/bin/pg_config,
    # /usr/include/libpq-fe.h, /usr/lib64/libpq.so and
    # /usr/lib64/pkgconfig/libpq.pc. Availability and contents only:
    # compilation and runtime linkage are unverified (D-9). The RPM release
    # is deliberately not recorded here.
    "libpq-devel|devel-header|appstream|observed|upstream|opt:--with-pgsql,opt:--with-pdo-pgsql"

    "krb5-devel|ext-dependency|appstream|assumed|dep-map|ext:imap"
    "ImageMagick-devel|ext-dependency|epel|observed|dep-map|ext:imagick"
    "aspell-devel|ext-dependency|crb|observed|dep-map|ext:pspell"

    # D-1 preferred candidate (V1): uw-imap-devel from the CWP repository,
    # version 2007f, provides the c-client headers and libc-client.so and
    # requires the matching libc-client; that links libssl.so.3 and
    # libcrypto.so.3 (OPENSSL_3.0.0), libgssapi_krb5.so.2, libkrb5.so.3 and
    # libpam.so.0, with no OpenSSL 1.1 dependency. Both RPMs were downloaded
    # over HTTPS from the CWP repository (gpgcheck=1) and passed
    # rpmkeys --checksig (RSA/SHA256, key ID FD087BA9, matching the
    # configured CWP key). No repository is named here until the full key
    # fingerprint is confirmed independently; GPG checks are never disabled.
    "uw-imap-devel|private-decision|-|assumed|dep-map|ext:imap"
)

# name|strategy|repo|provided-by|note
# strategy, in order of preference: distribution-rpm, approved-repo-rpm,
# local-rpm (locally built versioned RPM), private (isolated private
# library), pending (decision open).
OS_RUNTIME_LIBRARIES=(
    "openssl-libs|distribution-rpm|baseos|openssl-devel|system OpenSSL 3 (AC-07)"
    "libcurl|distribution-rpm|baseos|libcurl-devel|system libcurl, linked against OpenSSL 3 (AC-60)"
    "libzip|distribution-rpm|appstream|libzip-devel|RPM instead of a private libzip build"
    "oniguruma|distribution-rpm|appstream|oniguruma-devel|headers from crb"
    "libicu|distribution-rpm|appstream|libicu-devel|"
    "libargon2|distribution-rpm|appstream|libargon2-devel|headers from epel"
    "libpq|distribution-rpm|appstream|libpq-devel|client library only, no server or external repository; V1: installed, same version as libpq-devel in appstream"
    "libtidy|approved-repo-rpm|epel|libtidy-devel|"
    "libavif|approved-repo-rpm|epel|libavif-devel|RPM, never a source build into /usr (F-06, O-05)"
    "libsodium|approved-repo-rpm|epel|libsodium-devel|"
    "ImageMagick-libs|approved-repo-rpm|epel|ImageMagick-devel|"
    "libc-client|pending|-|uw-imap-devel|D-1: CWP repository RPM matching uw-imap-devel, signature verified, installed on the V1 baseline; private build only if integration fails or provenance cannot be approved"
    "krb5-libs|distribution-rpm|baseos|krb5-devel|GSSAPI and Kerberos for libc-client"
)

# Observation V1 on the disposable EL9 CWP test server: a partial rpm query
# at one point in time. Neither presence nor absence proves a requirement.
OS_OBSERVATION_SOURCE="V1, disposable EL9 CWP test server, rpm queries (toolchain, O-01, O-19), December 2026"
OS_OBSERVED_PRESENT=(
    gcc gcc-c++ make autoconf automake pkgconf-pkg-config
    libxml2-devel libcurl-devel libc-client libpq
)
OS_OBSERVED_ABSENT=(
    libtool bison re2c cmake
    sqlite-devel openssl-devel oniguruma-devel libicu-devel libzip-devel
    libsodium-devel libavif-devel uw-imap-devel ImageMagick-devel aspell-devel
    systemd-devel libpq-devel libargon2-devel libtidy-devel
    postgresql-server
)

# package|vendor|note: vendor packages the builder never installs, replaces,
# removes or links against; verified with rpm -V and file hashes (O-24)
OS_PROTECTED_PACKAGES=(
    "cwp-php-libs|cwp|CWP linker configuration, CWP PCRE2 and libavif copies, private OpenSSL 1.1 with its pkg-config metadata: never used for a build"
)

# capability|package|executable|note
# Disposable backends that the integration harness starts for a contract
# capability. The builder never installs, enables, restarts or configures
# them; production Redis, Valkey, Memcached or PostgreSQL is never used.
OS_TEST_BACKENDS=(
    "redis|redis|redis-server|Redis on EL9; future EL10 profiles name valkey and valkey-server"
    "memcache|memcached|memcached|disposable instance on a Unix socket"
    "postgresql|postgresql-server|postgres|disposable cluster in a throw-away directory"
)

# id|status|text   (status: blocking, pending, observation, confirmed)
OS_OPEN_ITEMS=(
    "D-1|pending|uw-imap-devel and libc-client from the CWP repository are the preferred candidate for c-client (no private build): HTTPS, gpgcheck=1, signatures verified with key ID FD087BA9; open: independent confirmation of the full key fingerprint, PHP 8.5 compilation, loading, runtime linkage and IMAP function"
    "Q-03|pending|builder verifies but never enables crb and epel (default)"
    "Q-09|pending|workspace: /var/lib/cwp-php-builder/work (default), or an explicitly configured alternative that check validates; /usr/local/src/cwp-php-builder evaluated and not adopted"
    "Q-10|pending|CWP Security Audit alerts for RPM-owned and builder-owned files, to be measured on the test server"
    "O-01|confirmed|installed on the baseline: gcc, gcc-c++, make, autoconf, libxml2-devel, libcurl-devel and libc-client (matching uw-imap-devel); every other selected devel package is missing. Declarations stay complete; check (P04) classifies each package"
    "O-03|confirmed|CWP adds the /usr/local library directories (lib, lib64) and /usr/lib to the linker path (cwp-php-libs.conf, cwpsecure-tools.conf); the cache lists a /usr/local copy of libpcre2-8 besides /lib64; libssl and libcrypto 3 resolve to /lib64. Exposure only, not per-binary resolution (D-5 answered)"
    "D-10|pending|actual library resolution of CLI, FPM and extensions, direct and transitive, with the CWP linker path in place: stage in P06, live in P11A (AC-14)"
    "D-11|pending|build isolation mechanism for headers, pkg-config, configure detection, link and runtime resolution: controlled build root, verified search paths or provider allowlists, decided in P05; no mandatory container without a separate decision (D-PCRE-03)"
    "O-04|confirmed|EPEL: ImageMagick-devel, libargon2-devel, libavif-devel, libsodium-devel, libtidy-devel; CRB: aspell-devel, oniguruma-devel; CWP repository: uw-imap-devel; all x86_64. Availability only"
    "O-05|confirmed|production EL9 host: rpm -V libavif-devel reports RPM-owned headers, pkg-config and CMake metadata and the development symlink modified; the headers and metadata belong to an older release and the symlink points at an older ABI, while the original runtime library intact; more providers share a SONAME with different content; package presence and ownership do not establish integrity (F-21); not attributed to any builder"
    "O-06|confirmed|cwpsvc user and group exist on the test server (nologin shell, home under the CWP tree); identities are resolved through NSS at run time, never hard-coded, never created or changed by the builder"
    "O-07|confirmed|panel PHP: cwp-phpfpm and cwpsrv-phpfpm run the same CWP php-fpm (php71 directory) with different configurations, Restart=always, cwp-phpfpm with an AI-Robot OnFailure unit; their running masters map libssl and libcrypto 3 from /usr/lib64 and the CWP libpcre2-8 from the /usr/local library directory: actual runtime dependency confirmed"
    "O-12|confirmed|Monit is optional (installed and started by the operator on the test server); the CWP php-fpm85 template is a reference, not builder-owned: it matches the master by FPM configuration path, uses systemctl, checks the cwpsvc socket and runs AI-Robot on restart; a CWP cron reportedly rewrites unmarked checks (unverified); Monit running with no application check configured, a supported state: existing monitoring is preserved and PHP-FPM monitoring is registered only on explicit opt-in; Monit is never installed, enabled or started by the builder"
    "O-15|confirmed|test server only: SELinux disabled; not generalized; detected at run time (Disabled, Permissive, Enforcing), never disabled or weakened"
    "O-18|confirmed|test server only: one root filesystem shared by /tmp, /var/tmp, /var/lib, /opt and /usr/local/src, about 40 GB free, no noexec, user and group quotas enabled. Layouts differ between providers; not universal, check inspects every host"
    "O-19|confirmed|libpq installed in the version of the AppStream libpq-devel; no PostgreSQL server and no PGDG packages; only libpq-devel needs installing. External repository configuration unverified"
    "O-20|confirmed|panel PHP version is read from the binary: the 8.3 series with external PCRE2 (JIT on) and OpenSSL 3; php71 is a legacy name that a CWP update may change, so neither prefix nor version is ever inferred from it"
    "O-21|confirmed|csf.pignore lists the panel php-fpm executable twice (operator-managed duplicate: reported, never removed); no application PHP-FPM entry; new exclusions are added only with explicit operator approval, never duplicated, never for generic PHP CLI binaries"
    "O-22|confirmed|fresh CWP before any PHP selector run: /opt/alt absent; a global PHP (8.3 series) with CLI, CGI, phpdbg, lsphp, phpize and php-config in the /usr/local bin directory, /usr/bin/php linking to it, and its configuration under another prefix without a bin directory; the panel PHP present; directory existence does not establish installation state, and a first installation is supported; the global php.d and the prebuild INI directory hold extension INI files that differ (mbstring only in the prebuild set): neither origin nor loaded modules are inferred from INI files, and none is copied"
    "O-23|confirmed|global PHP CLI on a fresh CWP: an 8.3-series binary built with a pkg-config path into a private OpenSSL 1.1 under the /usr/local tree; it needs OpenSSL 1.1 directly through an RPATH, while the distribution libcurl and the CWP libc-client it loads need OpenSSL 3: mixed OpenSSL majors in one process, plus the CWP libpcre2-8 and legacy libpcre; the LiteSpeed lsphp has the same OpenSSL 1.1 linkage and RPATH; never repeated by a new artifact, never repaired (no RPATH patching or SONAME symlinks); the existing installation is left as is"
    "O-24|confirmed|cwp-php-libs owns the CWP linker configuration file, the CWP libpcre2-8, libpcre2-posix and libavif copies in the /usr/local library directories and the private OpenSSL 1.1 tree (shared and static libraries, headers, pkg-config metadata); protected: never overwritten, removed or replaced, its linker configuration never changed; package version and file hashes are recorded, pre-existing rpm -V differences are recorded and kept apart from changes made by a run, and an update between build and activation is drift; rpm -V clean on a fresh install"
    "O-25|confirmed|production EL9 host: several earlier PHP builders present; a C probe under env -i showed that pkg-config, the compiler header, the link input and the runtime library came from different PCRE2 builds with one SONAME (header from the /usr/local include tree, link input from the distribution, runtime from the /usr/local library directory), and the probe compiled and ran: environment sanitization alone does not isolate dependencies; who made each change is not established"
    "O-26|confirmed|production EL9 host: rpm -V cwp-php-libs reports changed PCRE2 symlink targets, development and runtime links name different generations, static and libtool files were added; four PCRE2 generations coexist; PHP failed with Unable to start pcre module until an operator symlink correction; the cause not established and not attributed to any builder"
)
