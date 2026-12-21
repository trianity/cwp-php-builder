# shellcheck shell=bash
# shellcheck disable=SC2034 # requirements data, read by lib/resolve.sh
#
# Operator requirements contract for the supported target el9 / PHP 8.5.
#
# Maintained by the operator, independently of the implementation profiles
# (profiles/os/el9.sh, profiles/php/8.5.sh), which must satisfy it: every
# extension is declared with a sufficient requirement, every configure
# argument is listed, every build package is declared and selected, every
# runtime library is declared and selected. Removing or weakening an entry
# needs a recorded operator decision. Contract: docs/architecture/profiles.md.
# Data, not code: lib/profile.sh parses this file and never executes it.

REQ_OS=el9
REQ_PHP_MINOR=8.5

# capability|requirement|extensions|configure|packages|runtime|basis
# Lists are comma-separated; "-" means none.
REQ_CAPABILITIES=(
    "tls|required|openssl|--with-openssl|openssl-devel|openssl-libs|AC-07; system OpenSSL 3"
    "images|required|gd|--enable-gd,--with-jpeg,--with-webp,--with-avif|libpng-devel,libjpeg-turbo-devel,libwebp-devel,libavif-devel|libavif|AC-10; AVIF, JPEG, PNG and WebP"
    "imap|required|imap|-|uw-imap-devel,krb5-devel|libc-client,krb5-libs,openssl-libs|AC-11; SSL and Kerberos kept; source of c-client D-1"
    "redis|required|redis|-|-|-|AC-12; phpredis extension, backend Redis on EL9 and Valkey on EL10"
    "imagick|required|imagick|-|ImageMagick-devel|ImageMagick-libs|AC-13"
    "memcache|required|memcache|-|zlib-devel|-|AC-16; Q-01"
    "apcu|required|apcu|-|-|-|AC-17"
    "sodium-argon2|required|sodium|--with-sodium,--with-password-argon2|libsodium-devel,libargon2-devel|libsodium,libargon2|AC-18"
    "opcache|required|opcache|-|-|-|AC-19; built in since PHP 8.5"
    "mysql|required|mysqli,pdo_mysql|--with-mysqli,--with-pdo-mysql=mysqlnd,--with-mysql-sock=/var/lib/mysql/mysql.sock|-|-|AC-24; kept unchanged (P03A)"
    "intl-zip-mbstring|required|intl,zip,mbstring|--enable-intl,--with-zip,--enable-mbstring|libicu-devel,gcc-c++,libzip-devel,oniguruma-devel|libicu,libzip,oniguruma|AC-25"
    "process-control|required|pcntl,posix|--enable-pcntl,--enable-posix|-|-|AC-27; Laravel workers"
    "pspell|conditional|pspell|-|aspell-devel|-|AC-28; conditional on Q-07"
    "postgresql|required|pgsql,pdo_pgsql|--with-pgsql,--with-pdo-pgsql|libpq-devel|libpq|operator decision (P03A): PostgreSQL for a planned Laravel application; AC-38, AC-39"
)
