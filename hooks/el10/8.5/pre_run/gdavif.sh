#!/bin/bash

# libavif for PHP GD AVIF support (--with-avif).
# Pre-scripts run before the selector installs its build dependencies, so get cmake here
# (EL7: cmake3, the plain cmake is 2.8 and too old; EL8/EL9: cmake is 3.x and there is no cmake3).
CMAKE=$(command -v cmake3 || true)
if [ -z "$CMAKE" ]; then
	if [ -x /usr/bin/dnf ]; then
		dnf -y install cmake gcc gcc-c++ make
		CMAKE=$(command -v cmake)
	else
		yum -y install cmake3 gcc gcc-c++ make
		CMAKE=$(command -v cmake3)
	fi
fi
cd /usr/local/src
rm -rf master* libavif-* build-dir
wget https://static.cdn-cwp.com/files/php/addons/libavif-0.11.1.zip
unzip -q libavif-0.11.1
mkdir build-dir
cd build-dir
# Install into /usr so pkg-config (PHP configure) and the runtime linker find it without extra paths;
# a /usr/local install was not found by configure ("libavif >= 0.8.2 ... not met").
$CMAKE ../libavif-0.11.1 -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib64 -DCMAKE_BUILD_TYPE=Release
make -j"$(nproc)"
make install
ldconfig
