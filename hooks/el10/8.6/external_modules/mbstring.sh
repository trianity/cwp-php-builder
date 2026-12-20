#!/bin/bash
# mbstring shared builder - CDN ONLY. Builds mbstring.so from the CWP CDN PHP source
# (no github, no prebuilt .so, no oniguruma5 rpm). Shared module avoids the static
# IFUNC/-pie link error on modern binutils. Writes the extension load ini.
PREFIX=/opt/alt/php-fpm86
PHPCFG="$PREFIX/usr/bin/php-config"; [ -x "$PHPCFG" ] || PHPCFG="$PREFIX/bin/php-config"
PHPIZE="$PREFIX/usr/bin/phpize";     [ -x "$PHPIZE" ] || PHPIZE="$PREFIX/bin/phpize"
PHPD="$PREFIX/usr/php/php.d";         [ -d "$PHPD" ] || PHPD="$PREFIX/php.d"
# oniguruma-devel is in PowerTools (EL8) / CRB (EL9), often not enabled: without it configure failed and PHP had
# no mbstring at all (while PHP-FPM, built elsewhere, had it)
yum -y install oniguruma oniguruma-devel >/dev/null 2>&1 \
    || yum -y --enablerepo=powertools install oniguruma oniguruma-devel >/dev/null 2>&1 \
    || yum -y --enablerepo=crb install oniguruma oniguruma-devel >/dev/null 2>&1
[ -e /usr/include/oniguruma.h ] || echo "ERROR: oniguruma-devel could not be installed (enable the PowerTools/CRB repository) - mbstring will be missing"
PHPVER=$("$PHPCFG" --version 2>/dev/null)
EXT=$("$PHPCFG" --extension-dir 2>/dev/null)
cd /usr/local/src || exit 1
rm -rf mbbuild; mkdir mbbuild; cd mbbuild || exit 1
wget -q "https://static.cdn-cwp.com/files/php/php-$PHPVER.tar.gz" || { echo "ERROR: php source download failed"; exit 1; }
tar xf "php-$PHPVER.tar.gz"
cd "php-$PHPVER/ext/mbstring" || exit 1
"$PHPIZE" >/dev/null 2>&1
./configure --with-php-config="$PHPCFG"
make
make install
mkdir -p "$PHPD"
if [ -e "$EXT/mbstring.so" ];then
	echo "Creating config file"
	grep -q "mbstring.so" "$PHPD/mbstring.ini" 2>/dev/null || echo "extension=mbstring.so" > "$PHPD/mbstring.ini"
else
	echo "ERROR: Missing extension file $EXT/mbstring.so"
fi
cd /usr/local/src; rm -rf mbbuild
