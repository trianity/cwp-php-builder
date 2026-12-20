#!/bin/bash
# CWP php-fpm selector - mcrypt extension. #1005601: mcrypt 1.0.9 (PHP 8.4/8.5 fixes), version-specific phpize/php-config,
# libmcrypt(-devel) from EPEL (EL8/9) or Remi (EL10, not in base/EPEL), isolated build dir, per-stage checks, and the
# extension is only enabled after it is confirmed to load with THIS php-fpm.
NN=86
PHPDIR="/opt/alt/php-fpm${NN}/usr"
PHPIZE="$PHPDIR/bin/phpize"; PHPCFG="$PHPDIR/bin/php-config"; PHPBIN="$PHPDIR/bin/php"
INI="$PHPDIR/php/php.d/mcrypt.ini"
SRC="mcrypt-1.0.9.tgz"
[ -x "$PHPCFG" ] || { echo "php-fpm${NN} not installed - skipping mcrypt"; exit 0; }
EL=$(rpm -E %rhel 2>/dev/null)
PM=dnf; command -v dnf >/dev/null 2>&1 || PM=yum
$PM -y install gcc make autoconf >/dev/null 2>&1
# libmcrypt + libmcrypt-devel: base/EPEL (EL8/9), else Remi (EL10 has it in neither base nor EPEL)
if ! rpm -q libmcrypt-devel >/dev/null 2>&1; then
    $PM -y install libmcrypt libmcrypt-devel >/dev/null 2>&1
    if ! rpm -q libmcrypt-devel >/dev/null 2>&1; then
        $PM -y install epel-release >/dev/null 2>&1
        $PM -y --enablerepo=epel,crb,powertools install libmcrypt libmcrypt-devel >/dev/null 2>&1
    fi
    if ! rpm -q libmcrypt-devel >/dev/null 2>&1; then
        rpm -q remi-release >/dev/null 2>&1 || $PM -y install "https://rpms.remirepo.net/enterprise/remi-release-${EL}.rpm" >/dev/null 2>&1
        $PM -y --enablerepo=remi install libmcrypt libmcrypt-devel >/dev/null 2>&1
    fi
fi
rpm -q libmcrypt-devel >/dev/null 2>&1 || { echo "ERROR: libmcrypt-devel not available for EL${EL} - cannot build mcrypt"; exit 1; }
BD=$(mktemp -d /usr/local/src/mcrypt-build.XXXXXX) || exit 1
trap 'cd /; rm -rf "$BD"' EXIT
cd "$BD" || exit 1
SHA256="2a9ef0817d3bf677f6d7baf8e325629a2758974735d8abad6566384788d424a5"
curl -sSfL "https://static.cdn-cwp.com/files/php/pecl/${SRC}" -o mcrypt.tgz 2>/dev/null
[ -s mcrypt.tgz ] || curl -sSfL "https://pecl.php.net/get/${SRC}" -o mcrypt.tgz || { echo "ERROR: download ${SRC} failed"; exit 1; }
GOT=$(sha256sum mcrypt.tgz 2>/dev/null | awk '{print $1}')
[ "$GOT" = "$SHA256" ] || { echo "ERROR: ${SRC} sha256 mismatch (got ${GOT:-none}) - not building"; exit 1; }
tar -xf mcrypt.tgz || { echo "ERROR: extract ${SRC} failed"; exit 1; }
cd mcrypt-*/ 2>/dev/null || { echo "ERROR: mcrypt source dir missing after extract"; exit 1; }
"$PHPIZE" >/dev/null 2>&1 || { echo "ERROR: phpize (php-fpm${NN}) failed"; exit 1; }
./configure --with-php-config="$PHPCFG" >/dev/null 2>&1 || { echo "ERROR: configure failed"; exit 1; }
make >/dev/null 2>&1 || { echo "ERROR: make failed"; exit 1; }
[ -f modules/mcrypt.so ] || { echo "ERROR: mcrypt.so was not built"; exit 1; }
# verify it actually loads with THIS php before enabling (a stale installed .so must not mask a failed rebuild)
"$PHPBIN" -dextension="$(pwd)/modules/mcrypt.so" -m 2>/dev/null | grep -qi '^mcrypt$' || { echo "ERROR: mcrypt.so built but does not load with php-fpm${NN}"; exit 1; }
make install >/dev/null 2>&1 || { echo "ERROR: make install failed"; exit 1; }
grep -q "mcrypt.so" "$INI" 2>/dev/null || echo "extension=mcrypt.so" > "$INI"
echo "mcrypt installed + verified for php-fpm${NN}"
