#!/bin/bash
#
# Builds a self-contained, universal (arm64 + x86_64) sstpc binary.
#
# OpenSSL and libevent are compiled from source as static libraries for each
# architecture and linked into sstpc, so the result depends only on system
# libraries. Both architectures are cross-compiled with clang -arch, so neither
# Rosetta nor a second Homebrew install is needed.
#
# Usage: build.sh [build|clean]   (Xcode's legacy target passes $(ACTION),
#                                  which is empty for a normal build)
#
# Output: iSstp/sstpc (copied into the app bundle by Xcode)

set -euo pipefail

# Xcode exports every build setting into the environment of a legacy target.
# Some of them (CC, LD, CFLAGS, ARCHS, ...) confuse autoconf/OpenSSL, so start
# from a clean environment.
if [ -z "${ISSTP_CLEAN_ENV:-}" ]; then
    exec /usr/bin/env -i \
        ISSTP_CLEAN_ENV=1 \
        HOME="$HOME" \
        PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
        ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} \
        /bin/bash "$0" "$@"
fi

cd "$(dirname "${BASH_SOURCE[0]}")"

SSTP_VERSION=1.0.20
SSTP_URL=https://gitlab.com/sstp-project/sstp-client/-/releases/${SSTP_VERSION}/downloads/dist-gzip/sstp-client-${SSTP_VERSION}.tar.gz
SSTP_SHA256=6c84b6cdcc21ebea6daeb8c5356dcdfd8681f4981a734f8485ed0b31fc30aadd

OPENSSL_VERSION=3.5.9
OPENSSL_URL=https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz
OPENSSL_SHA256=603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a

LIBEVENT_VERSION=2.1.13
LIBEVENT_URL=https://github.com/libevent/libevent/releases/download/release-${LIBEVENT_VERSION}-stable/libevent-${LIBEVENT_VERSION}-stable.tar.gz
LIBEVENT_SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c

export MACOSX_DEPLOYMENT_TARGET=12.0
ARCHS=(arm64 x86_64)

HERE=$PWD
WORK=$HERE/.build
OUT=$HERE/../sstpc
STAMP="sstp-client=$SSTP_VERSION openssl=$OPENSSL_VERSION libevent=$LIBEVENT_VERSION archs=${ARCHS[*]} min=$MACOSX_DEPLOYMENT_TARGET"
JOBS=$(sysctl -n hw.ncpu)

log() { printf '==> %s\n' "$*"; }

case "${1:-build}" in
    ""|build|install) ;;
    clean)
        log "Removing $WORK and $OUT"
        rm -rf "$WORK" "$OUT"
        exit 0
        ;;
    *)
        echo "usage: $0 [build|clean]" >&2
        exit 2
        ;;
esac

if [ -x "$OUT" ] && [ "$(cat "$WORK/stamp" 2>/dev/null)" = "$STAMP" ]; then
    log "sstpc is up to date ($STAMP)"
    exit 0
fi

command -v pkg-config >/dev/null || {
    echo "error: pkg-config is required (brew install pkgconf)" >&2
    exit 1
}

# fetch <url> <sha256> -> prints the path of the verified tarball
fetch() {
    local url=$1 sha=$2 file
    file=$WORK/downloads/$(basename "$url")
    mkdir -p "$WORK/downloads"
    if ! echo "$sha  $file" | shasum -a 256 -c --status 2>/dev/null; then
        log "Downloading $url" >&2
        curl -fsSL --retry 3 -o "$file.part" "$url"
        echo "$sha  $file.part" | shasum -a 256 -c --status || {
            echo "error: checksum mismatch for $url" >&2
            rm -f "$file.part"
            exit 1
        }
        mv "$file.part" "$file"
    fi
    echo "$file"
}

# unpack <tarball> <dir>
unpack() {
    rm -rf "$2"
    mkdir -p "$2"
    tar xzf "$1" --strip-components=1 -C "$2"
}

