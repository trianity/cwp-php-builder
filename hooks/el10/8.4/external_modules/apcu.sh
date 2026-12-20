#!/bin/bash
# APCu - CDN ONLY (was: pie.phar from github)
PREFIX=/opt/alt/php-fpm84
cd /usr/local/src || exit 1
rm -rf apcu-* apcu.tgz
curl -sSfL https://static.cdn-cwp.com/files/php/pecl/apcu-5.1.24.tgz -o apcu.tgz || { echo "ERROR: download failed"; exit 1; }
tar -xzf apcu.tgz
cd apcu-5.1.24 || exit 1
$PREFIX/usr/bin/phpize
./configure --with-php-config=$PREFIX/usr/bin/php-config
make && make install
PHPEXTDIR=`$PREFIX/usr/bin/php-config --extension-dir`
if [ -e "$PHPEXTDIR/apcu.so" ];then
	echo "Creating config file"
	grep "apcu.so" $PREFIX/usr/php/php.d/apcu.ini 2> /dev/null 1> /dev/null|| echo "extension=apcu.so" > $PREFIX/usr/php/php.d/apcu.ini
else
	echo "ERROR: Missing extension file $PHPEXTDIR/apcu.so"
fi
cd /usr/local/src; rm -rf apcu-5.1.24 apcu.tgz
