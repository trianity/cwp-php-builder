# shellcheck shell=bash
# shellcheck disable=SC2034 # profile data, read by lib/resolve.sh
#
# OS profile: AlmaLinux 9, x86_64.
#
# Data, not code: lib/profile.sh parses this file and never executes it.
# Contract: docs/architecture/profiles.md. Evidence and decisions:
# docs/architecture/dependency-strategy.md.
#
# Repository assignments are assumptions from the dependency map until
# observation O-04 confirms them (repo-basis "assumed"). Where the
# dependency map names two candidates, the first one is used.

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
    "oniguruma-devel|devel-header|crb|assumed|upstream|opt:--enable-mbstring"
    "libicu-devel|devel-header|appstream|assumed|upstream|opt:--enable-intl"
    "gmp-devel|devel-header|appstream|assumed|upstream|opt:--with-gmp"
    "libtidy-devel|devel-header|crb|assumed|upstream|opt:--with-tidy"
    "libxslt-devel|devel-header|appstream|assumed|upstream|opt:--with-xsl"
    "systemd-devel|devel-header|appstream|assumed|upstream|opt:--with-fpm-systemd"
    "libpng-devel|devel-header|appstream|assumed|upstream|opt:--enable-gd"
    "libjpeg-turbo-devel|devel-header|appstream|assumed|upstream|opt:--with-jpeg"
    "freetype-devel|devel-header|appstream|assumed|upstream|opt:--with-freetype"
    "libwebp-devel|devel-header|appstream|assumed|upstream|opt:--with-webp"
    "libXpm-devel|devel-header|appstream|assumed|upstream|opt:--with-xpm"
    "libavif-devel|devel-header|epel|assumed|upstream|opt:--with-avif"
    "libsodium-devel|devel-header|epel|assumed|upstream|opt:--with-sodium"
    "libargon2-devel|devel-header|crb|assumed|upstream|opt:--with-password-argon2"
    # V1 (December 2026): libpq and libpq-devel, major version 13, are
    # available from appstream; libpq-devel contains /usr/bin/pg_config,
    # /usr/include/libpq-fe.h, /usr/lib64/libpq.so and
    # /usr/lib64/pkgconfig/libpq.pc. Availability and contents only:
    # compilation and runtime linkage are unverified (D-9). The RPM release
    # is deliberately not recorded here.
    "libpq-devel|devel-header|appstream|observed|upstream|opt:--with-pgsql,opt:--with-pdo-pgsql"

    "krb5-devel|ext-dependency|appstream|assumed|dep-map|ext:imap"
    "ImageMagick-devel|ext-dependency|epel|assumed|dep-map|ext:imagick"
    "aspell-devel|ext-dependency|appstream|assumed|dep-map|ext:pspell"

    "uw-imap-devel|private-decision|-|assumed|dep-map|ext:imap"
)

# name|strategy|repo|provided-by|note
# strategy, in order of preference: distribution-rpm, approved-repo-rpm,
# local-rpm (locally built versioned RPM), private (isolated private
# library), pending (decision open).
OS_RUNTIME_LIBRARIES=(
    "openssl-libs|distribution-rpm|baseos|openssl-devel|system OpenSSL 3 (AC-07)"
    "libzip|distribution-rpm|appstream|libzip-devel|RPM instead of a private libzip build"
    "oniguruma|distribution-rpm|appstream|oniguruma-devel|headers from crb"
    "libicu|distribution-rpm|appstream|libicu-devel|"
    "libargon2|distribution-rpm|appstream|libargon2-devel|headers from crb"
    "libpq|distribution-rpm|appstream|libpq-devel|client library only, no server or external repository; V1: available from appstream, major version 13"
    "libtidy|approved-repo-rpm|crb|libtidy-devel|"
    "libavif|approved-repo-rpm|epel|libavif-devel|RPM, never a source build into /usr (F-06, O-05)"
    "libsodium|approved-repo-rpm|epel|libsodium-devel|"
    "ImageMagick-libs|approved-repo-rpm|epel|ImageMagick-devel|"
    "c-client|pending|-|uw-imap-devel|D-1: approved RPM, local RPM or static build (Q-10)"
)

# Observation V1 on the disposable EL9 CWP test server: a partial rpm query
# at one point in time. Neither presence nor absence proves a requirement.
OS_OBSERVATION_SOURCE="V1, disposable EL9 CWP test server, partial rpm query, December 2026"
OS_OBSERVED_PRESENT=(gcc gcc-c++ make autoconf automake pkgconf-pkg-config)
OS_OBSERVED_ABSENT=(libtool bison re2c cmake)

# id|status|text   (status: blocking, pending, observation)
OS_OPEN_ITEMS=(
    "D-1|blocking|source of uw-imap-devel (c-client) for the imap extension is undecided (O-04)"
    "Q-03|pending|builder verifies but never enables crb and epel (default)"
    "Q-09|pending|workspace: /var/lib/cwp-php-builder/work (default) or /usr/local/src/cwp-php-builder"
    "Q-10|pending|CWP Security Audit alerts for RPM-owned and builder-owned files, to be measured on the test server"
    "O-01|observation|rpm -q of every selected package on a fresh snapshot (V1 covered the toolchain only)"
    "O-03|observation|linker search path and known libpcre2, libssl and libcrypto (D-5)"
    "O-04|observation|repository of each selected package, and any source of uw-imap-devel"
    "O-05|observation|rpm -V libavif libavif-devel on a production server (D-7)"
    "O-06|observation|cwpsvc user and group exist"
    "O-07|observation|CWP panel PHP binary, service and linkage"
    "O-12|observation|CWP Monit template for php-fpm85 and whether Monit is installed"
    "O-18|observation|noexec mounts and free space for the workspace and cache"
    "O-19|observation|other PostgreSQL clients or repositories on target servers (V1 confirmed libpq and libpq-devel 13 in appstream)"
)
