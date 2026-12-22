# shellcheck shell=bash
# shellcheck disable=SC2034 # profile data, read by lib/resolve.sh
# Fixture PHP profile for the check tests: the basic fixture with every
# extension pinned (fixture digests, not real archives).

PHP_MINOR=8.5
PHP_SUPPORTED_OS=(el9)
PHP_THREAD_SAFETY=nts
PHP_SOURCE_URL_PREFIX=https://example.org/distributions/

PHP_PREFIX=/opt/alt/php-fpm85/usr
PHP_INI_DIR=/opt/alt/php-fpm85/usr/php
PHP_INI_SCAN_DIR=/opt/alt/php-fpm85/usr/php/php.d
PHP_FPM_CONF=/opt/alt/php-fpm85/usr/etc/php-fpm.conf
PHP_FPM_POOL_DIR=/opt/alt/php-fpm85/usr/etc/php-fpm.d
PHP_FPM_USERS_DIR=/opt/alt/php-fpm85/usr/etc/php-fpm.d/users
PHP_SOCKET_DIR=/opt/alt/php-fpm85/usr/var/sockets
PHP_SERVICE=php-fpm85
PHP_UNIT_FILE=/usr/lib/systemd/system/php-fpm85.service

PHP_CONFIGURE_ARGS=(
    --prefix=/opt/alt/php-fpm85/usr
    --with-config-file-path=/opt/alt/php-fpm85/usr/php
    --with-config-file-scan-dir=/opt/alt/php-fpm85/usr/php/php.d
    --with-libdir=lib64
    --enable-fpm
    --with-openssl
    --with-zlib
    --with-sodium
    --enable-mbstring
)

# option|reason
PHP_UNSUPPORTED_OPTIONS=(
    "--enable-opcache|fixture: OPcache is always built in"
    "--with-imap|fixture: IMAP is not bundled"
)

# name|build|requirement|version|source|pin|open
# The apcu pin is sha256 of the text "fixture apcu-5.1.28" (no newline).
PHP_EXTENSIONS=(
    "opcache|builtin|required|-|-|-|-"
    "openssl|bundled|required|-|--with-openssl|-|-"
    "sodium|bundled|required|-|--with-sodium|-|-"
    "mbstring|bundled|required|-|--enable-mbstring|-|-"
    "apcu|pecl|required|5.1.28|https://example.org/pecl/apcu-5.1.28.tgz|sha256:e8f63f0fb2d0fc2e4a1cd1e307b5a24d419643abbeb7df1b64b875dd940c6673|-"
    "memcache|pecl|required|8.2|https://example.org/pecl/memcache-8.2.tgz|sha256:b429163f8cc080231a8f802d5a6e51cc97a5fc1558e5fb47fc8b135d2fd70590|FX-3"
    "imap|git|conditional|1.1.2|https://example.org/git/imap/archive/0123456789abcdef0123456789abcdef01234567.tar.gz|sha256:a03cf611749471d7dd01703f6ad7001527e699abe61e132144cc328388e2dbec|FX-1"
    "memcached|pecl|optional|-|-|-|-"
)

# name|note
PHP_BUNDLED_LIBRARIES=(
    "pcre2|bundled with php-src, JIT enabled"
)

# id|status|text
PHP_OPEN_ITEMS=(
    "FX-3|pending|fixture: memcache compatibility decided by a build"
)
