#!/bin/bash

# PHP-FPM 8.4 target
PHPFPM="/opt/alt/php-fpm84"

PHPBIN="${PHPFPM}/usr/bin/php"
PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPINI_DIR="${PHPFPM}/usr/php/php.d"

if [ ! -x "${PHPCONFIG}" ]; then
    echo "Skipping: PHP build missing (${PHPCONFIG})"
    exit 0
fi

cd /usr/local/src
rm -rf apcu-*

APCU_VERSION="5.1.28"

echo "Downloading APCu ${APCU_VERSION}..."
wget "https://pecl.php.net/get/apcu-${APCU_VERSION}.tgz" -O apcu.tgz

tar -xf apcu.tgz
cd "apcu-${APCU_VERSION}"

${PHPFPM}/usr/bin/phpize
./configure --with-php-config=${PHPCONFIG}
make -j"$(nproc)" && make install

PHPEXTDIR="$(${PHPCONFIG} --extension-dir)"

if [ -e "${PHPEXTDIR}/apcu.so" ]; then
    echo "Creating apcu.ini"
    echo "extension=apcu.so" > "${PHPINI_DIR}/apcu.ini"
else
    echo "ERROR: Missing APCu extension file → ${PHPEXTDIR}/apcu.so"
fi
