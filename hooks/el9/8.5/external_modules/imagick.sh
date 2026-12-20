#!/bin/bash
set -euo pipefail

# PHP-FPM 8.5 target
PHPFPM="/opt/alt/php-fpm85"

PHPBIN="${PHPFPM}/usr/bin/php"
PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
IMAGICK_VERSION="3.8.1"

if [ ! -x "${PHPCONFIG}" ]; then
    echo "Skipping Imagick: php-config not found (${PHPCONFIG})"
    exit 0
fi

echo "Installing prerequisites..."
dnf -y install ImageMagick ImageMagick-devel ImageMagick-perl pkgconfig

cd /usr/local/src
rm -rf imagick-* imagick.tgz

echo "Downloading imagick-${IMAGICK_VERSION}..."
wget "https://pecl.php.net/get/imagick-${IMAGICK_VERSION}.tgz" -O imagick.tgz

tar -xf imagick.tgz
cd "imagick-${IMAGICK_VERSION}"

echo "phpize..."
${PHPFPM}/usr/bin/phpize

echo "Configuring..."
./configure --with-php-config=${PHPCONFIG}

echo "Compiling..."
make -j"$(nproc)" && make install

EXTDIR="$(${PHPCONFIG} --extension-dir)"

if [ -e "${EXTDIR}/imagick.so" ]; then
    echo "Creating imagick.ini"
    echo "extension=imagick.so" > "${PHPINIDIR}/imagick.ini"
    echo "Imagick installation OK."
else
    echo "ERROR: imagick.so missing: ${EXTDIR}/imagick.so"
    exit 1
fi
