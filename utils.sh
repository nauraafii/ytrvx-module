#!/usr/bin/env bash

MODULE_TEMPLATE_DIR="revanced-magisk"
CWD=$(pwd)
TEMP_DIR="temp"
BIN_DIR="bin"
BUILD_DIR="build"
PATCH_EXT=""
APKEDITOR_VER="V1.4.2"
APKEDITOR_SHA256="758f2f9153fff96c20260b177f025a3ca3cecc9777abdd43139a17e225724612"

NEXT_VER_CODE=${NEXT_VER_CODE:-$(date +'%Y%m%d')}
OS=$(uname -o)
__SPLITS_VERIFIED__=false
declare -gA __CACHE_ARCHIVE_RESP__=() __CACHE_APKMIRROR_RESP__=() __CACHE_UPTODOWN_RESP__=() __CACHE_UPTODOWN_PKG__=() __LIST_PATCHES_CACHE__=()

toml_prep() {
	if [ ! -f "$1" ]; then return 1; fi
	if [ "${1##*.}" = toml ]; then
		__TOML__=$($TOML --output json --file "$1" .)
	elif [ "${1##*.}" = json ]; then
		__TOML__=$(cat "$1")
	else abort "config extension not supported"; fi
}
toml_get_table_names() { jq -r -e 'to_entries[] | select(.value | type == "object") | .key' <<<"$__TOML__"; }
toml_get_table_main() { jq -r -e 'to_entries | map(select(.value | type != "object")) | from_entries' <<<"$__TOML__"; }
toml_get_table() { jq -r -e --arg k "$1" '.[$k]' <<<"$__TOML__"; }
toml_get() {
	local op
	op=$(jq -r --arg k "$2" '.[$k] | values' <<<"$1")
	if [ -n "$op" ]; then
		op="${op#"${op%%[![:space:]]*}"}"
		op="${op%"${op##*[![:space:]]}"}"
		printf '%s\n' "$op"
	else return 1; fi
}

pr() { echo -e "\033[0;32m[+] ${1}\033[0m"; }
epr() {
	echo >&2 -e "\033[0;31m[-] ${1}\033[0m"
	if [ "${GITHUB_REPOSITORY-}" ]; then echo >&2 -e "::error::utils.sh [-] ${1}\n"; fi
}
abort() {
	epr "ABORT: ${1-}"
	exit 1
}

verify_sha256() {
	local file=$1 expected=$2 actual
	actual=$(sha256sum "$file" | awk '{print $1}')
	if [ "$actual" != "$expected" ]; then
		epr "Checksum mismatch for '$file' (expected $expected, got $actual)"
		return 1
	fi
}

get_prebuilts() {
	local cli_src=$1 cli_ver=$2 patches_src=$3 patches_ver=$4
	pr "Getting prebuilts (${patches_src%/*})" >&2
	local cl_dir=${patches_src%/*}
	cl_dir=${TEMP_DIR}/${cl_dir,,}-rv
	mkdir -p "$cl_dir"

	local src_ver
	for src_ver in "$cli_src CLI $cli_ver revanced-cli" "$patches_src Patches $patches_ver patches"; do
		local src tag ver fprefix ext grab_cl
		read -r src tag ver fprefix <<<"$src_ver"

		if [ "$tag" = "CLI" ]; then
			ext="jar"
			grab_cl=false
		elif [ "$tag" = "Patches" ]; then
			ext=$PATCH_EXT
			grab_cl=true
		else abort unreachable; fi

		local dir=${src%/*}
		dir=${TEMP_DIR}/${dir,,}-rv
		mkdir -p "$dir"

		local rv_rel="https://api.github.com/repos/${src}/releases"
		if [ "$ver" = "dev" ]; then
			local dev_resp
			dev_resp=$(gh_req "$rv_rel" -) || return 1
			ver=$(jq -e -r '.[] | .tag_name' <<<"$dev_resp" | get_highest_ver) || return 1
		fi
		if [ "$ver" = "latest" ]; then
			rv_rel+="/latest"
		else
			rv_rel+="/tags/${ver}"
		fi

		local resp tag_name matches asset url name digest expected_sha="" file
		resp=$(gh_req "$rv_rel" -) || { epr "Unable to fetch $tag release $src $ver."; return 1; }
		tag_name=$(jq -er '.tag_name | select(type == "string" and length > 0)' <<<"$resp") || { epr "Invalid release response for $src $ver."; return 1; }
		matches=$(jq -e --arg suffix ".$ext" '[.assets[] | select(.name | endswith($suffix))]' <<<"$resp") || { epr "Invalid assets for $src $ver."; return 1; }
		if [ "$(jq 'length' <<<"$matches")" -ne 1 ]; then
			epr "Expected exactly one .$ext asset for $src $ver; found $(jq 'length' <<<"$matches")."
			return 1
		fi
		asset=$(jq -r '.[0]' <<<"$matches")
		url=$(jq -er '.url | select(type == "string" and length > 0)' <<<"$asset") || { epr "Missing asset URL for $src $ver."; return 1; }
		name=$(jq -er '.name | select(type == "string" and length > 0)' <<<"$asset") || { epr "Missing asset name for $src $ver."; return 1; }
		if [[ $name == */* || $name == *..* ]]; then
			epr "Invalid asset name: $name"
			return 1
		fi
		digest=$(jq -r '.digest // empty' <<<"$asset")
		if [[ $digest == sha256:* ]]; then expected_sha=${digest#sha256:}; fi

		file="${dir}/${name}"
		if [ -f "$file" ] && [ -n "$expected_sha" ]; then
			verify_sha256 "$file" "$expected_sha" >&2 || rm -f -- "$file"
		fi
		if [ ! -f "$file" ]; then
			gh_dl "$file" "$url" >&2 || return 1
			if [ -n "$expected_sha" ]; then
				verify_sha256 "$file" "$expected_sha" >&2 || { rm -f -- "$file"; return 1; }
			fi
		fi
		echo "$tag: $(cut -d/ -f1 <<<"$src")/${name}  " >>"${cl_dir}/changelog.md"

		if [ "$tag" = "CLI" ]; then
			local cli_help
			cli_help=$(java -jar "$file" -h 2>&1) || true
			PATCH_EXT=$(printf '%s\n' "$cli_help" | sed -nE 's/.*[[:space:]]([A-Za-z0-9_]+)[[:space:]]+files([^A-Za-z0-9_]|$).*/\1/Ip' | head -n 1 | tr '[:upper:]' '[:lower:]')
			if [ -z "$PATCH_EXT" ]; then abort "Unable to detect patch extension from CLI help output."; fi
		elif [ "$tag" = "Patches" ]; then
			if [ "$grab_cl" = true ]; then echo -e "[Changelog](https://github.com/${src}/releases/tag/${tag_name})\n" >>"${cl_dir}/changelog.md"; fi
			if [ "${REMOVE_RV_INTEGRATIONS_CHECKS:-false}" = true ]; then
				# Inner extension: rvp -> rve, mpp -> mpe.
				local inner_ext="${ext%p}e"
				if ! (
					mkdir -p "${file}-zip" || return 1
					unzip -qo "${file}" -d "${file}-zip" || return 1
					java -cp "${BIN_DIR}/paccer.jar:${BIN_DIR}/dexlib2.jar" com.jhc.Main "${file}-zip/extensions/shared.${inner_ext}" "${file}-zip/extensions/shared-patched.${inner_ext}" || return 1
					mv -f "${file}-zip/extensions/shared-patched.${inner_ext}" "${file}-zip/extensions/shared.${inner_ext}" || return 1
					rm "${file}" || return 1
					cd "${file}-zip" || abort
					zip -0rq "${CWD}/${file}" . || return 1
				) >&2; then
					echo >&2 "Patching revanced-integrations failed"
				fi
				rm -rf "${file}-zip" || :
			fi
		fi
		printf '%s ' "$file"
	done
	echo
}

set_prebuilts() {
	APKSIGNER="${BIN_DIR}/apksigner.jar"
	local arch
	arch=$(uname -m)
	if [ "$arch" = aarch64 ]; then arch=arm64; elif [ "${arch:0:5}" = "armv7" ]; then arch=arm; fi
	HTMLQ="${BIN_DIR}/htmlq/htmlq-${arch}"
	AAPT2="${BIN_DIR}/aapt2/aapt2-${arch}"
	TOML="${BIN_DIR}/toml/tq-${arch}"
}

config_update() {
	if [ ! -f build.md ]; then abort "build.md not available"; fi
	declare -A sources=()
	: >"$TEMP_DIR"/skipped
	local upped=()
	local prcfg=false
	local table_name t enabled last_patches dev_resp dev_tag ext_re OP
	while IFS= read -r table_name; do
		if [ -z "$table_name" ]; then continue; fi
		t=$(toml_get_table "$table_name")
		enabled=$(toml_get "$t" enabled) || enabled=true
		if [ "$enabled" = false ]; then continue; fi
		PATCHES_SRC=$(toml_get "$t" patches-source) || PATCHES_SRC=$DEF_PATCHES_SRC
		PATCHES_VER=$(toml_get "$t" patches-version) || PATCHES_VER=$DEF_PATCHES_VER
		if [[ -v sources["$PATCHES_SRC/$PATCHES_VER"] ]]; then
			if [ "${sources["$PATCHES_SRC/$PATCHES_VER"]}" = 1 ]; then upped+=("$table_name"); fi
		else
			sources["$PATCHES_SRC/$PATCHES_VER"]=0
			local rv_rel="https://api.github.com/repos/${PATCHES_SRC}/releases"
			if [ "$PATCHES_VER" = "dev" ]; then
				dev_resp=$(gh_req "$rv_rel" -) || return 1
				dev_tag=$(jq -e -r '.[] | .tag_name' <<<"$dev_resp" | get_highest_ver) || return 1
				last_patches=$(gh_req "$rv_rel/tags/${dev_tag}" -) || return 1
			elif [ "$PATCHES_VER" = "latest" ]; then
				last_patches=$(gh_req "$rv_rel/latest" -) || return 1
			else
				last_patches=$(gh_req "$rv_rel/tags/${PATCHES_VER}" -) || return 1
			fi
			ext_re='\.(mpp|rvp)$'
			[ -n "$PATCH_EXT" ] && ext_re="\\.${PATCH_EXT}$"
			if ! last_patches=$(jq -e -r --arg re "$ext_re" '.assets[] | select(.name | test($re)) | .name' <<<"$last_patches"); then
				abort "No matching patch asset found for $PATCHES_SRC $PATCHES_VER"
			fi
			if [ "$(grep -c . <<<"$last_patches")" -ne 1 ]; then
				abort "Expected exactly one patch asset for $PATCHES_SRC $PATCHES_VER"
			fi
			if ! OP=$(sed 's/[[:space:]]*$//' build.md | grep -Fx "Patches: ${PATCHES_SRC%%/*}/${last_patches}"); then
				sources["$PATCHES_SRC/$PATCHES_VER"]=1
				prcfg=true
				upped+=("$table_name")
			else
				echo "$OP" >>"$TEMP_DIR"/skipped
			fi
		fi
	done < <(toml_get_table_names)
	if [ "$prcfg" = true ]; then
		local names_json
		names_json=$(printf '%s\n' "${upped[@]}" | jq -R . | jq -s .)
		jq --argjson names "$names_json" 'to_entries | map(select((.key as $k | ($names | index($k)) != null) or (.value | type != "object"))) | from_entries' <<<"$__TOML__"
	fi
}

_req() {
	local ip="$1" op="$2"
	shift 2
	if [ "$op" = - ]; then
		if ! curl -L -c "$TEMP_DIR/cookie.txt" -b "$TEMP_DIR/cookie.txt" --connect-timeout 5 --speed-time 30 --speed-limit 50000 --fail -s -S "$@" "$ip"; then
			epr "Request failed: $ip"
			return 1
		fi
	else
		if [ -f "$op" ]; then return; fi
		local dlp
		dlp="$(dirname "$op")/tmp.$(basename "$op")"
		# Drop leftover file from interrupted download.
		[ -f "$dlp" ] && rm -f -- "$dlp"
		if ! curl -L -c "$TEMP_DIR/cookie.txt" -b "$TEMP_DIR/cookie.txt" --connect-timeout 5 --speed-time 30 --speed-limit 50000 --fail -s -S "$@" "$ip" -o "$dlp"; then
			rm -f -- "$dlp"
			epr "Request failed: $ip"
			return 1
		fi
		mv -f "$dlp" "$op"
	fi
}
req() { _req "$1" "$2" --retry 0 -H "User-Agent: Mozilla/5.0 (X11; Linux x86_64; rv:108.0) Gecko/20100101 Firefox/108.0"; }
gh_req() {
	local args=(--retry 2 --retry-delay 2)
	[ -n "${GITHUB_TOKEN-}" ] && args+=(-H "Authorization: token ${GITHUB_TOKEN}")
	_req "$1" "$2" "${args[@]}"
}
gh_dl() {
	if [ ! -f "$1" ]; then
		pr "Getting '$1' from '$2'"
		local args=(--retry 2 --retry-delay 2 -H "Accept: application/octet-stream")
		[ -n "${GITHUB_TOKEN-}" ] && args+=(-H "Authorization: token ${GITHUB_TOKEN}")
		_req "$2" "$1" "${args[@]}"
	fi
}

log() { echo -e "$1  " >>"build.md"; }
get_highest_ver() {
	local vers m
	vers=$(tee)
	m=$(head -1 <<<"$vers")
	if ! semver_validate "$m"; then echo "$m"; else sort -rV <<<"$vers" | head -1; fi
}
semver_validate() {
	local a="${1%-*}"
	a="${a#v}"
	local ac="${a//[.0-9]/}"
	[ ${#ac} = 0 ]
}
get_patch_last_supported_ver() {
	local pkg_name=$1 cli_jar=$2 patches_jar=$3
	local op pcount av_apps
	op=$(java -jar "$cli_jar" list-versions --patches "$patches_jar" -f "$pkg_name" 2>&1 | tail -n +3 | awk '{$1=$1}1')
	if [ "$op" = "Any" ]; then return; fi
	pcount=$(head -1 <<<"$op") pcount=${pcount#*(} pcount=${pcount% *}
	if [ -z "$pcount" ]; then
		av_apps=$(java -jar "$cli_jar" list-versions --patches "$patches_jar" 2>&1 | awk '/Package name:/ { printf "%s\x27%s\x27", sep, $NF; sep=", " } END { print "" }')
		abort "No patch versions found for '$pkg_name' in this patches source!\nAvailable applications found: $av_apps"
	fi
	grep -F "($pcount patch" <<<"$op" | sed 's/ (.* patch.*//' | get_highest_ver || return 1
}

isoneof() {
	local i=$1 v
	shift
	for v; do [ "$v" = "$i" ] && return 0; done
	return 1
}

merge_splits() {
	local bundle=$1 output=$2 pkg_name=${3:-}
	local editor_jar="${TEMP_DIR}/apkeditor.jar"
	pr "Merging splits"
	if [ -f "$editor_jar" ]; then
		verify_sha256 "$editor_jar" "$APKEDITOR_SHA256" || rm -f -- "$editor_jar"
	fi
	gh_dl "$editor_jar" "https://github.com/REAndroid/APKEditor/releases/download/${APKEDITOR_VER}/APKEditor-${APKEDITOR_VER#V}.jar" >/dev/null || return 1
	verify_sha256 "$editor_jar" "$APKEDITOR_SHA256" || { rm -f -- "$editor_jar"; return 1; }

	# Verify constituent split signatures before APKEditor strips META-INF.
	local split_verify_dir split_apks=() split_apk
	split_verify_dir=$(mktemp -d -p "$TEMP_DIR") || return 1
	if ! unzip -qo "$bundle" "*.apk" -d "$split_verify_dir"; then
		rm -rf -- "$split_verify_dir"
		epr "Failed to unpack split APKs from '$bundle'"
		return 1
	fi
	mapfile -d '' split_apks < <(find "$split_verify_dir" -type f -name '*.apk' -print0)
	if (( ${#split_apks[@]} == 0 )); then
		rm -rf -- "$split_verify_dir"
		epr "No APK splits found inside '$bundle'"
		return 1
	fi
	for split_apk in "${split_apks[@]}"; do
		if ! check_sig "$split_apk" "$pkg_name"; then
			rm -rf -- "$split_verify_dir"
			epr "Split APK signature verification failed: '$(basename "$split_apk")'"
			return 1
		fi
	done
	rm -rf -- "$split_verify_dir"

	local OP
	if ! OP=$(java -jar "$editor_jar" merge -i "${bundle}" -o "${bundle}.mzip" -clean-meta -f 2>&1); then
		epr "Apkeditor ERROR: $OP"
		return 1
	fi
	# Required by apksig.
	rm -rf -- "${bundle}-zip" "${bundle}.zip"
	mkdir -p "${bundle}-zip" || return 1
	unzip -qo "${bundle}.mzip" -d "${bundle}-zip" || { rm -rf -- "${bundle}-zip" "${bundle}.mzip"; return 1; }
	(
		cd "${bundle}-zip" || exit 1
		zip -0rq "${CWD}/${bundle}.zip" .
	) || { rm -rf -- "${bundle}-zip" "${bundle}.zip" "${bundle}.mzip"; return 1; }

	# Sign merged APK via patcher for module builds.
	local ret=0
	if isoneof "module" "${build_mode_arr[@]}"; then
		patch_apk "${bundle}.zip" "${output}" "${args[cli]}" "${args[ptjar]}" --exclusive || ret=$?
	else
		cp -f "${bundle}.zip" "${output}" || ret=$?
	fi
	rm -rf -- "${bundle}-zip" "${bundle}.zip" "${bundle}.mzip" || :
	if [ "$ret" -eq 0 ]; then __SPLITS_VERIFIED__=true; fi
	return $ret
}

# apkmirror
apk_mirror_search() {
	local resp="$1" dpi="$2" arch="$3" apk_bundle="$4"
	local apparch dlurl node app_table
	if [ "$arch" = all ]; then
		apparch=(universal noarch 'arm64-v8a + armeabi-v7a')
	else apparch=("$arch" universal noarch 'arm64-v8a + armeabi-v7a'); fi
	for ((n = 1; n < 40; n++)); do
		node=$($HTMLQ "div.table-row.headerFont:nth-last-child($n)" -r "span:nth-child(n+3)" <<<"$resp")
		if [ -z "$node" ]; then break; fi
		app_table=$($HTMLQ --text --ignore-whitespace <<<"$node")
		if [ "$(sed -n 3p <<<"$app_table")" = "$apk_bundle" ] && [ "$(sed -n 6p <<<"$app_table")" = "$dpi" ] &&
			isoneof "$(sed -n 4p <<<"$app_table")" "${apparch[@]}"; then
			dlurl=$($HTMLQ --base https://www.apkmirror.com --attribute href "div:nth-child(1) > a:nth-child(1)" <<<"$node" | head -n 1)
			[ -n "$dlurl" ] && { echo "$dlurl"; return 0; }
		fi
	done
	return 1
}
dl_apkmirror() {
	local url=$1 version=${2// /-} output=$3 arch=$4 dpi=$5 _glv=${6:-false} pkg_name=${7:-} is_bundle=false
	if [ -f "${output}.apkm" ]; then
		is_bundle=true
	else
		if [ "$arch" = "arm-v7a" ]; then arch="armeabi-v7a"; fi
		local resp node apkmname dlurl="" current_dpi type
		apkmname=$($HTMLQ "h1.marginZero" --text <<<"$__APKMIRROR_RESP__" | head -n 1)
		apkmname="${apkmname,,}" apkmname="${apkmname// /-}" apkmname="${apkmname//[^a-z0-9-]/}"
		url="${url}/${apkmname}-${version//./-}-release/"
		resp=$(req "$url" -) || return 1
		node=$($HTMLQ "div.table-row.headerFont:nth-last-child(1)" -r "span:nth-child(n+3)" <<<"$resp")
		if [ -n "$node" ]; then
			for current_dpi in $dpi; do
				for type in APK BUNDLE; do
					if dlurl=$(apk_mirror_search "$resp" "$current_dpi" "${arch}" "$type"); then
						[[ "$type" == "BUNDLE" ]] && is_bundle=true || is_bundle=false
						break 2
					fi
				done
			done
			[ -z "$dlurl" ] && return 1
			resp=$(req "$dlurl" -) || return 1
		fi
		url=$($HTMLQ --base https://www.apkmirror.com --attribute href "a.btn" <<<"$resp" | head -n 1) || return 1
		[ -n "$url" ] || return 1
		resp=$(req "$url" -) || return 1
		url=$($HTMLQ --base https://www.apkmirror.com --attribute href "span > a[rel = nofollow]" <<<"$resp" | head -n 1) || return 1
		[ -n "$url" ] || return 1
	fi

	if [ "$is_bundle" = true ]; then
		req "$url" "${output}.apkm" || return 1
		merge_splits "${output}.apkm" "${output}" "$pkg_name"
	else
		req "$url" "${output}" || return 1
	fi
}
get_apkmirror_vers() {
	local vers apkm_resp
	apkm_resp=$(req "https://www.apkmirror.com/uploads/?appcategory=${__APKMIRROR_CAT__}" -) || return 1
	vers=$(sed -n 's;.*Version:</span><span class="infoSlide-value">\(.*\) </span>.*;\1;p' <<<"$apkm_resp" | awk '{$1=$1}1')
	if [ "$__AAV__" = false ]; then
		local IFS=$'\n'
		vers=$(grep -iv "\(beta\|alpha\)" <<<"$vers")
		local v r_vers=()
		for v in $vers; do
			grep -iq "${v} \(beta\|alpha\)" <<<"$apkm_resp" || r_vers+=("$v")
		done
		echo "${r_vers[*]}"
	else
		echo "$vers"
	fi
}
get_apkmirror_pkg_name() { sed -n 's;.*id=\(.*\)" class="accent_color.*;\1;p' <<<"$__APKMIRROR_RESP__" | head -n 1; }
get_apkmirror_resp() {
	if [[ -v __CACHE_APKMIRROR_RESP__[$1] ]]; then
		__APKMIRROR_RESP__=${__CACHE_APKMIRROR_RESP__[$1]}
	else
		__APKMIRROR_RESP__=$(req "${1}" -) || return 1
		__CACHE_APKMIRROR_RESP__[$1]=$__APKMIRROR_RESP__
	fi
	__APKMIRROR_CAT__="${1##*/}"
}

# uptodown
get_uptodown_resp() {
	if [[ -v __CACHE_UPTODOWN_RESP__[$1] ]]; then
		__UPTODOWN_RESP__=${__CACHE_UPTODOWN_RESP__[$1]}
		__UPTODOWN_RESP_PKG__=${__CACHE_UPTODOWN_PKG__[$1]}
	else
		__UPTODOWN_RESP__=$(req "${1}/versions" -) || return 1
		__UPTODOWN_RESP_PKG__=$(req "${1}/download" -) || return 1
		__CACHE_UPTODOWN_RESP__[$1]=$__UPTODOWN_RESP__
		__CACHE_UPTODOWN_PKG__[$1]=$__UPTODOWN_RESP_PKG__
	fi
}
get_uptodown_vers() { $HTMLQ --text ".version" <<<"$__UPTODOWN_RESP__"; }
dl_uptodown() {
	local uptodown_dlurl=$1 version=$2 output=$3 arch=$4 _dpi=$5 _glv=${6:-false} pkg_name=${7:-}
	local apparch
	if [ "$arch" = "arm-v7a" ]; then arch="armeabi-v7a"; fi
	if [ "$arch" = all ]; then
		apparch=('arm64-v8a, armeabi-v7a, x86_64' 'arm64-v8a, armeabi-v7a, x86, x86_64' 'arm64-v8a, armeabi-v7a')
	else apparch=("$arch" 'arm64-v8a, armeabi-v7a, x86_64' 'arm64-v8a, armeabi-v7a, x86, x86_64' 'arm64-v8a, armeabi-v7a'); fi

	local op resp data_code i page_len versionURL="" is_bundle=false
	data_code=$($HTMLQ "#detail-app-name" --attribute data-code <<<"$__UPTODOWN_RESP__" | head -n 1)
	[ -n "$data_code" ] || return 1
	for i in {1..20}; do
		resp=$(req "${uptodown_dlurl}/apps/${data_code}/versions/${i}" -) || break
		page_len=$(jq -r '.data | if type == "array" then length else 0 end' <<<"$resp") || break
		[ "${page_len:-0}" -gt 0 ] || break
		if ! op=$(jq -e -r --arg v "$version" '.data | map(select(.version == $v)) | .[0] // empty' <<<"$resp"); then
			continue
		fi
		[ -n "$op" ] || continue
		if [ "$(jq -r '.kindFile // empty' <<<"$op")" = "xapk" ]; then is_bundle=true; fi
		if versionURL=$(jq -e -r '.versionURL // empty' <<<"$op"); then break; else return 1; fi
	done
	[ -n "$versionURL" ] || return 1
	versionURL=$(jq -e -r '.url + "/" + .extraURL + "/" + (.versionID | tostring)' <<<"$versionURL") || return 1
	resp=$(req "$versionURL" -) || return 1

	local data_version files node_arch file_type data_file_id n matched=false
	data_version=$($HTMLQ '.button.variants' --attribute data-version <<<"$resp" | head -n 1) || return 1
	if [ -n "$data_version" ]; then
		files=$(req "${uptodown_dlurl%/*}/app/${data_code}/version/${data_version}/files" - | jq -e -r .content) || return 1
		for ((n = 1; n < 12; n += 2)); do
			node_arch=$($HTMLQ ".content > p:nth-child($n)" --text <<<"$files" | awk '{$1=$1}1') || return 1
			[ -n "$node_arch" ] || break
			if ! isoneof "$node_arch" "${apparch[@]}"; then continue; fi
			file_type=$($HTMLQ -w -t "div.variant:nth-child($((n + 1))) > .v-file > span" <<<"$files") || return 1
			if [ "$file_type" = "xapk" ]; then is_bundle=true; else is_bundle=false; fi
			data_file_id=$($HTMLQ "div.variant:nth-child($((n + 1))) > .v-report" --attribute data-file-id <<<"$files" | head -n 1) || return 1
			[ -n "$data_file_id" ] || return 1
			resp=$(req "${uptodown_dlurl}/download/${data_file_id}-x" -) || return 1
			matched=true
			break
		done
		[ "$matched" = true ] || return 1
	fi
	local data_url
	data_url=$($HTMLQ "#detail-download-button" --attribute data-url <<<"$resp" | head -n 1) || return 1
	[ -n "$data_url" ] || return 1
	if [ "$is_bundle" = true ]; then
		req "https://dw.uptodown.com/dwn/${data_url}" "$output.apkm" || return 1
		merge_splits "${output}.apkm" "${output}" "$pkg_name"
	else
		req "https://dw.uptodown.com/dwn/${data_url}" "$output"
	fi
}
get_uptodown_pkg_name() { $HTMLQ --text "tr.full:nth-child(1) > td:nth-child(3)" <<<"$__UPTODOWN_RESP_PKG__" | head -n 1; }

# archive
dl_archive() {
	local url=$1 version=$2 output=$3 arch=$4
	local path version_clean=${version// /}
	path=$(grep -Fx "${__ARCHIVE_PKG_NAME__}-${version_clean#v}-${arch// /}.apk" <<<"$__ARCHIVE_RESP__") || return 1
	req "${url}/${path}" "$output"
}
get_archive_resp() {
	local r
	if [[ -v __CACHE_ARCHIVE_RESP__[$1] ]]; then
		__ARCHIVE_RESP__=${__CACHE_ARCHIVE_RESP__[$1]}
	else
		r=$(req "$1" -) || return 1
		[ -n "$r" ] || return 1
		__ARCHIVE_RESP__=$(sed -n 's;^<a href="\(.*\)"[^"]*;\1;p' <<<"$r")
		__CACHE_ARCHIVE_RESP__[$1]=$__ARCHIVE_RESP__
	fi
	__ARCHIVE_PKG_NAME__=$(awk -F/ '{print $NF}' <<<"$1")
}
get_archive_vers() { sed 's/^[^-]*-//;s/-\(all\|arm64-v8a\|arm-v7a\)\.apk//g' <<<"$__ARCHIVE_RESP__"; }
get_archive_pkg_name() { echo "$__ARCHIVE_PKG_NAME__"; }

patch_apk() {
	local stock_input=$1 patched_apk=$2 cli_jar=$3 patches_jar=$4
	shift 4
	local extra_args=("$@")
	if [ -z "${YTRVX_KEYSTORE_PATH-}" ] || [ -z "${YTRVX_KEYSTORE_PASSWORD-}" ]; then
		abort "YTRVX signing key is not configured. Set YTRVX_KEYSTORE_PATH and YTRVX_KEYSTORE_PASSWORD."
	fi
	if [ ! -f "$YTRVX_KEYSTORE_PATH" ]; then
		abort "YTRVX signing key was not found at the configured path."
	fi
	# Morphe CLI removes temp files by default (no --purge flag).
	local cmd=(
		env -u GITHUB_REPOSITORY -u GITHUB_TOKEN
		java -jar "$cli_jar" patch "$stock_input"
		-o "$patched_apk" -p "$patches_jar"
		--keystore="$YTRVX_KEYSTORE_PATH"
		--keystore-entry-password="$YTRVX_KEYSTORE_PASSWORD"
		--keystore-password="$YTRVX_KEYSTORE_PASSWORD"
		--signer=ytrvx --keystore-entry-alias=ytrvx
	)
	if [ "$OS" = Android ]; then cmd+=(--custom-aapt2-binary="$AAPT2"); fi
	cmd+=("${extra_args[@]}")
	pr "Patching '$(basename "$stock_input")' -> '$(basename "$patched_apk")'"
	if "${cmd[@]}"; then
		[ -f "$patched_apk" ]
	else
		rm -f -- "$patched_apk"
		return 1
	fi
}

check_sig() {
	local file=$1 pkg_name=$2
	if ! awk -v p="$pkg_name" '$2 == p { found=1 } END { exit !found }' sig.txt; then
		echo "No trusted signature configured for '$pkg_name' in sig.txt"
		return 1
	fi
	local out sigs=() sig
	out=$(java -jar "$APKSIGNER" verify --print-certs "$file" 2>&1) || {
		echo "$out"
		return 1
	}
	mapfile -t sigs < <(awk '/^Signer .*SHA-256/ { print $NF }' <<<"$out")
	if (( ${#sigs[@]} == 0 )); then
		echo "No SHA-256 signer digest found for '$pkg_name'"
		return 1
	fi
	for sig in "${sigs[@]}"; do
		echo "$pkg_name signature: ${sig}"
		if ! awk -v s="$sig" -v p="$pkg_name" '$1 == s && $2 == p { ok=1 } END { exit !ok }' sig.txt; then
			return 1
		fi
	done
}

build_rv() {
	local -n args=$1
	local version="" pkg_name=""
	local mode_arg=${args[build_mode]} version_mode=${args[version]}
	local app_name=${args[app_name]}
	local app_name_l=${app_name,,}
	app_name_l=${app_name_l// /-}
	local table=${args[table]}
	local dl_from=${args[dl_from]}
	local arch=${args[arch]}
	local arch_f="${arch// /}"
	local cli_jar=${args[cli]}
	local patches_jar=${args[ptjar]}

	local p_patcher_args=()
	if [ -n "${args[excluded_patches]}" ]; then parse_patch_args -d "${args[excluded_patches]}" p_patcher_args; fi
	if [ -n "${args[included_patches]}" ]; then parse_patch_args -e "${args[included_patches]}" p_patcher_args; fi
	[ "${args[exclusive_patches]}" = true ] && p_patcher_args+=("--exclusive")

	local tried_dl=() dl_p
	for dl_p in archive apkmirror uptodown; do
		if [ -z "${args[${dl_p}_dlurl]}" ]; then continue; fi
		if ! get_${dl_p}_resp "${args[${dl_p}_dlurl]}" || ! pkg_name=$(get_"${dl_p}"_pkg_name); then
			args[${dl_p}_dlurl]=""
			epr "ERROR: Could not find ${table} in ${dl_p}"
			continue
		fi
		if [[ ! $pkg_name =~ ^[A-Za-z0-9._]+$ ]]; then
			args[${dl_p}_dlurl]=""
			pkg_name=""
			epr "ERROR: Invalid package name from ${dl_p} for ${table}"
			continue
		fi
		tried_dl+=("$dl_p")
		dl_from=$dl_p
		break
	done
	if [ -z "$pkg_name" ]; then
		epr "empty pkg name, not building ${table}."
		return 1
	fi

	local cache_key="${cli_jar}|${patches_jar}|${pkg_name}" list_patches
	if [ -f "$cli_jar" ] && [ -f "$patches_jar" ] && [[ -v __LIST_PATCHES_CACHE__[$cache_key] ]]; then
		list_patches=${__LIST_PATCHES_CACHE__[$cache_key]}
	else
		if ! list_patches=$(java -jar "$cli_jar" list-patches --patches "$patches_jar" -f "$pkg_name" -v -p 2>&1); then
			epr "Unable to load patches for '${table}': ${list_patches}"
			return 1
		fi
		if [ -f "$cli_jar" ] && [ -f "$patches_jar" ]; then
			__LIST_PATCHES_CACHE__[$cache_key]=$list_patches
		fi
	fi
	if ! isoneof "$version_mode" auto latest beta && grep -qF 'Compatible versions:' <<<"$list_patches"; then
		if ! awk -v version="$version_mode" '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0 == version) found=1 } END { exit !found }' <<<"$list_patches"; then
			epr "Version '$version_mode' for '$table' is not listed as compatible by the selected patch bundle."
			return 1
		fi
		pr "Version '$version_mode' is listed by the patch bundle for '$table'."
	fi

	local get_latest_ver=false pkgvers
	if [ "$version_mode" = auto ]; then
		if [ -n "${args[included_patches]}" ] || [ -n "${args[excluded_patches]}" ] || [ "${args[exclusive_patches]}" = true ]; then
			abort "version='auto' cannot be used with custom patch selection for '$table'. Set an explicit supported version."
		fi
		if ! version=$(get_patch_last_supported_ver "$pkg_name" "$cli_jar" "$patches_jar"); then
			exit 1
		elif [ -z "$version" ]; then get_latest_ver=true; fi
	elif isoneof "$version_mode" latest beta; then
		get_latest_ver=true
		p_patcher_args+=("-f")
	else
		version=$version_mode
		p_patcher_args+=("-f")
	fi
	if [ "$get_latest_ver" = true ]; then
		if [ "$version_mode" = beta ]; then __AAV__="true"; else __AAV__="false"; fi
		pkgvers=$(get_"${dl_from}"_vers)
		version=$(get_highest_ver <<<"$pkgvers") || version=$(head -1 <<<"$pkgvers")
	fi
	if [ -z "$version" ] || [[ ! $version =~ ^[0-9A-Za-z._-]+$ ]]; then
		epr "invalid or empty version '${version}', not building ${table}."
		return 1
	fi

	if [ "$mode_arg" = module ]; then
		build_mode_arr=(module)
	elif [ "$mode_arg" = apk ]; then
		build_mode_arr=(apk)
	elif [ "$mode_arg" = both ]; then
		build_mode_arr=(apk module)
	fi

	pr "Choosing version '${version}' for ${table}"
	local version_f=${version// /}
	version_f=${version_f#v}
	local stock_apk="${TEMP_DIR}/${pkg_name}-${version_f}-${arch_f}.apk"
	__SPLITS_VERIFIED__=false
	if [ ! -f "$stock_apk" ]; then
		for dl_p in archive apkmirror uptodown; do
			if [ -z "${args[${dl_p}_dlurl]}" ]; then continue; fi
			pr "Downloading '${table}' from ${dl_p}"
			if ! isoneof "$dl_p" "${tried_dl[@]}"; then
				if ! get_${dl_p}_resp "${args[${dl_p}_dlurl]}"; then
					epr "ERROR: Could not get '${table}' from ${dl_p}"
					continue
				fi
			fi
			if ! dl_${dl_p} "${args[${dl_p}_dlurl]}" "$version" "$stock_apk" "$arch" "${args[dpi]}" "$get_latest_ver" "$pkg_name"; then
				epr "ERROR: Could not download '${table}' from ${dl_p} with version '${version}', arch '${arch}', dpi '${args[dpi]}'"
				continue
			fi
			break
		done
		if [ ! -s "$stock_apk" ]; then
			epr "All APK sources failed for '${table}' version '${version}'. Review config.toml and upstream supported versions."
			return 1
		fi
	fi
	local OP
	if [ "$__SPLITS_VERIFIED__" != true ]; then
		if ! OP=$(check_sig "$stock_apk" "$pkg_name" 2>&1); then
			rm -f -- "$stock_apk"
			epr "$pkg_name not building, apk signature mismatch '$stock_apk': $OP"
			return 1
		fi
	fi
	log "${table}: ${version}"

	local microg_patch
	microg_patch=$(grep "^Name: " <<<"$list_patches" | grep -i -m1 "gmscore\|microg" || :)
	microg_patch=${microg_patch#*: }
	if [ -n "$microg_patch" ]; then
		local filtered_args=() i=0
		while (( i < ${#p_patcher_args[@]} )); do
			if [[ ${p_patcher_args[i]} == "-d" || ${p_patcher_args[i]} == "-e" ]] && (( i + 1 < ${#p_patcher_args[@]} )) && [ "${p_patcher_args[i+1]}" = "$microg_patch" ]; then
				epr "Cannot include/exclude MicroG patch; handled automatically by builder."
				i=$((i + 2))
				continue
			fi
			filtered_args+=("${p_patcher_args[i]}")
			i=$((i + 1))
		done
		p_patcher_args=("${filtered_args[@]}")
	fi

	if [ -n "${args[patcher_args]}" ]; then
		local extra_cli_args=()
		read -r -a extra_cli_args <<<"${args[patcher_args]}"
		p_patcher_args+=("${extra_cli_args[@]}")
	fi

	local patcher_args patched_apk build_mode patch_input stripped_apk
	local rv_brand_f=${args[rv_brand],,}
	rv_brand_f=${rv_brand_f// /-}
	for build_mode in "${build_mode_arr[@]}"; do
		patcher_args=("${p_patcher_args[@]}")
		pr "Building '${table}' in '$build_mode' mode"
		if [ -n "$microg_patch" ]; then
			patched_apk="${TEMP_DIR}/${app_name_l}-${rv_brand_f}-${version_f}-${arch_f}-${build_mode}.apk"
			if [ "$build_mode" = apk ]; then
				patcher_args+=(-e "$microg_patch")
			elif [ "$build_mode" = module ]; then
				patcher_args+=(-d "$microg_patch")
			fi
		else
			patched_apk="${TEMP_DIR}/${app_name_l}-${rv_brand_f}-${version_f}-${arch_f}.apk"
		fi

		patch_input="$stock_apk"
		stripped_apk=""
		if [ "${args[riplib]}" = true ]; then
			stripped_apk="${stock_apk}.${build_mode}.stripped.apk"
			cp -f "$stock_apk" "$stripped_apk" || return 1
			if [ "$build_mode" = module ]; then
				zip -d "$stripped_apk" "lib/*" >/dev/null 2>&1 || :
			elif [ "$arch" = "arm64-v8a" ]; then
				zip -d "$stripped_apk" "lib/armeabi-v7a/*" "lib/x86_64/*" "lib/x86/*" >/dev/null 2>&1 || :
			elif [ "$arch" = "arm-v7a" ]; then
				zip -d "$stripped_apk" "lib/arm64-v8a/*" "lib/x86_64/*" "lib/x86/*" >/dev/null 2>&1 || :
			else
				zip -d "$stripped_apk" "lib/x86_64/*" "lib/x86/*" >/dev/null 2>&1 || :
			fi
			patch_input="$stripped_apk"
		fi

		if [ "${NORB:-}" != true ] || [ ! -f "$patched_apk" ]; then
			if ! patch_apk "$patch_input" "$patched_apk" "$cli_jar" "$patches_jar" "${patcher_args[@]}"; then
				[ -n "$stripped_apk" ] && rm -f -- "$stripped_apk"
				epr "Building '${table}' failed!"
				return 1
			fi
		fi
		[ -n "$stripped_apk" ] && rm -f -- "$stripped_apk"

		if [ "$build_mode" = apk ]; then
			local apk_output="${BUILD_DIR}/${app_name_l}-${rv_brand_f}-v${version_f}-${arch_f}.apk"
			mv -f "$patched_apk" "$apk_output"
			pr "Built ${table} (non-root): '${apk_output}'"
			continue
		fi
		local base_template
		base_template=$(mktemp -d -p "$TEMP_DIR") || return 1
		cp -a "$MODULE_TEMPLATE_DIR/." "$base_template" || { rm -rf -- "$base_template"; return 1; }
		local upj="${args[module_prop_name]}-update.json"

		module_config "$base_template" "$pkg_name" "$version" "$arch"

		local patches_ver
		patches_ver=$(basename "$patches_jar" | sed -E 's/^[^0-9]*([0-9].*)\.[^.]+$/\1/')
		module_prop \
			"${args[module_prop_name]}" \
			"${app_name} ${args[rv_brand]}" \
			"${version} (patches ${patches_ver})" \
			"${app_name} ${args[rv_brand]} Magisk module" \
			"${args[module_author]}" \
			"https://raw.githubusercontent.com/${GITHUB_REPOSITORY-}/update/${upj}" \
			"$base_template"

		local module_output="${app_name_l}-${rv_brand_f}-magisk-v${version_f}-${arch_f}.zip"
		pr "Packing module ${table}"
		ln "$patched_apk" "${base_template}/base.apk" 2>/dev/null || cp -f "$patched_apk" "${base_template}/base.apk"
		if [ "${args[include_stock]}" = true ]; then
			ln "$stock_apk" "${base_template}/${pkg_name}.apk" 2>/dev/null || cp -f "$stock_apk" "${base_template}/${pkg_name}.apk"
		fi
		if ! (
			cd "$base_template" || exit 1
			zip -"$COMPRESSION_LEVEL" -FSqr "${CWD}/${BUILD_DIR}/${module_output}" .
		); then
			rm -rf -- "$base_template" "$patched_apk"
			return 1
		fi
		rm -rf -- "$base_template" "$patched_apk"
		pr "Built ${table} (root): '${BUILD_DIR}/${module_output}'"
	done
}

parse_patch_args() {
	local flag=$1 raw=$2
	local -n out_arr=$3
	local rest="$raw"
	while [[ $rest =~ \"([^\"]+)\"(.*) ]]; do
		out_arr+=("$flag" "${BASH_REMATCH[1]}")
		rest="${BASH_REMATCH[2]}"
	done
	return 0
}

module_config() {
	local ma=""
	if [ "$4" = "arm64-v8a" ]; then
		ma="arm64"
	elif [ "$4" = "arm-v7a" ]; then
		ma="arm"
	fi
	printf "PKG_NAME='%s'\nPKG_VER='%s'\nMODULE_ARCH='%s'\n" "$2" "$3" "$ma" >"$1/config"
}
module_prop() {
	echo "id=${1}
name=${2}
version=v${3}
versionCode=${NEXT_VER_CODE}
author=${5}
description=${4}" >"${7}/module.prop"

	if [ "$ENABLE_MAGISK_UPDATE" = true ]; then echo "updateJson=${6}" >>"${7}/module.prop"; fi
}
