#!/bin/bash
set -euo pipefail

echo ""
echo "=== mcrypt.sh ==="
echo "MCRYPT extension is not supported for PHP 8.5."
echo "Skipping mcrypt installation."

# PHP-FPM 8.5 target
PHPFPM="/opt/alt/php-fpm85"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm85 found. Exiting."
    exit 0
fi

PHPINIDIR="${PHPFPM}/usr/php/php.d"

# Remove old/broken INI if exists
if [ -f "${PHPINIDIR}/mcrypt.ini" ]; then
    echo "Removing existing mcrypt.ini (not supported on PHP 8.5)"
    rm -f "${PHPINIDIR}/mcrypt.ini"
fi

echo "Mcrypt skipped successfully."
exit 0
