#!/bin/bash
set -euo pipefail

PCRE2_VERSION="10.47"

rm -Rf /usr/local/src/pcre2.tar.bz2 /usr/local/src/pcre2.tar.gz /usr/local/src/pcre2.zip /usr/local/src/pcre2* 2> /dev/null
cd /usr/local/src
wget "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-${PCRE2_VERSION}/pcre2-${PCRE2_VERSION}.tar.bz2" -O pcre2.tar.bz2
tar -xjf pcre2.tar.bz2
cd "pcre2-${PCRE2_VERSION}"
./configure --enable-jit
make -j"$(nproc)" && make install
