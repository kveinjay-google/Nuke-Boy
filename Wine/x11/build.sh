#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p headers built
cd headers
apt-get download libx11-dev libxext-dev libxi-dev libxrender-dev libxfixes-dev libxcursor-dev libxinerama-dev libxrandr-dev libgl-dev libglu1-mesa-dev libglx-dev x11proto-dev libglvnd-dev libegl-dev
sha256sum -c ../debs.sha256
for n in *.deb; do dpkg-deb -x "$n" .;done

cd ..
for item in X11:libX11.so.6.4.0 X11ext:libXext.so.6 Xcursor:libXcursor.so.1 Xinerama:libXinerama.so.1 Xinput2:libXi.so.6.1.0 Xrandr:libXrandr.so.2 Xrenderer:libXrender.so.1; do
 c=${item%:*}
 lib=${item#*:}
 i686-linux-gnu-gcc -c -Iheaders/usr/include -Wall -Werror -Wno-return-type -fpic -m32 -march=i586 */"$c.c" -o "built/$c.o"
 i686-linux-gnu-gcc -Wl,-soname,"$lib" -shared -m32 -o "built/$lib" "built/$c.o"
done
sha256sum built/*.so.*