openssl_tgz=$(fetch "$OPENSSL_URL" "$OPENSSL_SHA256")
libevent_tgz=$(fetch "$LIBEVENT_URL" "$LIBEVENT_SHA256")
sstp_tgz=$(fetch "$SSTP_URL" "$SSTP_SHA256")

for arch in "${ARCHS[@]}"; do
    case $arch in
        arm64)  host=aarch64-apple-darwin ;;
        x86_64) host=x86_64-apple-darwin ;;
    esac

    dir=$WORK/$arch
    prefix=$dir/prefix
    cflags="-arch $arch -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET -O2"
    rm -rf "$dir"
    mkdir -p "$dir"

    log "[$arch] OpenSSL $OPENSSL_VERSION"
    unpack "$openssl_tgz" "$dir/openssl"
    (
        cd "$dir/openssl"
        # OpenSSL's own config is only used by sstpc for TLS defaults; the CA
        # bundle is passed to sstpc explicitly (--ca-cert /etc/ssl/cert.pem).
        ./Configure "darwin64-$arch-cc" no-shared no-tests no-docs no-apps no-module \
            --prefix="$prefix" --libdir=lib --openssldir=/private/etc/ssl \
            -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET
        make -j"$JOBS" build_libs
        make install_dev
    ) > "$dir/openssl.log" 2>&1 || { tail -40 "$dir/openssl.log"; exit 1; }

    log "[$arch] libevent $LIBEVENT_VERSION"
    unpack "$libevent_tgz" "$dir/libevent"
    (
        cd "$dir/libevent"
        ./configure --host=$host --prefix="$prefix" \
            --disable-shared --enable-static \
            --disable-openssl --disable-samples --disable-libevent-regress \
            --disable-debug-mode \
            CFLAGS="$cflags"
        make -j"$JOBS"
        make install
    ) > "$dir/libevent.log" 2>&1 || { tail -40 "$dir/libevent.log"; exit 1; }

    log "[$arch] sstp-client $SSTP_VERSION"
    unpack "$sstp_tgz" "$dir/sstp-client"
    (
        cd "$dir/sstp-client"
        # Only our static prefix is visible to pkg-config, so nothing leaks in
        # from Homebrew. --disable-shared makes libsstp_api static as well.
        PKG_CONFIG_PATH="$prefix/lib/pkgconfig" \
        PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" \
        ./configure --host=$host \
            --disable-shared --enable-static \
            --disable-ppp-plugin \
            --disable-silent-rules \
            --with-runtime-dir=/var/run/sstpc \
            --with-system-ca-path=/etc/ssl/certs \
            --with-openssl="$prefix" \
            CFLAGS="$cflags -I$prefix/include" \
            LDFLAGS="-arch $arch -L$prefix/lib"
        make -j"$JOBS"
    ) > "$dir/sstp-client.log" 2>&1 || { tail -40 "$dir/sstp-client.log"; exit 1; }
done

log "Creating universal binary"
slices=()
for arch in "${ARCHS[@]}"; do
    slices+=("$WORK/$arch/sstp-client/src/sstpc")
done
lipo -create -output "$WORK/sstpc" "${slices[@]}"
# Stripping invalidates the linker's ad-hoc signature, and arm64 code must be
# signed to run, so sign again afterwards.
strip "$WORK/sstpc"
codesign --force --sign - "$WORK/sstpc"

# The binary must only depend on libraries that ship with macOS.
if otool -L "$WORK/sstpc" | grep -E '^[[:space:]]' | grep -vE '^[[:space:]]+/(usr/lib|System/Library)/' | grep -q .; then
    echo "error: sstpc links against non-system libraries:" >&2
    otool -L "$WORK/sstpc" >&2
    exit 1
fi

"$WORK/sstpc" --version || true
lipo -info "$WORK/sstpc"

cp "$WORK/sstpc" "$OUT"
echo "$STAMP" > "$WORK/stamp"
log "Wrote $OUT"
