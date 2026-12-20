#!/bin/bash

yum --enablerepo=epel -y install libsodium libsodium-devel
cd /usr/local/src
rm -rf libsodium*
curl -sSfL https://static.cdn-cwp.com/files/php/pecl/libsodium-2.0.23.tgz -o libsodium.tgz
tar zxf libsodium.tgz
cd libsodium-*/
/opt/alt/php-fpm85/usr/bin/phpize
./configure --with-php-config=/opt/alt/php-fpm85/usr/bin/php-config
make
make install

PHPEXTDIR=`/opt/alt/php-fpm85/usr/bin/php-config --extension-dir`

if [ -e "$PHPEXTDIR/sodium.so" ];then 
	echo "Creating config file"
	grep "sodium.so" /opt/alt/php-fpm85/usr/php/php.d/sodium.ini 2> /dev/null 1> /dev/null|| echo "extension=sodium.so" > /opt/alt/php-fpm85/usr/php/php.d/sodium.ini
else
	echo "ERROR: Missing extension file $PHPEXTDIR/sodium.so"
fi
