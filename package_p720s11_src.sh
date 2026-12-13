#!/usr/bin/env bash
# 全部模块从源码编出；vendor_dlkm 只带编出来的模块，modules.load 与内容一一对应
set -e
cd "$(dirname "$0")"
OUT=${OUT:-../ums9230-out}
DUMP=${DUMP:-/home/twodays/AOSP/device_dump}
IMGDIR=${IMGDIR:-/home/twodays/AOSP/ums9230-images}
export PATH=/home/twodays/AOSP/LineageOS-23/out/host/linux-x86/bin:/home/twodays/AOSP/LineageOS-23/prebuilts/clang/host/linux-x86/clang-r563880c/bin:$PATH
KREL=$(make -s -C . O="$OUT" ARCH=arm64 LOCALVERSION= kernelrelease 2>/dev/null)
STAGE=$IMGDIR/work/src
rm -rf "$STAGE"; mkdir -p "$STAGE/lib/modules/$KREL"

echo "== 1. boot.img =="
rm -rf "$IMGDIR/work/boot"; mkdir -p "$IMGDIR/work/boot"
unpack_bootimg --boot_img "$DUMP/boot_a.img" --out "$IMGDIR/work/boot" >/dev/null
mkbootimg --header_version 4 --os_version 13.0.0 --os_patch_level 2024-04 \
          --kernel "$OUT/arch/arm64/boot/Image" --ramdisk "$IMGDIR/work/boot/ramdisk" \
          --output "$IMGDIR/p720s11-ums9230-boot.img"
truncate -s 67108864 "$IMGDIR/p720s11-ums9230-boot.img"
echo "   $(stat -c%s "$IMGDIR/p720s11-ums9230-boot.img") 字节"

echo "== 2. 收集模块 =="
: > /tmp/shipped.txt
while IFS= read -r m; do
    src=""
    for c in $(find "$OUT/bsp_modules" -name "$m.ko" 2>/dev/null) $(find "$OUT" -name "$m.ko" -not -path "*/bsp_modules/*" -not -path "*/mali_test/*" -not -path "*/work/*" 2>/dev/null); do
        [ -f "$c" ] && { src=$c; break; }
    done
    [ -z "$src" ] && continue
    cp -f "$src" "$STAGE/lib/modules/$KREL/$m.ko"
    aarch64-linux-gnu-strip --strip-debug "$STAGE/lib/modules/$KREL/$m.ko" 2>/dev/null || true
    echo "$m" >> /tmp/shipped.txt
done < /tmp/want.txt
for extra in snd-soc-sprd-codec-aw87xxx; do
    src=$(find "$OUT/bsp_modules" -name "$extra.ko" 2>/dev/null | head -1)
    [ -n "$src" ] && { cp -f "$src" "$STAGE/lib/modules/$KREL/$extra.ko"; aarch64-linux-gnu-strip --strip-debug "$STAGE/lib/modules/$KREL/$extra.ko" 2>/dev/null || true; echo "$extra" >> /tmp/shipped.txt; }
done
echo "   $(wc -l < /tmp/shipped.txt) 个模块"

echo "== 3. depmod + modules.load =="
depmod -b "$STAGE" "$KREL" 2>/dev/null || true
cp /tmp/shipped.txt "$STAGE/lib/modules/modules.load"
echo "== 4. 打包 =="
FC=$IMGDIR/work/file_contexts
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
SZ=$(stat -c%s "$IMGDIR/p720s11-ums9230-vendor_dlkm.img")
echo "   $SZ 字节 / 分区 8560640"
[ "$SZ" -le 8560640 ] || { echo "!! 超出分区"; exit 1; }
fsck.erofs "$IMGDIR/p720s11-ums9230-vendor_dlkm.img" && echo "   erofs OK"
sha256sum "$IMGDIR"/p720s11-ums9230-*.img
