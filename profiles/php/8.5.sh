# shellcheck shell=bash
# shellcheck disable=SC2034 # profile data, read by lib/resolve.sh
#
# PHP profile: PHP 8.5, PHP-FPM, NTS, CWP layout.
#
# Data, not code: lib/profile.sh parses this file and never executes it.
# Contract: docs/architecture/profiles.md. Option review:
# docs/architecture/dependency-map.md section 3. Every configure option was
# checked against the configure script of the verified 8.5.14 archive
# (tests/fixtures/php-8.5.14-configure-options.txt).

PHP_MINOR=8.5
PHP_SUPPORTED_OS=(el9)
PHP_THREAD_SAFETY=nts
PHP_SOURCE_URL_PREFIX=https://www.php.net/distributions/

# CWP contract (docs/architecture/cwp-compatibility.md section 1).
PHP_PREFIX=/opt/alt/php-fpm85/usr
PHP_INI_DIR=/opt/alt/php-fpm85/usr/php
PHP_INI_SCAN_DIR=/opt/alt/php-fpm85/usr/php/php.d
PHP_FPM_CONF=/opt/alt/php-fpm85/usr/etc/php-fpm.conf
PHP_FPM_POOL_DIR=/opt/alt/php-fpm85/usr/etc/php-fpm.d
PHP_FPM_USERS_DIR=/opt/alt/php-fpm85/usr/etc/php-fpm.d/users
PHP_SOCKET_DIR=/opt/alt/php-fpm85/usr/var/sockets
PHP_SERVICE=php-fpm85
PHP_UNIT_FILE=/usr/lib/systemd/system/php-fpm85.service

# One option per element, in this order. No external PCRE2 (bundled PCRE2
# with JIT), no path into /usr/local, no compiler or linker variables.
PHP_CONFIGURE_ARGS=(
    --prefix=/opt/alt/php-fpm85/usr
    --with-config-file-path=/opt/alt/php-fpm85/usr/php
    --with-config-file-scan-dir=/opt/alt/php-fpm85/usr/php/php.d
    --with-libdir=lib64
    --enable-fpm
    --with-fpm-systemd

    --with-openssl
    --with-zlib
    --with-bz2
    --with-curl
    --with-gettext
    --with-iconv
    --with-gmp
    --with-tidy
    --with-xsl
    --with-zip

    --enable-mbstring
    --enable-intl
    --enable-soap
    --enable-phar
    --enable-bcmath
    --enable-calendar
    --enable-exif
    --enable-ftp
    --enable-pcntl
    --enable-posix
    --enable-sockets
    --enable-sysvmsg
    --enable-sysvsem
    --enable-sysvshm

    --enable-gd
    --with-jpeg
    --with-freetype
    --with-webp
    --with-avif
    --with-xpm
    --enable-gd-jis-conv

    --with-mysqli
    --with-pdo-mysql=mysqlnd
    --with-mysql-sock=/var/lib/mysql/mysql.sock

    --with-pgsql
    --with-pdo-pgsql

    --with-sodium
    --with-password-argon2
)

# Options that PHP 8.5.14 no longer has or that conflict with this profile.
# Autoconf only warns about unknown options, so the builder rejects them.
# option|reason
PHP_UNSUPPORTED_OPTIONS=(
    "--enable-opcache|OPcache is always built in since PHP 8.5"
    "--with-imap|IMAP was unbundled in PHP 8.4; built as an extension"
    "--with-imap-ssl|IMAP was unbundled in PHP 8.4"
    "--with-kerberos|only used by the unbundled IMAP extension"
    "--with-pspell|PSpell was unbundled in PHP 8.4; built as an extension"
    "--with-zlib-dir|removed; zlib is found with pkg-config"
)

