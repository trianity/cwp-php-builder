#!/bin/bash
# PHP 8.5 builds OPcache into PHP itself (no opcache.so): the settings are written without a zend_extension line
# (before, the script stopped with "Missing extension file" and the CWP OPcache settings were never applied)
INI=/opt/alt/php-fpm85/usr/php/php.d/opcache.ini
if [ -e "/opt/alt/php-fpm85/usr/bin/php-config" ];then
PHPEXTDIR=`/opt/alt/php-fpm85/usr/bin/php-config --extension-dir`
if [ -e "$PHPEXTDIR/opcache.so" ] || /opt/alt/php-fpm85/usr/bin/php -n -m 2>/dev/null | grep -q "^Zend OPcache$";then
echo	"Creating config file"
	if [ -e "$PHPEXTDIR/opcache.so" ];then
		grep "$PHPEXTDIR/opcache.so" $INI 2> /dev/null 1> /dev/null|| echo "zend_extension=$PHPEXTDIR/opcache.so" > $INI
	else
		[ -e $INI ] && sed -i '/^zend_extension=.*opcache\.so/d' $INI
	fi
	grep "^opcache.enable=" $INI 2> /dev/null 1> /dev/null|| echo "opcache.enable=1" >> $INI
	grep "^opcache.memory_consumption" $INI 2> /dev/null 1> /dev/null|| echo "opcache.memory_consumption=128" >> $INI
	grep "^opcache.interned_strings_buffer" $INI 2> /dev/null 1> /dev/null|| echo "opcache.interned_strings_buffer=8" >> $INI
	grep "^opcache.max_accelerated_files" $INI 2> /dev/null 1> /dev/null|| echo "opcache.max_accelerated_files=5000" >> $INI
	grep "^opcache.revalidate_freq" $INI 2> /dev/null 1> /dev/null|| echo "opcache.revalidate_freq=60" >> $INI
	grep "^opcache.enable_cli" $INI 2> /dev/null 1> /dev/null|| echo "opcache.enable_cli=1" >> $INI
else
	echo "ERROR: OPcache is not available in this PHP build"
fi
else
echo "Skipping as php build failed"
fi
