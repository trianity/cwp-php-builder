#!/bin/bash
if [ -e "/opt/alt/php-fpm86/usr/bin/php-config" ];then
cd /usr/local/src
# libmemcached from the system repos first (EL7 base, EL8 powertools, EL9+/EL10 crb "libmemcached-awesome"): the old
# libmemcached-1.0.18 source no longer compiles with current compilers, so the extension could not be built
yum -y install libmemcached-devel >/dev/null 2>&1 || dnf -y --enablerepo=powertools install libmemcached-devel >/dev/null 2>&1 || dnf -y --enablerepo=crb install libmemcached-awesome-devel >/dev/null 2>&1
if [ ! -e /usr/include/libmemcached/memcached.h ] && [ ! -e /usr/local/include/libmemcached/memcached.h ]; then
wget -q https://static.cdn-cwp.com/files/php/pecl/libmemcached-1.0.18.tar.gz
tar -zxvf libmemcached-1.0.18.tar.gz
cd libmemcached-1.0.18
./configure
make && make install
fi
yum -y install memcached
systemctl enable memcached
systemctl restart memcached
cd /usr/local/src
rm -rf memcached*
curl -sSfL https://static.cdn-cwp.com/files/php/pecl/memcached-3.4.0.tgz -o memcached.tgz
tar -xf memcached.tgz
cd memcached-*/
/opt/alt/php-fpm86/usr/bin/phpize
./configure --with-php-config=/opt/alt/php-fpm86/usr/bin/php-config
make
make install

PHPEXTDIR=`/opt/alt/php-fpm86/usr/bin/php-config --extension-dir`

if [ -e "$PHPEXTDIR/memcached.so" ];then 
	echo "Creating config file"
	grep "memcached.so" /opt/alt/php-fpm86/usr/php/php.d/memcached.ini 2> /dev/null 1> /dev/null|| echo "extension=memcached.so" > /opt/alt/php-fpm86/usr/php/php.d/memcached.ini
else
	echo "ERROR: Missing extension file $PHPEXTDIR/memcached.so"
fi
else
echo "Skipping as php build failed"
fi
