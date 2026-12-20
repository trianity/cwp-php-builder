#!/bin/bash

cd /usr/local/src
rm -rf mailparse*
curl -sSfL https://static.cdn-cwp.com/files/php/pecl/mailparse-3.2.0.tgz -o mailparse.tgz
tar zxf mailparse.tgz
cd mailparse-*/
/opt/alt/php-fpm85/usr/bin/phpize
./configure --with-php-config=/opt/alt/php-fpm85/usr/bin/php-config
make
make && make install

PHPEXTDIR=`/opt/alt/php-fpm85/usr/bin/php-config --extension-dir`

if [ -e "$PHPEXTDIR/mailparse.so" ];then 
	echo "Creating config file"
	grep "mailparse.so" /opt/alt/php-fpm85/usr/php/php.d/mailparse.ini 2> /dev/null 1> /dev/null|| echo "extension=mailparse.so" > /opt/alt/php-fpm85/usr/php/php.d/mailparse.ini
else
	echo "ERROR: Missing extension file $PHPEXTDIR/mailparse.so"
fi



