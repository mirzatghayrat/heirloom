#!/bin/zsh
# Fetches and builds the tools Heirloom carries for the home host, into build/host-tools/out:
#   python/        python-build-standalone (install_only)
#   bin/ffmpeg     bin/ffprobe   (LGPL, VideoToolbox, no network protocols)
#   bin/smartctl
#   exiftool/      exiftool script + lib (runs on /usr/bin/perl)
# Every download must match the SHA-256 in scripts/host-tools.lock, or the script stops with
# exit 1 naming the tool. Matching downloads are cached in build/host-tools/cache.
#   --fetch-only   download and check, build nothing (used by the tests)
set -euo pipefail
ROOT="${0:A:h:h}"
LOCK="${HOST_TOOLS_LOCK:-$ROOT/scripts/host-tools.lock}"
DIR="${HOST_TOOLS_DIR:-$ROOT/build/host-tools}"
CACHE="$DIR/cache"; OUT="$DIR/out"; WORK="$DIR/work"
MIN_MACOS=15.0
mkdir -p "$CACHE"

sha() { shasum -a 256 "$1" | cut -c1-64 }

# fetch NAME VERSION URL SHA -> prints the cached path
fetch() {
    local name=$1 version=$2 url=$3 want=$4 file="$CACHE/$1-$2"
    if [[ -f "$file" ]]; then
        if [[ "$(sha "$file")" == "$want" ]]; then print -r -- "$file"; return 0; fi
        rm -f "$file"
        print -u2 "$name $version: the cached download does not match the lock (removed)."
        return 1
    fi
    curl -fsSL --retry 2 --max-time 900 -o "$file.part" "$url" || { rm -f "$file.part"; print -u2 "$name $version: download failed."; return 1 }
    local got="$(sha "$file.part")"
    if [[ "$got" != "$want" ]]; then
        rm -f "$file.part"
        print -u2 "$name $version: download does not match the lock (got $got)."
        return 1
    fi
    mv "$file.part" "$file"
    print -r -- "$file"
}

build_python() {   # $1 = archive
    setopt local_options null_glob
    rm -rf "$OUT/python"; mkdir -p "$OUT"
    tar -xzf "$1" -C "$OUT"   # unpacks to python/
    # Not needed to run the service; keeps the bundle smaller.
    rm -rf "$OUT/python/lib/python3."*/test "$OUT/python/lib/python3."*/idlelib \
           "$OUT/python/lib/python3."*/tkinter "$OUT/python/lib/python3."*/turtledemo \
           "$OUT/python/lib/python3."*/ensurepip "$OUT/python/share" "$OUT/python/include"
    rm -f "$OUT/python/lib/libtcl"* "$OUT/python/lib/libtk"*
    rm -rf "$OUT/python/lib/tcl"* "$OUT/python/lib/tk"* "$OUT/python/lib/itcl"* "$OUT/python/lib/thread"*
    find "$OUT/python" -name __pycache__ -type d -prune -exec rm -rf {} +
}

build_ffmpeg() {   # $1 = archive, $2 = version
    [[ -x "$OUT/bin/ffmpeg" && "$(cat "$OUT/bin/.ffmpeg-version" 2>/dev/null)" == "$2" ]] && return 0
    rm -rf "$WORK/ffmpeg"; mkdir -p "$WORK/ffmpeg" "$OUT/bin"
    tar -xJf "$1" -C "$WORK/ffmpeg" --strip-components 1
    ( cd "$WORK/ffmpeg"
      # --disable-autodetect keeps anything installed on the build Mac (Homebrew) out;
      # only Apple's own frameworks and libraries are linked.
      ./configure --prefix=/opt/heirloom-ffmpeg --disable-autodetect --disable-gpl --disable-nonfree \
          --disable-doc --disable-ffplay --disable-network --disable-debug \
          --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --enable-iconv \
          --extra-cflags="-mmacosx-version-min=$MIN_MACOS" --extra-ldflags="-mmacosx-version-min=$MIN_MACOS" --extra-libs=-liconv \
          > "$WORK/ffmpeg-configure.log" 2>&1 || { tail -20 "$WORK/ffmpeg-configure.log" >&2; exit 1 }
      make -j"$(sysctl -n hw.ncpu)" ffmpeg ffprobe > "$WORK/ffmpeg-make.log" 2>&1 || { tail -20 "$WORK/ffmpeg-make.log" >&2; exit 1 } )
    cp "$WORK/ffmpeg/ffmpeg" "$WORK/ffmpeg/ffprobe" "$OUT/bin/"
    strip -x "$OUT/bin/ffmpeg" "$OUT/bin/ffprobe"
    print -n "$2" > "$OUT/bin/.ffmpeg-version"
}

build_smartctl() { # $1 = archive, $2 = version
    [[ -x "$OUT/bin/smartctl" && "$(cat "$OUT/bin/.smartctl-version" 2>/dev/null)" == "$2" ]] && return 0
    rm -rf "$WORK/smart"; mkdir -p "$WORK/smart" "$OUT/bin"
    tar -xzf "$1" -C "$WORK/smart" --strip-components 1
    ( cd "$WORK/smart"
      CFLAGS="-mmacosx-version-min=$MIN_MACOS" CXXFLAGS="-mmacosx-version-min=$MIN_MACOS" \
      LDFLAGS="-mmacosx-version-min=$MIN_MACOS" ./configure --without-libsystemd --without-selinux \
          > "$WORK/smart-configure.log" 2>&1 || { tail -20 "$WORK/smart-configure.log" >&2; exit 1 }
      make -j"$(sysctl -n hw.ncpu)" smartctl > "$WORK/smart-make.log" 2>&1 || { tail -20 "$WORK/smart-make.log" >&2; exit 1 } )
    cp "$WORK/smart/smartctl" "$OUT/bin/"; strip -x "$OUT/bin/smartctl"
    print -n "$2" > "$OUT/bin/.smartctl-version"
}

build_exiftool() { # $1 = archive
    rm -rf "$OUT/exiftool" "$WORK/exiftool"; mkdir -p "$WORK/exiftool" "$OUT/exiftool"
    tar -xzf "$1" -C "$WORK/exiftool" --strip-components 1
    cp "$WORK/exiftool/exiftool" "$OUT/exiftool/exiftool"
    cp -R "$WORK/exiftool/lib" "$OUT/exiftool/lib"
    cp "$WORK/exiftool/README" "$OUT/exiftool/README" 2>/dev/null || true
}

failed=0
while read -r name version url want kind; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    file="$(fetch "$name" "$version" "$url" "$want")" || { failed=1; continue }
    [[ " $* " == *" --fetch-only "* ]] && continue
    case "$kind" in
        python)   build_python "$file" ;;
        ffmpeg)   build_ffmpeg "$file" "$version" ;;
        smartctl) build_smartctl "$file" "$version" ;;
        exiftool) build_exiftool "$file" ;;
        *) print -u2 "$name: unknown kind $kind"; failed=1 ;;
    esac
done < "$LOCK"
exit $failed
