# CWP PHP Builder

Előkészített könyvtárszerkezet AlmaLinux 9 és 10, valamint PHP 8.4, 8.5 és 8.6 számára. Ebben a fázisban nincs futtatható telepítő vagy automatikus import.

## A mentések bemásolása

A saját, ellenőrzött mentéseket használd. A CWP éjszakai frissítése által módosított állományokat külön hasonlítsd össze velük. Az alábbi példák az EL9 és PHP 8.5 pároshoz tartoznak.

| Hely | Tartalom |
| --- | --- |
| `hooks/el9/8.5/pre_run/` | gdavif.sh, imap-setup.sh, sodium.sh |
| `hooks/el9/8.5/external_modules/` | pspell.sh, imap-setup.sh, imagick.sh, memcache.sh, redis.sh, opcache.sh, apcu.sh |
| `config/el9/8.5/` | Saját configure beállítások, például php85.conf |
| `builders/` | A saját fordítóscriptek, például build-php-fpm85-el9.sh |
| `templates/` | Személyes adatoktól megtisztított PHP, FPM, systemd és Monit sablonok |

A két imap-setup.sh külön fázishoz tartozik. Tartsd meg mindkettőt a megfelelő helyen. Az EL10 fájlok az el10 ág alá kerülnek. Csak az ismert célverzióhoz másolj be fájlokat. A többi könyvtár maradhat üresen.

A globális PCRE2-t telepítő php85.sh nem része a tervezett előkészítésnek. A cél a PHP saját PCRE2-je és a rendszer OpenSSL 3 könyvtára. A generált php85_pre.conf és php85_external.conf nem szükséges.

A .gitkeep fájlok biztosítják, hogy klónozáskor az üres könyvtárak is létrejöjjenek. Ne commitolj éles poolokat, jelszavakat, kulcsokat vagy hitelesítő adatokat tartalmazó URL-eket.
