#!/bin/bash
# Intended for PHP 8.6, but the pinned CDN version only supports PHP 8.0 - 8.5.
# Xdebug 3.6+ is required before this hook can build successfully on PHP 8.6.
# The old unversioned pecl/xdebug.tgz was xdebug 3.1.4, which
# supports PHP 7.2 - 8.1 only, so the build failed on 8.2+ ("Need a PHP version ... < 8.2.0").
XDEBUG_VER=3.5.3   # PHP 8.0 - 8.5
PHPCFG=/opt/alt/php-fpm86/usr/bin/php-config
PHPIZE=/opt/alt/php-fpm86/usr/bin/phpize
PHPD=/opt/alt/php-fpm86/usr/php/php.d
PECL=https://static.cdn-cwp.com/files/php/pecl
EXT=$("$PHPCFG" --extension-dir) || { echo "ERROR: $PHPCFG not found - is PHP 8.6 installed?"; exit 1; }
mkdir -p "$PHPD"
W=$(mktemp -d /usr/local/src/xdebug.XXXXXX) || exit 1
cd "$W" || exit 1
wget -q "$PECL/xdebug-$XDEBUG_VER.tgz" -O xdebug.tgz || { echo "ERROR: download xdebug-$XDEBUG_VER.tgz failed"; exit 1; }
tar xzf xdebug.tgz && cd "xdebug-$XDEBUG_VER" || { echo "ERROR: xdebug-$XDEBUG_VER.tgz could not be unpacked"; exit 1; }
"$PHPIZE" >/dev/null 2>&1
./configure --with-php-config="$PHPCFG" >configure.log 2>&1 || { echo "ERROR: xdebug configure failed"; tail -8 configure.log; exit 1; }
make -j "$(nproc)" >make.log 2>&1 || { echo "ERROR: xdebug make failed"; grep -iE "error:|undefined reference" make.log | head; exit 1; }
make install >/dev/null 2>&1
cd /usr/local/src && rm -rf "$W"
if [ -e "$EXT/xdebug.so" ]; then
    grep -q "xdebug.so" "$PHPD/xdebug.ini" 2>/dev/null || echo "zend_extension=xdebug.so" > "$PHPD/xdebug.ini"
    echo "OK: xdebug $XDEBUG_VER installed"
else
    echo "ERROR: Missing extension file $EXT/xdebug.so"
    exit 1
fi
