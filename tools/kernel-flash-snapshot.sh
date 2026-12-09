#!/bin/bash
# tools/kernel-flash-snapshot.sh: rebuilds, from the tablet itself, what tools/kernel-flash.sh needs
# of the ROM build that is installed, for when the tree's out/ of that build is gone or belongs to
# another build.
# Copies into build_output/kernel-flash/out-<ro.build.date.utc>/out/target/product/gta4xl/:
# the partitions boot, dtbo, vbmeta and recovery and the logical partitions system, vendor,
# product, system_ext and odm (each checked against a SHA-256 taken on the tablet),
# system/build.prop and the boot fingerprint (from boot's AVB footer); the tools come through
# links to the Android tree's external/ and system/ (SRC_TREE, default src).
# Then it proves the copy: the kernel taken out of the boot copy is packed again with
# `tools/kernel-flash.sh pack`, and the boot and vbmeta images that come out must equal the tablet's
# partitions byte for byte (vbmeta up to its length, zeros after it). Only then use it:
#   SRC=build_output/kernel-flash/out-<build> tools/kernel-flash.sh flash IMAGE
# Reads the tablet only (root adb). About 2.5 GB. SERIAL names the device (default: the only
# attached device, which must be a gta4xl).
set -euo pipefail
cd "$(dirname "$0")/.."
S=${SERIAL:-$(adb devices | awk 'NR > 1 && $2 == "device" {print $1}')}
case "$(printf '%s\n' "$S" | grep -c . || true)" in
    1) ;;
    0) echo "!!! adb sees no device (USB debugging on, this computer allowed?)"; exit 1 ;;
    *) echo "!!! Several adb devices ($(echo $S)) - choose one with SERIAL=<serial>"; exit 1 ;;
esac
SRC_TREE=${SRC_TREE:-src}
a() { adb -s "$S" shell "$@" < /dev/null | tr -d '\r'; }
[ -f "$SRC_TREE/external/avb/avbtool.py" ] && [ -f "$SRC_TREE/system/tools/mkbootimg/mkbootimg.py" ] ||
    { echo "!!! $SRC_TREE has no avbtool or mkbootimg"; exit 1; }
adb -s "$S" root >/dev/null 2>&1 || true
sleep 2
adb -s "$S" wait-for-device
[ "$(a id -u)" = 0 ] || { echo "!!! adb is not root (Developer options -> Rooted debugging)"; exit 1; }
[ "$(a getprop ro.product.device)" = gta4xl ] || { echo "!!! $S is not a gta4xl"; exit 1; }
B=$(a getprop ro.build.date.utc)
D=build_output/kernel-flash/out-$B
O=$D/out/target/product/gta4xl
W=build_output/kernel-flash
echo ">>> tablet: build $B ($(a getprop ro.lineage.version)), kernel $(a uname -r) -> $D"
mkdir -p "$O/system"
ln -sfn "$(realpath "$SRC_TREE/external")" "$D/external"
ln -sfn "$(realpath "$SRC_TREE/system")" "$D/system"

dump() {   # name device; a copy from an earlier run that still matches is kept
    local want have
    want=$(a "sha256sum $2" | cut -c1-64)
    if [ -s "$O/$1.img" ] && [ "$(sha256sum "$O/$1.img" | cut -c1-64)" = "$want" ]; then
        echo ">>> $1: kept from an earlier run"; return
    fi
    adb -s "$S" exec-out "dd if=$2 bs=1M 2>/dev/null" > "$O/$1.img"
    have=$(sha256sum "$O/$1.img" | cut -c1-64)
    [ "$want" = "$have" ] || { echo "!!! $1: the copy differs from $2"; exit 1; }
    echo ">>> $1: $(stat -c %s "$O/$1.img") bytes"
}
for p in boot dtbo vbmeta recovery; do dump "$p" "/dev/block/by-name/$p"; done
for p in system vendor product system_ext odm; do dump "$p" "/dev/block/mapper/$p"; done
adb -s "$S" pull /system/build.prop "$O/system/build.prop" >/dev/null
[ "$(sed -n 's/^ro.build.date.utc=//p' "$O/system/build.prop")" = "$B" ] || { echo "!!! /system/build.prop is not build $B"; exit 1; }
python3 "$D/external/avb/avbtool.py" info_image --image "$O/boot.img" |
    sed -n "s/.*com\.android\.build\.boot\.fingerprint -> '\(.*\)'.*/\1/p" > "$O/build_fingerprint-lineage_gta4xl.txt"
[ -s "$O/build_fingerprint-lineage_gta4xl.txt" ] || { echo "!!! no fingerprint in boot's AVB footer"; exit 1; }

# The proof: the running kernel, packed again, must give the very partitions the tablet has.
rm -rf "$W/snap-unpacked"
python3 "$D/system/tools/mkbootimg/unpack_bootimg.py" --boot_img "$O/boot.img" --out "$W/snap-unpacked" >/dev/null
SRC="$D" tools/kernel-flash.sh pack "$W/snap-unpacked/kernel" | grep '>>>'
cmp "$W/boot-new.img" "$O/boot.img" || { echo "!!! repacked boot differs from the tablet's boot partition"; exit 1; }
n=$(stat -c %s "$W/vbmeta-new.img")
cmp -n "$n" "$W/vbmeta-new.img" "$O/vbmeta.img" || { echo "!!! repacked vbmeta differs from the tablet's vbmeta partition"; exit 1; }
[ "$(tail -c +$((n + 1)) "$O/vbmeta.img" | tr -d '\0' | wc -c)" = 0 ] || { echo "!!! the vbmeta partition has data after the image"; exit 1; }
rm -rf "$W/snap-unpacked" "$W/boot-new.img" "$W/vbmeta-new.img"
echo ">>> the copy reproduces boot and vbmeta byte for byte: SRC=$D tools/kernel-flash.sh flash IMAGE"
