#!/bin/bash
# CWP php-fpm selector - mongodb extension. #1005601: mongodb 2.5.9 (builds on PHP 8.1+ / gcc 11-14), version-specific
# phpize/php-config, isolated build dir, per-stage checks, sha256-verified download, enabled only after it loads.
NN=85
PHPDIR="/opt/alt/php-fpm${NN}/usr"
PHPIZE="$PHPDIR/bin/phpize"; PHPCFG="$PHPDIR/bin/php-config"; PHPBIN="$PHPDIR/bin/php"
INI="$PHPDIR/php/php.d/mongodb.ini"
VER="2.5.9"; SRC="mongodb-${VER}.tgz"
SHA256="9ecf4f6005e1adbb0e5c59c55ff2e9c8347983060aac472043ee3b8570e816f3"
[ -x "$PHPCFG" ] || { echo "php-fpm${NN} not installed - skipping mongodb"; exit 0; }
PM=dnf; command -v dnf >/dev/null 2>&1 || PM=yum
$PM -y install gcc make autoconf openssl-devel >/dev/null 2>&1
BD=$(mktemp -d /usr/local/src/mongodb-build.XXXXXX) || exit 1
trap 'cd /; rm -rf "$BD"' EXIT
cd "$BD" || exit 1
# CDN mirror first (if/when the tarball is published there), else the canonical PECL over HTTPS
curl -sSfL "https://static.cdn-cwp.com/files/php/pecl/${SRC}" -o mongodb.tgz 2>/dev/null
[ -s mongodb.tgz ] || curl -sSfL "https://pecl.php.net/get/${SRC}" -o mongodb.tgz || { echo "ERROR: download ${SRC} failed"; exit 1; }
GOT=$(sha256sum mongodb.tgz 2>/dev/null | cut -d' ' -f1)
[ "$GOT" = "$SHA256" ] || { echo "ERROR: ${SRC} sha256 mismatch (got ${GOT:-none}) - not building"; exit 1; }
tar -xf mongodb.tgz || { echo "ERROR: extract ${SRC} failed"; exit 1; }
cd mongodb-*/ 2>/dev/null || { echo "ERROR: mongodb source dir missing after extract"; exit 1; }
"$PHPIZE" >/dev/null 2>&1 || { echo "ERROR: phpize (php-fpm${NN}) failed"; exit 1; }
./configure --with-php-config="$PHPCFG" >/dev/null 2>&1 || { echo "ERROR: configure failed"; exit 1; }
make >/dev/null 2>&1 || { echo "ERROR: make failed"; exit 1; }
[ -f modules/mongodb.so ] || { echo "ERROR: mongodb.so was not built"; exit 1; }
"$PHPBIN" -dextension="$(pwd)/modules/mongodb.so" -m 2>/dev/null | grep -qi '^mongodb$' || { echo "ERROR: mongodb.so built but does not load with php-fpm${NN}"; exit 1; }
make install >/dev/null 2>&1 || { echo "ERROR: make install failed"; exit 1; }
grep -q "mongodb.so" "$INI" 2>/dev/null || echo "extension=mongodb.so" > "$INI"
echo "mongodb ${VER} installed + verified for php-fpm${NN}"
