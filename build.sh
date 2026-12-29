#!/usr/bin/env bash

set -euo pipefail
shopt -s nullglob
trap "rm -rf temp/*tmp.* temp/*/*tmp.* temp/*-temporary-files temp/*.stripped.apk; exit 130" INT

if [ "${1-}" = "clean" ]; then
	rm -rf temp build logs build.md
	exit 0
fi

source utils.sh

jq --version >/dev/null || abort "\`jq\` is not installed. install it with 'apt install jq' or equivalent"
curl --version >/dev/null || abort "\`curl\` is not installed. install it with 'apt install curl' or equivalent"

set_prebuilts

vtf() { if ! isoneof "${1}" "true" "false"; then abort "ERROR: '${1}' is not a valid option for '${2}': only true or false is allowed"; fi; }

toml_prep "${1:-config.toml}" || abort "could not find config file '${1:-config.toml}'\n\tUsage: $0 <config.toml>"
main_config_t=$(toml_get_table_main)
COMPRESSION_LEVEL=$(toml_get "$main_config_t" compression-level) || COMPRESSION_LEVEL="9"
PARALLEL_JOBS=$(toml_get "$main_config_t" parallel-jobs) || PARALLEL_JOBS=1
REMOVE_RV_INTEGRATIONS_CHECKS=$(toml_get "$main_config_t" remove-rv-integrations-checks) || REMOVE_RV_INTEGRATIONS_CHECKS="false"
DEF_PATCHES_VER=$(toml_get "$main_config_t" patches-version) || DEF_PATCHES_VER="latest"
DEF_CLI_VER=$(toml_get "$main_config_t" cli-version) || DEF_CLI_VER="latest"
DEF_PATCHES_SRC=$(toml_get "$main_config_t" patches-source) || DEF_PATCHES_SRC="MorpheApp/morphe-patches"
DEF_CLI_SRC=$(toml_get "$main_config_t" cli-source) || DEF_CLI_SRC="MorpheApp/morphe-desktop"
DEF_RV_BRAND=$(toml_get "$main_config_t" rv-brand) || DEF_RV_BRAND="YTRVX"
DEF_MODULE_AUTHOR=$(toml_get "$main_config_t" module-author) || DEF_MODULE_AUTHOR="Naufal"
DEF_DPI_LIST=$(toml_get "$main_config_t" dpi) || DEF_DPI_LIST="nodpi anydpi"
mkdir -p "$TEMP_DIR" "$BUILD_DIR"

if [ "${2-}" = "--config-update" ]; then
	config_update
	exit 0
fi

JAVA_VERSION=$(java -version 2>&1 | awk -F '"' '/version/ { print $2; exit }') || abort "\`java\` is not installed. install OpenJDK 21 or equivalent"
JAVA_MAJOR=${JAVA_VERSION%%.*}
if [ "$JAVA_MAJOR" = 1 ]; then JAVA_MAJOR=${JAVA_VERSION#1.}; JAVA_MAJOR=${JAVA_MAJOR%%.*}; fi
case "$JAVA_MAJOR" in
	''|*[!0-9]*) abort "could not determine the installed Java version" ;;
esac
if ((JAVA_MAJOR < 21)); then abort "Morphe Desktop requires OpenJDK 21 or newer (found ${JAVA_VERSION})"; fi
zip --version >/dev/null || abort "\`zip\` is not installed. install it with 'apt install zip' or equivalent"
unzip -v >/dev/null || abort "\`unzip\` is not installed. install it with 'apt install unzip' or equivalent"
sha256sum --version >/dev/null || abort "\`sha256sum\` is not installed."

if [ -z "${YTRVX_KEYSTORE_PATH-}" ] || [ -z "${YTRVX_KEYSTORE_PASSWORD-}" ]; then
	abort "YTRVX signing key is not configured. Set YTRVX_KEYSTORE_PATH and YTRVX_KEYSTORE_PASSWORD."
fi
if [ ! -f "$YTRVX_KEYSTORE_PATH" ]; then
	abort "YTRVX signing key was not found at the configured path."
fi

# Morphe requires sequential builds.
[ "$PARALLEL_JOBS" = 1 ] || abort "parallel-jobs must be 1 for the current Morphe builder"
case "$COMPRESSION_LEVEL" in
	[0-9]) ;;
	*) abort "compression-level must be an integer within 0-9" ;;
esac

: >build.md
ENABLE_MAGISK_UPDATE=$(toml_get "$main_config_t" enable-magisk-update) || ENABLE_MAGISK_UPDATE=true
if [ "$ENABLE_MAGISK_UPDATE" = true ] && [ -z "${GITHUB_REPOSITORY-}" ]; then
	pr "You are building locally. Magisk updates will not be enabled."
	ENABLE_MAGISK_UPDATE=false
fi

rm -rf revanced-magisk/bin/*/tmp.*
for file in "$TEMP_DIR"/*/changelog.md; do
	[ -f "$file" ] && : >"$file"
