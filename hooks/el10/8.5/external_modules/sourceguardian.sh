#!/bin/bash

cd /usr/local
wget -q https://static.cdn-cwp.com/files/php/pecl/sourceguardian-loaders.linux-x86_64.zip -O sourceguardian64.zip
unzip -o sourceguardian64.zip -d /usr/local/sourceguardian
rm -rf /opt/alt/php-fpm85/usr/php/php.d/sourceguardian.ini
touch /opt/alt/php-fpm85/usr/php/php.d/sourceguardian.ini
if [ -e "/usr/local/sourceguardian/ixed.8.5.lin" ];then
	grep "ixed.8.5.lin" /opt/alt/php-fpm85/usr/php/php.d/sourceguardian.ini 2> /dev/null 1> /dev/null|| echo "zend_extension=/usr/local/sourceguardian/ixed.8.5.lin" >> /opt/alt/php-fpm85/usr/php/php.d/sourceguardian.ini
fi
