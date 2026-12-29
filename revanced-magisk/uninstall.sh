#!/system/bin/sh
MODDIR=${0%/*}
[ -f "$MODDIR/config" ] && . "$MODDIR/config"
rm -f "/data/adb/rvhc/${MODDIR##*/}.apk"
[ -n "${PKG_NAME-}" ] && rm -f "/data/adb/post-fs-data.d/$PKG_NAME-uninstall.sh"
rmdir "/data/adb/rvhc/empty" "/data/adb/rvhc" 2>/dev/null || :
