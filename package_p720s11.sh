#!/usr/bin/env bash
# 用 ums9230 基线编出来的内核和模块，打成 P720S11 可刷的 boot.img / vendor_dlkm.img
set -e
cd "$(dirname "$0")"
OUT=${OUT:-../ums9230-out}
DUMP=${DUMP:-/home/twodays/AOSP/device_dump}
IMGDIR=${IMGDIR:-/home/twodays/AOSP/ums9230-images}
export PATH=/home/twodays/AOSP/LineageOS-23/out/host/linux-x86/bin:$PATH
WORK=$IMGDIR/work
mkdir -p "$IMGDIR" "$WORK"

[ -f "$OUT/arch/arm64/boot/Image" ] || { echo "缺少 Image"; exit 1; }

echo "== 1. boot.img =="
rm -rf "$WORK/boot"; mkdir -p "$WORK/boot"
unpack_bootimg --boot_img "$DUMP/boot_a.img" --out "$WORK/boot" >/dev/null
mkbootimg --header_version 4 --os_version 13.0.0 --os_patch_level 2024-04 \
          --kernel "$OUT/arch/arm64/boot/Image" \
          --ramdisk "$WORK/boot/ramdisk" \
          --output "$IMGDIR/p720s11-ums9230-boot.img"
truncate -s 67108864 "$IMGDIR/p720s11-ums9230-boot.img"
echo "   $(stat -c%s "$IMGDIR/p720s11-ums9230-boot.img") 字节"

echo "== 2. vendor_dlkm.img =="
STAGE=$WORK/vd
rm -rf "$STAGE"
fsck.erofs --extract="$STAGE" "$DUMP/vendor_dlkm.img" >/dev/null 2>&1
before=$(ls "$STAGE"/lib/modules/*.ko | wc -l)

replaced=0; added=0
for built in $(find "$OUT/bsp_modules" "$OUT/drivers" -name '*.ko' 2>/dev/null); do
    name=$(basename "$built")
    tgt="$STAGE/lib/modules/$name"
    tmp=$(mktemp)
    cp -f "$built" "$tmp"
    ( aarch64-linux-gnu-strip --strip-debug "$tmp" 2>/dev/null || llvm-strip --strip-debug "$tmp" 2>/dev/null || true )
    if [ -f "$tgt" ]; then cp -f "$tmp" "$tgt"; replaced=$((replaced+1)); else cp -f "$tmp" "$tgt"; added=$((added+1)); fi
    chmod 644 "$tgt"; rm -f "$tmp"
done
echo "   替换 $replaced 个，新增 $added 个，总数 $(ls "$STAGE"/lib/modules/*.ko | wc -l)（原 $before）"

FC="$WORK/file_contexts"
cat > "$FC" <<'EOT'
/(vendor_dlkm|vendor/vendor_dlkm|system/vendor/vendor_dlkm)(/.*)?	u:object_r:vendor_file:s0
/(vendor_dlkm|vendor/vendor_dlkm|system/vendor/vendor_dlkm)/etc(/.*)?	u:object_r:vendor_configs_file:s0
EOT
find "$STAGE" -type d -exec chmod 755 {} \;
find "$STAGE" -type f -exec chmod 644 {} \;
rm -f "$IMGDIR/p720s11-ums9230-vendor_dlkm.img"
mkfs.erofs -b 4096 -zlz4hc,9 --all-root -T 1712768737 \
    -U df370144-e703-4f5f-a8db-6ade567482e3 -E ^xattr-name-filter \
    --mount-point /vendor_dlkm --file-contexts="$FC" \
    "$IMGDIR/p720s11-ums9230-vendor_dlkm.img" "$STAGE" >/dev/null
echo "   $(stat -c%s "$IMGDIR/p720s11-ums9230-vendor_dlkm.img") 字节"

echo "== 3. 校验 =="
fsck.erofs "$IMGDIR/p720s11-ums9230-vendor_dlkm.img" && echo "   erofs OK"
echo "   ramdisk 与 stock 一致: $(cmp -s "$WORK/boot/ramdisk" <(unpack_bootimg --boot_img "$DUMP/boot_a.img" --out "$WORK/chk" >/dev/null 2>&1; cat "$WORK/chk/ramdisk") && echo yes || echo no)"
sha256sum "$IMGDIR"/p720s11-ums9230-*.img
