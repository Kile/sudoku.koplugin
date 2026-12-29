#!/bin/sh
# Runs the plugin in the real KOReader, at Colorsoft size, in your browser.
# Needs Docker. Ctrl-C stops it. Progress is kept between runs, apart from the Kindle's.
set -e
VERSION=v2026.07.1
PORT=${PORT:-8377}
HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$HERE/../.." && pwd)
CACHE=$HOME/.cache/sudoku-koplugin-dev
case $(uname -m) in arm64|aarch64) ARCH=arm64 ;; *) ARCH=x86_64 ;; esac

mkdir -p "$CACHE/ko" "$CACHE/simulator/patches"
if [ ! -f "$CACHE/ko/lib/koreader/reader.lua" ]; then
    echo "Downloading KOReader $VERSION..."
    curl -fL "https://github.com/koreader/koreader/releases/download/$VERSION/koreader-linux-$ARCH-$VERSION.tar.xz" -o "$CACHE/ko.tar.xz"
    tar -xJf "$CACHE/ko.tar.xz" -C "$CACHE/ko"
fi
cp "$HERE/2-sudoku-dev.lua" "$CACHE/simulator/patches/"
[ -f "$CACHE/simulator/settings.reader.lua" ] || echo 'return { ["color_rendering"] = true }' > "$CACHE/simulator/settings.reader.lua"

if ! docker info >/dev/null 2>&1; then
    echo "Starting Docker..."
    [ "$(uname)" = Darwin ] && open -ga Docker
    i=0
    until docker info >/dev/null 2>&1; do
        i=$((i + 1)); [ $i -gt 60 ] && { echo "Docker isn't running."; exit 1; }
        sleep 1
    done
fi
SHELF=
if [ -n "$BOOKSHELF" ]; then
    [ -f "$BOOKSHELF/main.lua" ] || { echo "No Bookshelf plugin at $BOOKSHELF"; exit 1; }
    SHELF=$(cd "$BOOKSHELF" && pwd)
fi
docker build -q -t sudoku-simulator - < "$HERE/Dockerfile" >/dev/null
docker rm -f sudoku-simulator >/dev/null 2>&1 || true
echo "Open http://localhost:$PORT/vnc.html?autoconnect=1&resize=scale&reconnect=1"
exec docker run --rm --init --name sudoku-simulator -p "127.0.0.1:$PORT:6080" \
    -v "$CACHE/ko/lib/koreader:/ko" -v "$PLUGIN:/ko/plugins/sudoku.koplugin:ro" -v "$CACHE/simulator:/home/ko" \
    ${SHELF:+-v "$SHELF:/ko/plugins/bookshelf.koplugin:ro"} \
    -e KO_HOME=/home/ko -e LC_ALL=C.UTF-8 -e DISPLAY=:9 -e TZ="$(readlink /etc/localtime | sed 's#.*zoneinfo/##')" \
    -e EMULATE_READER_W=1264 -e EMULATE_READER_H=1680 -e EMULATE_READER_DPI=300 sudoku-simulator \
    sh -c 'Xvfb :9 -screen 0 1264x1680x24 >/dev/null 2>&1 & sleep 1
        x11vnc -display :9 -localhost -nopw -forever -shared -quiet >/dev/null 2>&1 &
        websockify --web /usr/share/novnc 6080 localhost:5900 >/dev/null 2>&1 &
        cd /ko; while true; do ./luajit reader.lua /tmp; echo "KOReader closed, starting it again"; sleep 1; done'
