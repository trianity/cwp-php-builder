#!/bin/bash
# CWP php-fpm selector - redis extension + a cache server. #1005601: the EXTENSION build and the SERVER install are
# independent (each with its own check); on EL10 the cache server is Valkey (redis is not packaged). php-redis 6.3.0
# (6.2.0 failed to build on PHP 8.5). Version-specific phpize/php-config, isolated build dir, per-stage checks,
# sha256-verified download, enabled only after the extension loads.
NN=84
PHPDIR="/opt/alt/php-fpm${NN}/usr"
PHPIZE="$PHPDIR/bin/phpize"; PHPCFG="$PHPDIR/bin/php-config"; PHPBIN="$PHPDIR/bin/php"
INI="$PHPDIR/php/php.d/redis.ini"
VER="6.3.0"; SRC="redis-${VER}.tgz"
SHA256="0d5141f634bd1db6c1ddcda053d25ecf2c4fc1c395430d534fd3f8d51dd7f0b5"
[ -x "$PHPCFG" ] || { echo "php-fpm${NN} not installed - skipping redis"; exit 0; }
EL=$(rpm -E %rhel 2>/dev/null)
PM=dnf; command -v dnf >/dev/null 2>&1 || PM=yum
# cache SERVER - independent of the PHP extension, non-fatal: EL>=10 ships Valkey (redis-compatible), older EL ships Redis
if [ "${EL:-0}" -ge 10 ] 2>/dev/null; then
    { $PM -y install valkey >/dev/null 2>&1 && systemctl enable --now valkey >/dev/null 2>&1 && echo "valkey cache server installed"; } || echo "note: valkey server not installed (the redis PHP extension is still built below)"
else
    $PM -y install epel-release >/dev/null 2>&1
    { $PM -y install redis >/dev/null 2>&1 && systemctl enable --now redis >/dev/null 2>&1 && echo "redis cache server installed"; } || echo "note: redis server not installed (the redis PHP extension is still built below)"
fi
# the PHP redis EXTENSION
$PM -y install gcc make autoconf >/dev/null 2>&1
BD=$(mktemp -d /usr/local/src/redis-build.XXXXXX) || exit 1
trap 'cd /; rm -rf "$BD"' EXIT
cd "$BD" || exit 1
# CDN mirror first (if/when the tarball is published there), else the canonical PECL over HTTPS
curl -sSfL "https://static.cdn-cwp.com/files/php/pecl/${SRC}" -o redis.tgz 2>/dev/null
[ -s redis.tgz ] || curl -sSfL "https://pecl.php.net/get/${SRC}" -o redis.tgz || { echo "ERROR: download ${SRC} failed"; exit 1; }
GOT=$(sha256sum redis.tgz 2>/dev/null | cut -d' ' -f1)
[ "$GOT" = "$SHA256" ] || { echo "ERROR: ${SRC} sha256 mismatch (got ${GOT:-none}) - not building"; exit 1; }
tar -xf redis.tgz || { echo "ERROR: extract ${SRC} failed"; exit 1; }
cd redis-*/ 2>/dev/null || { echo "ERROR: redis source dir missing after extract"; exit 1; }
"$PHPIZE" >/dev/null 2>&1 || { echo "ERROR: phpize (php-fpm${NN}) failed"; exit 1; }
./configure --with-php-config="$PHPCFG" >/dev/null 2>&1 || { echo "ERROR: configure failed"; exit 1; }
make >/dev/null 2>&1 || { echo "ERROR: make failed"; exit 1; }
[ -f modules/redis.so ] || { echo "ERROR: redis.so was not built"; exit 1; }
"$PHPBIN" -dextension="$(pwd)/modules/redis.so" -m 2>/dev/null | grep -qi '^redis$' || { echo "ERROR: redis.so built but does not load with php-fpm${NN}"; exit 1; }
make install >/dev/null 2>&1 || { echo "ERROR: make install failed"; exit 1; }
grep -q "redis.so" "$INI" 2>/dev/null || echo "extension=redis.so" > "$INI"
echo "redis extension ${VER} installed + verified for php-fpm${NN}"
