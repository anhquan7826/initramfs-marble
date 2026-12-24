#!/usr/bin/env bash
set -eu

SRC=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
KDIR=${KDIR:-$SRC/../linux-kernel-marble}
CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
OUT=${OUT:-$SRC/initramfs}
JOBS=${JOBS:-$(nproc)}
COMPRESS=${COMPRESS:-zstd}
ROOTFS=${ROOTFS:-}
STAGE=$SRC/.build/rootfs

usage() {
  echo "KDIR=<kernel source> CROSS_COMPILE=<prefix> JOBS=<n> OUT=<file> COMPRESS=zstd|gzip ROOTFS=<rootfs dir> $0"
}

case "$COMPRESS" in
  zstd) compressor="zstd -q -c" ;;
  gzip) compressor="gzip -9c" ;;
  *) usage >&2; exit 1 ;;
esac

rm -rf "$STAGE"
mkdir -p "$STAGE/usr/bin" "$STAGE/usr/lib" "$STAGE/hooks" "$STAGE/dev" "$STAGE/proc" "$STAGE/sys" "$STAGE/run" "$STAGE/sysroot" "$STAGE/tmp" "$STAGE/etc" "$STAGE/boot"
ln -s usr/bin "$STAGE/bin"
ln -s usr/bin "$STAGE/sbin"
ln -s usr/lib "$STAGE/lib"
ln -s bin "$STAGE/usr/sbin"

install -m 755 "$SRC/busybox" "$STAGE/usr/bin/busybox"
applets=(
  sh
  ash
  mount
  umount
  blkid
  sleep
  mkdir
  cat
  modprobe
  switch_root
  ln
  dmesg
  sync
  halt
  reboot
  poweroff
  ifconfig
  route
  telnetd
  killall
  pidof
  ls
  head
  nc
)
for applet in "${applets[@]}"; do
  ln -sf busybox "$STAGE/usr/bin/$applet"
done
install -m 755 "$SRC/init" "$STAGE/init"
cp "$SRC/modules.list" "$STAGE/modules.list"
for hook in "$SRC"/hooks/*; do
  [ -f "$hook" ] || continue
  install -m 755 "$hook" "$STAGE/hooks/$(basename "$hook")"
done

if [ -d "$SRC/firmware" ]; then
  mkdir -p "$STAGE/usr/lib/firmware"
  cp -a "$SRC/firmware"/. "$STAGE/usr/lib/firmware"/
fi

if [ ! -f "$KDIR/.config" ]; then
  echo "ERROR: Kernel hasn't been built. Please build kernel first!"
  exit 1
fi
make -C "$KDIR" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 modules_install
if [ -n "$ROOTFS" ]; then
  make -C "$KDIR" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" INSTALL_MOD_PATH="$ROOTFS" INSTALL_MOD_STRIP=1 modules_install
fi
moddir=$(find "$STAGE/lib/modules" -mindepth 1 -maxdepth 1 -type d | head -n 1)
find "$moddir" -type f -name '*.ko.zst' -exec sh -c '
  for f do
    zstd -q -d -f "$f" -o "${f%.zst}"
    rm -f "$f"
  done
' sh {} +
for f in "$moddir"/modules.dep "$moddir"/modules.alias "$moddir"/modules.builtin; do
  [ -f "$f" ] || continue
  sed -i 's/\.ko\.zst/.ko/g' "$f"
done

(cd "$STAGE" && find . -print0 | cpio -0 -o -H newc -R 0:0 --quiet) | $compressor > "$OUT"
echo "wrote $OUT ($(stat -c %s "$OUT") bytes)"
