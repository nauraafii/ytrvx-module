. "$MODPATH/config"

ui_print ""
if [ -n "$MODULE_ARCH" ] && [ "$MODULE_ARCH" != "$ARCH" ]; then
	abort "ERROR: Wrong arch
Your device: $ARCH
Module: $MODULE_ARCH"
fi
if [ "$ARCH" = "arm" ]; then
	ARCH_LIB=armeabi-v7a
elif [ "$ARCH" = "arm64" ]; then
	ARCH_LIB=arm64-v8a
elif [ "$ARCH" = "x86" ]; then
	ARCH_LIB=x86
elif [ "$ARCH" = "x64" ]; then
	ARCH_LIB=x86_64
else abort "ERROR: unreachable: ${ARCH}"; fi
RVPATH=/data/adb/rvhc/${MODPATH##*/}.apk

set_perm_recursive "$MODPATH/bin" 0 0 0755 0755

mm() {
	if command -v nsenter >/dev/null 2>&1; then
		nsenter -t 1 -m -- "$@"
	else
		local cmd="" arg esc
		for arg in "$@"; do
			esc=$(printf '%s' "$arg" | sed "s/'/'\\\\''/g")
			cmd="${cmd} '${esc}'"
		done
		su -M -c "${cmd# }"
	fi
}

mm grep -F "$PKG_NAME" /proc/mounts | while read -r line; do
	mp=${line#* }
	mp=${mp%% *}
	mp=${mp%%\\*}
	case "$mp" in
		*/"$PKG_NAME"-*/base.apk|*/"$PKG_NAME"/base.apk)
			ui_print "* Un-mount"
			mm umount -l "$mp"
			;;
	esac
done
am force-stop "$PKG_NAME"

pmex() {
	OP=$(pm "$@" 2>&1 </dev/null)
	RET=$?
	echo "$OP"
	return $RET
}

if ! pmex path "$PKG_NAME" >&2; then
	if pmex install-existing "$PKG_NAME" >&2; then
		pmex uninstall-system-updates "$PKG_NAME"
	fi
fi

IS_SYS=false
INS=true
if BASEPATH=$(pmex path "$PKG_NAME"); then
	echo >&2 "'$BASEPATH'"
	BASEPATH=${BASEPATH##*:} BASEPATH=${BASEPATH%/*}
	if [ "${BASEPATH:1:4}" != data ]; then
		ui_print "* $PKG_NAME is a system app."
		IS_SYS=true
	elif [ ! -f "$MODPATH/$PKG_NAME.apk" ]; then
		ui_print "* Stock $PKG_NAME APK was not found"
		VERSION=$(dumpsys package "$PKG_NAME" 2>&1 | grep -m1 versionName) VERSION="${VERSION#*=}"
		if [ "$VERSION" = "$PKG_VER" ] || [ -z "$VERSION" ]; then
			ui_print "* Skipping stock installation"
			INS=false
		else
			abort "ERROR: Version mismatch
			installed: $VERSION
			module:    $PKG_VER
			"
		fi
	elif "${MODPATH:?}/bin/$ARCH/cmpr" "$BASEPATH/base.apk" "$MODPATH/$PKG_NAME.apk"; then
		ui_print "* $PKG_NAME is up-to-date"
		INS=false
	fi
fi

restore_verifiers() {
	if [ -z "$VERIF1" ] || [ "$VERIF1" = "null" ]; then
		settings delete global verifier_verify_adb_installs >/dev/null 2>&1 || :
	else
		settings put global verifier_verify_adb_installs "$VERIF1" >/dev/null 2>&1 || :
	fi
	if [ -z "$VERIF2" ] || [ "$VERIF2" = "null" ]; then
		settings delete global package_verifier_enable >/dev/null 2>&1 || :
	else
		settings put global package_verifier_enable "$VERIF2" >/dev/null 2>&1 || :
	fi
}

install() {
	if [ ! -f "$MODPATH/$PKG_NAME.apk" ]; then
		abort "ERROR: Stock $PKG_NAME apk was not found"
	fi
	ui_print "* Updating $PKG_NAME to $PKG_VER"
	install_err=""
	VERIF1=$(settings get global verifier_verify_adb_installs)
	VERIF2=$(settings get global package_verifier_enable)
	trap restore_verifiers EXIT INT TERM
	settings put global verifier_verify_adb_installs 0
	settings put global package_verifier_enable 0
	SZ=$(stat -c "%s" "$MODPATH/$PKG_NAME.apk")
	for IT in 1 2; do
		if ! SES=$(pmex install-create --user 0 -i com.android.vending -r -d -S "$SZ"); then
			ui_print "ERROR: install-create failed"
			install_err="$SES"
			break
		fi
		SES=${SES#*[} SES=${SES%]*}
		set_perm "$MODPATH/$PKG_NAME.apk" 1000 1000 644 u:object_r:apk_data_file:s0
		if ! op=$(pmex install-write -S "$SZ" "$SES" "$PKG_NAME.apk" "$MODPATH/$PKG_NAME.apk"); then
			ui_print "ERROR: install-write failed"
			install_err="$op"
			break
		fi
		if ! op=$(pmex install-commit "$SES"); then
			echo >&2 "$op"
			if echo "$op" | grep -q -e INSTALL_FAILED_VERSION_DOWNGRADE -e INSTALL_FAILED_UPDATE_INCOMPATIBLE; then
				ui_print "* Handling install error"
				pmex uninstall-system-updates "$PKG_NAME"
				if ! BASEPATH=$(pmex path "$PKG_NAME"); then
					install_err="ERROR: unable to find $PKG_NAME after removing system updates"
					break
				fi
				BASEPATH=${BASEPATH##*:} BASEPATH=${BASEPATH%/*}
				if [ "${BASEPATH:1:4}" != data ]; then IS_SYS=true; fi
				if [ "$IS_SYS" = true ]; then
					SCNM="/data/adb/post-fs-data.d/$PKG_NAME-uninstall.sh"
					if [ -f "$SCNM" ]; then
						ui_print "* Remove the old module. Reboot and reflash!"
						ui_print ""
						install_err=" "
						break
					fi
					mkdir -p /data/adb/rvhc/empty /data/adb/post-fs-data.d
					printf 'mount -o bind /data/adb/rvhc/empty "%s"\n' "$BASEPATH" >"$SCNM"
					chmod +x "$SCNM"
					ui_print "* Created the uninstall script."
					ui_print ""
					ui_print "* Reboot and reflash the module!"
					install_err=" "
					break
				else
					ui_print "* Uninstalling..."
					if ! op=$(pmex uninstall -k --user 0 "$PKG_NAME"); then
						ui_print "$op"
						if [ $IT = 2 ]; then
							install_err="ERROR: pm uninstall failed."
							break
						fi
					fi
					continue
				fi
			fi
			ui_print "ERROR: install-commit failed"
			install_err="$op"
			break
		fi
		if BASEPATH=$(pmex path "$PKG_NAME"); then
			BASEPATH=${BASEPATH##*:} BASEPATH=${BASEPATH%/*}
		else
			install_err="ERROR: install $PKG_NAME manually and reflash the module"
			break
		fi
		break
	done
	restore_verifiers
	trap - EXIT INT TERM
	if [ "$install_err" ]; then abort "$install_err"; fi
}
if [ $INS = true ] && ! install; then abort; fi
BASEPATHLIB=${BASEPATH}/lib/${ARCH}
if [ $INS = true ] || [ -z "$(ls -A1 "$BASEPATHLIB" 2>/dev/null)" ]; then
	ui_print "* Extracting native libs"
	LIB_SRC="$MODPATH/$PKG_NAME.apk"
	[ -f "$LIB_SRC" ] || LIB_SRC="$BASEPATH/base.apk"
	if [ ! -d "$BASEPATHLIB" ]; then mkdir -p "$BASEPATHLIB"; else rm -f "$BASEPATHLIB"/* >/dev/null 2>&1 || :; fi
	if ! op=$(unzip -o -j "$LIB_SRC" "lib/${ARCH_LIB}/*" -d "$BASEPATHLIB" 2>&1); then
		ui_print "ERROR: extracting native libs failed"
		abort "$op"
	fi
	set_perm_recursive "${BASEPATH}/lib" 1000 1000 755 755 u:object_r:apk_data_file:s0
fi

ui_print "* Setting Permissions"
set_perm "$MODPATH/base.apk" 1000 1000 644 u:object_r:apk_data_file:s0

ui_print "* Mounting $PKG_NAME"
mkdir -p "/data/adb/rvhc"
mv -f "$MODPATH/base.apk" "$RVPATH"

if ! op=$(mm mount -o bind "$RVPATH" "$BASEPATH/base.apk" 2>&1); then
	ui_print "ERROR: Mount failed!"
	abort "$op"
fi
am force-stop "$PKG_NAME"
ui_print "* Optimizing $PKG_NAME"

cmd package compile -m speed-profile -f "$PKG_NAME"

if [ "$KSU" ]; then
	UID=$(awk -v p="$PKG_NAME" '$1 == p { print $2; exit }' /data/system/packages.list 2>/dev/null || :)
	if [ -z "$UID" ]; then
		UID=$(dumpsys package "$PKG_NAME" 2>&1 | grep -Em1 '^[[:space:]]+(userId|appId|uid)=[0-9]+' || :)
		UID=${UID#*=}
		UID=${UID%% *}
	fi
	if [ "$UID" ]; then
		if ! OP=$("${MODPATH:?}/bin/$ARCH/ksu_profile" "$UID" "$PKG_NAME" 2>&1); then
			ui_print "ERROR ksu_profile: $OP"
		fi
	else
		ui_print "ERROR: UID could not be found for $PKG_NAME"
		dumpsys package "$PKG_NAME" >&2
	fi
fi

rm -rf "${MODPATH:?}/bin" "$MODPATH/$PKG_NAME.apk"

ui_print "* Done"
ui_print " "
