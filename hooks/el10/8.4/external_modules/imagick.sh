#!/bin/bash
if [ -e "/opt/alt/php-fpm84/usr/bin/php-config" ];then
# EL10: ImageMagick 7 (EPEL), imagick 3.7 supports it; ImageMagick-perl is optional
dnf -y install ImageMagick ImageMagick-devel
dnf -y install ImageMagick-perl >/dev/null 2>&1
cd /usr/local/src
rm -Rf imagick*
curl -sSfL https://static.cdn-cwp.com/files/php/pecl/imagick-3.8.1.tgz -o imagick.tgz && tar -xzf imagick.tgz && mv imagick-3.8.1 imagick
cd imagick/
/opt/alt/php-fpm84/usr/bin/phpize
ln -s /usr/local/include/ImageMagick-6 /usr/local/include/ImageMagick
./configure --with-php-config=/opt/alt/php-fpm84/usr/bin/php-config
make clean
make
make install
echo ""

PHPEXTDIR=`/opt/alt/php-fpm84/usr/bin/php-config --extension-dir`

if [ -e "$PHPEXTDIR/imagick.so" ];then 
	echo "Creating config file"
	grep "imagick.so" /opt/alt/php-fpm84/usr/php/php.d/imagick.ini 2> /dev/null 1> /dev/null|| echo "extension=imagick.so" > /opt/alt/php-fpm84/usr/php/php.d/imagick.ini
else
	echo "ERROR: Missing extension file $PHPEXTDIR/imagick.so"
fi
else
echo "Skipping as php build failed"
fi