# name|build|requirement|version|source|pin|open
# build: builtin (always compiled), bundled (php-src, enabled by the named
#        configure option), pecl or git (compiled separately with phpize
#        against the staged PHP, roadmap P07-P08).
# requirement: required, conditional (depends on the open item), optional
#        (not selected). Source pins are added in P07-P08; "pending" keeps
#        the plan incomplete until then.
PHP_EXTENSIONS=(
    "opcache|builtin|required|-|-|-|-"
    "openssl|bundled|required|-|--with-openssl|-|-"
    "zlib|bundled|required|-|--with-zlib|-|-"
    "bz2|bundled|required|-|--with-bz2|-|-"
    "curl|bundled|required|-|--with-curl|-|-"
    "gettext|bundled|required|-|--with-gettext|-|-"
    "iconv|bundled|required|-|--with-iconv|-|-"
    "gmp|bundled|required|-|--with-gmp|-|-"
    "tidy|bundled|required|-|--with-tidy|-|-"
    "xsl|bundled|required|-|--with-xsl|-|-"
    "zip|bundled|required|-|--with-zip|-|-"
    "mbstring|bundled|required|-|--enable-mbstring|-|-"
    "intl|bundled|required|-|--enable-intl|-|-"
    "soap|bundled|required|-|--enable-soap|-|-"
    "phar|bundled|required|-|--enable-phar|-|-"
    "bcmath|bundled|required|-|--enable-bcmath|-|-"
    "calendar|bundled|required|-|--enable-calendar|-|-"
    "exif|bundled|required|-|--enable-exif|-|-"
    "ftp|bundled|required|-|--enable-ftp|-|-"
    "pcntl|bundled|required|-|--enable-pcntl|-|-"
    "posix|bundled|required|-|--enable-posix|-|-"
    "sockets|bundled|required|-|--enable-sockets|-|-"
    "sysvmsg|bundled|required|-|--enable-sysvmsg|-|-"
    "sysvsem|bundled|required|-|--enable-sysvsem|-|-"
    "sysvshm|bundled|required|-|--enable-sysvshm|-|-"
    "gd|bundled|required|-|--enable-gd|-|-"
    "mysqli|bundled|required|-|--with-mysqli|-|-"
    "pdo_mysql|bundled|required|-|--with-pdo-mysql|-|-"
    "pgsql|bundled|required|-|--with-pgsql|-|-"
    "pdo_pgsql|bundled|required|-|--with-pdo-pgsql|-|-"
    "sodium|bundled|required|-|--with-sodium|-|-"

    "imap|git|required|1.1.2|https://github.com/SirLouen/pecl-mail-imap/archive/99fd6f14f725b1c6e03cab7a53a7ea5dcf754a30.tar.gz|pending|Q-02,D-1"
    "redis|pecl|required|6.3.0|https://pecl.php.net/get/redis-6.3.0.tgz|pending|-"
    "imagick|pecl|required|3.8.1|https://pecl.php.net/get/imagick-3.8.1.tgz|pending|-"
    "apcu|pecl|required|5.1.28|https://pecl.php.net/get/apcu-5.1.28.tgz|pending|-"
    "memcache|pecl|required|8.2|https://pecl.php.net/get/memcache-8.2.tgz|pending|Q-01,D-2"
    "pspell|pecl|conditional|1.0.1|https://pecl.php.net/get/pspell-1.0.1.tgz|pending|Q-07"

    "memcached|pecl|optional|-|-|-|-"
)

# Operator-approved requirements: each must stay declared as required in
# PHP_EXTENSIONS. Removing one needs a recorded operator decision.
# name|basis
PHP_MANDATORY_EXTENSIONS=(
    "mysqli|existing MySQL support is kept (P03A)"
    "pdo_mysql|existing MySQL support is kept (P03A)"
    "pgsql|approved operator requirement (P03A): PostgreSQL for a planned Laravel application"
    "pdo_pgsql|approved operator requirement (P03A): PostgreSQL for a planned Laravel application"
)

# name|note
PHP_BUNDLED_LIBRARIES=(
    "pcre2|bundled with php-src 8.5.14, JIT enabled; no system or private PCRE2"
)

# id|status|text   (status: blocking, pending, observation)
PHP_OPEN_ITEMS=(
    "Q-01|pending|memcache stays required; the P08 build decides, an exception must be documented"
    "D-2|pending|PECL memcache 8.2 build and functional test on PHP 8.5.14 (P08)"
    "Q-02|pending|IMAP source: SirLouen/pecl-mail-imap 1.1.2 fork (current) or PECL imap 1.0.3"
    "Q-07|pending|PSpell is part of the milestone profile (default yes)"
    "D-4|pending|bundled PCRE2 symbol export and interposition (P05 inspection)"
    "D-6|pending|options match the 8.5.14 configure script text; P05 confirms with configure --help"
    "D-8|pending|--with-fpm-systemd: generated unit and Type=notify verified in P05"
    "D-9|pending|configure must find libpq through pkg-config (libpq >= 10); its pg_config fallback searches /usr/local (P05 checks config.log)"
    "O-10|observation|compiled-in MySQL socket /var/lib/mysql/mysql.sock exists on target servers"
)