done

CMPR_READY=false
ensure_cmpr_bin() {
	local dest=$1 url=$2 expected=$3
	if [ -f "$dest" ]; then
		verify_sha256 "$dest" "$expected" && return 0
		rm -f -- "$dest"
	fi
	gh_dl "$dest" "$url" || return 1
	verify_sha256 "$dest" "$expected" || { rm -f -- "$dest"; return 1; }
}
ensure_cmpr() {
	if [ "$CMPR_READY" = true ]; then return; fi
	mkdir -p "${MODULE_TEMPLATE_DIR}/bin/arm64" "${MODULE_TEMPLATE_DIR}/bin/arm" "${MODULE_TEMPLATE_DIR}/bin/x86" "${MODULE_TEMPLATE_DIR}/bin/x64"
	local cmpr_release=20240303
	ensure_cmpr_bin "${MODULE_TEMPLATE_DIR}/bin/arm64/cmpr" "https://github.com/j-hc/cmpr/releases/download/${cmpr_release}/cmpr-arm64-v8a" "ef7abdea70c69c64e353807ec89d4a81e36b832c99d2874ff97d00f0609bc7a1"
	ensure_cmpr_bin "${MODULE_TEMPLATE_DIR}/bin/arm/cmpr" "https://github.com/j-hc/cmpr/releases/download/${cmpr_release}/cmpr-armeabi-v7a" "da273d0c7fbc66a5a5d30e7e5f1fb3d505d5ea64da6cff4973f32bfc1507fbb1"
	ensure_cmpr_bin "${MODULE_TEMPLATE_DIR}/bin/x86/cmpr" "https://github.com/j-hc/cmpr/releases/download/${cmpr_release}/cmpr-x86" "aaa7abd1f7eb6c3ba23324294fc7a5f1082771e9d86d8fd9545369d0e179a06e"
	ensure_cmpr_bin "${MODULE_TEMPLATE_DIR}/bin/x64/cmpr" "https://github.com/j-hc/cmpr/releases/download/${cmpr_release}/cmpr-x86_64" "9d79e54ab78b0b85da9f121ec7a93efbb14aebbf48bc04712d90b67bfdc95e3e"
	chmod 755 "${MODULE_TEMPLATE_DIR}"/bin/*/cmpr
	CMPR_READY=true
}

declare -A prebuilts_cache=()
while IFS= read -r table_name; do
	if [ -z "$table_name" ]; then continue; fi
	t=$(toml_get_table "$table_name")
	enabled=$(toml_get "$t" enabled) || enabled=true
	vtf "$enabled" "enabled"
	if [ "$enabled" = false ]; then continue; fi

	declare -A app_args=()
	patches_src=$(toml_get "$t" patches-source) || patches_src=$DEF_PATCHES_SRC
	patches_ver=$(toml_get "$t" patches-version) || patches_ver=$DEF_PATCHES_VER
	cli_src=$(toml_get "$t" cli-source) || cli_src=$DEF_CLI_SRC
	cli_ver=$(toml_get "$t" cli-version) || cli_ver=$DEF_CLI_VER
	pr "Using Desktop $cli_src $cli_ver and patches $patches_src $patches_ver for $table_name"

	prebuilts_key="${cli_src}|${cli_ver}|${patches_src}|${patches_ver}"
	if [[ -v prebuilts_cache[$prebuilts_key] ]]; then
		PREBUILTS=${prebuilts_cache[$prebuilts_key]}
	else
		if ! PREBUILTS="$(get_prebuilts "$cli_src" "$cli_ver" "$patches_src" "$patches_ver")"; then
			abort "could not download rv prebuilts"
		fi
		prebuilts_cache[$prebuilts_key]=$PREBUILTS
	fi
	read -r cli_jar patches_jar <<<"$PREBUILTS"
	app_args[cli]=$cli_jar
	app_args[ptjar]=$patches_jar
	app_args[riplib]=$(toml_get "$t" riplib) || app_args[riplib]=true
	vtf "${app_args[riplib]}" "riplib"
	app_args[rv_brand]=$(toml_get "$t" rv-brand) || app_args[rv_brand]=$DEF_RV_BRAND
	app_args[module_author]=$(toml_get "$t" module-author) || app_args[module_author]=$DEF_MODULE_AUTHOR

	app_args[excluded_patches]=$(toml_get "$t" excluded-patches) || app_args[excluded_patches]=""
	if [ -n "${app_args[excluded_patches]}" ] && [[ ${app_args[excluded_patches]} != *'"'* ]]; then abort "patch names inside excluded-patches must be quoted"; fi
	app_args[included_patches]=$(toml_get "$t" included-patches) || app_args[included_patches]=""
	if [ -n "${app_args[included_patches]}" ] && [[ ${app_args[included_patches]} != *'"'* ]]; then abort "patch names inside included-patches must be quoted"; fi
	app_args[exclusive_patches]=$(toml_get "$t" exclusive-patches) && vtf "${app_args[exclusive_patches]}" "exclusive-patches" || app_args[exclusive_patches]=false
	app_args[version]=$(toml_get "$t" version) || app_args[version]="auto"
	app_args[app_name]=$(toml_get "$t" app-name) || app_args[app_name]=$table_name
	app_args[patcher_args]=$(toml_get "$t" patcher-args) || app_args[patcher_args]=""
	app_args[table]=$table_name
	app_args[build_mode]=$(toml_get "$t" build-mode) && {
		if ! isoneof "${app_args[build_mode]}" both apk module; then
			abort "ERROR: build-mode '${app_args[build_mode]}' is not a valid option for '${table_name}': only 'both', 'apk' or 'module' is allowed"
		fi
	} || app_args[build_mode]=apk
	if [ "${app_args[build_mode]}" != "apk" ]; then ensure_cmpr; fi
	app_args[uptodown_dlurl]=$(toml_get "$t" uptodown-dlurl) && {
		app_args[uptodown_dlurl]=${app_args[uptodown_dlurl]%/}
		app_args[uptodown_dlurl]=${app_args[uptodown_dlurl]%download}
		app_args[uptodown_dlurl]=${app_args[uptodown_dlurl]%/}
		app_args[dl_from]=uptodown
	} || app_args[uptodown_dlurl]=""
	app_args[apkmirror_dlurl]=$(toml_get "$t" apkmirror-dlurl) && {
		app_args[apkmirror_dlurl]=${app_args[apkmirror_dlurl]%/}
		app_args[dl_from]=apkmirror
	} || app_args[apkmirror_dlurl]=""
	app_args[archive_dlurl]=$(toml_get "$t" archive-dlurl) && {
		app_args[archive_dlurl]=${app_args[archive_dlurl]%/}
		app_args[dl_from]=archive
	} || app_args[archive_dlurl]=""
	if [ -z "${app_args[dl_from]-}" ]; then abort "ERROR: no 'apkmirror_dlurl', 'uptodown_dlurl' or 'archive_dlurl' option was set for '$table_name'."; fi
	app_args[arch]=$(toml_get "$t" arch) || app_args[arch]="all"
	if [ "${app_args[arch]}" != "both" ] && [ "${app_args[arch]}" != "all" ] && [[ ${app_args[arch]} != "arm64-v8a"* ]] && [[ ${app_args[arch]} != "arm-v7a"* ]]; then
		abort "wrong arch '${app_args[arch]}' for '$table_name'"
	fi

	app_args[include_stock]=$(toml_get "$t" include-stock) || app_args[include_stock]=true
	vtf "${app_args[include_stock]}" "include-stock"
	app_args[dpi]=$(toml_get "$t" dpi) || app_args[dpi]="$DEF_DPI_LIST"
	table_name_f=${table_name,,}
	table_name_f=${table_name_f// /-}
	app_args[module_prop_name]=$(toml_get "$t" module-prop-name) || app_args[module_prop_name]="${table_name_f}-jhc"

	if [ "${app_args[arch]}" = both ]; then
		module_prop_name_b=${app_args[module_prop_name]}
		app_args[table]="$table_name (arm64-v8a)"
		app_args[arch]="arm64-v8a"
		app_args[module_prop_name]="${module_prop_name_b}-arm64"
		build_rv app_args
		app_args[table]="$table_name (arm-v7a)"
		app_args[arch]="arm-v7a"
		app_args[module_prop_name]="${module_prop_name_b}-arm"
		build_rv app_args
	else
		if [ "${app_args[arch]}" = "arm64-v8a" ]; then
			app_args[module_prop_name]="${app_args[module_prop_name]}-arm64"
		elif [ "${app_args[arch]}" = "arm-v7a" ]; then
			app_args[module_prop_name]="${app_args[module_prop_name]}-arm"
		fi
		build_rv app_args
	fi
done < <(toml_get_table_names)
rm -rf temp/tmp.* temp/*.stripped.apk
if [ -z "$(ls -A1 "${BUILD_DIR}")" ]; then abort "All builds failed."; fi

log "\nInstall [GmsCore](https://github.com/ReVanced/GmsCore/releases) or [MicroG-RE](https://github.com/MorpheApp/MicroG-RE/releases) for non-root YouTube and YT Music APKs"
log "Use [zygisk-detach](https://github.com/j-hc/zygisk-detach) to detach root YouTube and YT Music from Play Store"
log "\n[ytrvx-module](https://github.com/nauraafii/ytrvx-module)\n"
cl_files=("$TEMP_DIR"/*/changelog.md)
if (( ${#cl_files[@]} )); then
	log "$(awk 'NF == 0 || !seen[$0]++' "${cl_files[@]}")"
fi

SKIPPED=$(cat "$TEMP_DIR"/skipped 2>/dev/null || :)
if [ -n "$SKIPPED" ]; then
	log "\nSkipped:"
	log "$SKIPPED"
fi

pr "Done"
