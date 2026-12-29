#!/usr/bin/env bash
# Offline regression checks for downloader, signature, and target failure paths.
set -euo pipefail
unset GITHUB_REPOSITORY GITHUB_TOKEN
source utils.sh
TEMP_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEMP_DIR"' EXIT

# Interrupted temp file must not block fallback.
printf partial > "$TEMP_DIR/tmp.input.apk"
curl() { return 22; }
if _req https://example.org/input.apk "$TEMP_DIR/input.apk"; then
	echo 'Failed download reported success' >&2
	exit 1
fi
test ! -e "$TEMP_DIR/tmp.input.apk"
test ! -e "$TEMP_DIR/input.apk"

curl() {
	while (($#)); do
		if [ "$1" = -o ]; then printf apk > "$2"; return; fi
		shift
	done
	return 1
}
_req https://example.org/fallback.apk "$TEMP_DIR/input.apk"
test "$(cat "$TEMP_DIR/input.apk")" = apk

# Archive lookup must match exact version argument.
__ARCHIVE_PKG_NAME__=com.google.android.youtube
__ARCHIVE_RESP__=$'com.google.android.youtube-21x16x256-all.apk\ncom.google.android.youtube-21.16.256-all.apk'
version_f=wrong
req() { test "$1" = 'https://example.org/com.google.android.youtube-21.16.256-all.apk'; }
dl_archive https://example.org 21.16.256 ignored all
if dl_archive https://example.org 21.13.164 ignored all; then
	echo 'Missing archive version reported success' >&2
	exit 1
fi

# Reject missing or ambiguous release assets.
gh_req() { printf '%s' "$TEST_RELEASE"; }
for TEST_RELEASE in \
	'{"tag_name":"v1","assets":[]}' \
	'{"tag_name":"v1","assets":[{"name":"one.jar"},{"name":"two.jar"}]}'; do
	if failure=$(get_prebuilts Example/Desktop v1 Example/Patches v1 2>&1); then
		echo 'Missing or ambiguous asset reported success' >&2
		exit 1
	fi
	if [[ $failure != *'Expected exactly one .jar asset'* ]]; then
		echo "Unexpected asset error: $failure" >&2
		exit 1
	fi
done

# get_prebuilts must reject SHA-256 mismatch and emit changelog.md on cache hit.
(
	mkdir -p "$TEMP_DIR/example-rv"
	printf 'cli-bytes' > "$TEMP_DIR/example-rv/cli-1.0.jar"
	printf 'patch-bytes' > "$TEMP_DIR/example-rv/patches-1.0.mpp"
	cli_sha=$(sha256sum "$TEMP_DIR/example-rv/cli-1.0.jar" | awk '{print $1}')
	patch_sha=$(sha256sum "$TEMP_DIR/example-rv/patches-1.0.mpp" | awk '{print $1}')
	java() { printf 'Supports mpp files\n'; }
	gh_dl() { echo 'gh_dl should not run on valid cache hit' >&2; return 1; }
	gh_req() {
		if [[ $1 == *"/Desktop/"* ]]; then
			printf '{"tag_name":"v1.0","assets":[{"name":"cli-1.0.jar","url":"https://example.org/cli","digest":"sha256:%s"}]}' "$cli_sha"
		else
			printf '{"tag_name":"v1.0","assets":[{"name":"patches-1.0.mpp","url":"https://example.org/p","digest":"sha256:%s"}]}' "$patch_sha"
		fi
	}
	get_prebuilts Example/Desktop v1.0 Example/Patches v1.0 >/dev/null
	grep -qx 'CLI: Example/cli-1.0.jar  ' "$TEMP_DIR/example-rv/changelog.md"
	grep -qx 'Patches: Example/patches-1.0.mpp  ' "$TEMP_DIR/example-rv/changelog.md"

	gh_dl() { printf 'bad-bytes' > "$1"; }
	gh_req() {
		printf '{"tag_name":"v2.0","assets":[{"name":"cli-2.0.jar","url":"https://example.org/cli2","digest":"sha256:0000000000000000000000000000000000000000000000000000000000000000"}]}'
	}
	if get_prebuilts Example/Desktop v2.0 Example/Patches v2.0 >/dev/null 2>&1; then
		echo 'Checksum mismatch reported success' >&2
		exit 1
	fi
	test ! -e "$TEMP_DIR/example-rv/cli-2.0.jar"
)

# Multi-word, single-quoted, and metacharacter patch names must not break or execute.
set_prebuilts
toml_prep config.toml
for table_name in Music-Extended YouTube-Extended; do
	t=$(toml_get_table "$table_name")
	selected=$(toml_get "$t" excluded-patches)
	parsed=()
	parse_patch_args -d "$selected" parsed
	if [ "${#parsed[@]}" -ne 2 ] || [ "${parsed[0]}" != "-d" ] || [ "${parsed[1]}" != "Custom branding" ]; then
		echo "Unexpected patch arguments for $table_name: ${parsed[*]}" >&2
		exit 1
	fi
done
parsed=()
parse_patch_args -d "\"Hide 'Get Music Premium'\" \"\$(exit 99)\"" parsed
if [ "${#parsed[@]}" -ne 4 ] || [ "${parsed[1]}" != "Hide 'Get Music Premium'" ] || [ "${parsed[3]}" != '$(exit 99)' ]; then
	echo "Patch argument parser corrupted quote or metacharacter: ${parsed[*]}" >&2
	exit 1
fi

# check_sig must fail closed on unknown packages.
if check_sig /dev/null com.unknown.example >/dev/null 2>&1; then
	echo 'Unknown package passed check_sig' >&2
	exit 1
fi

# merge_splits must verify constituent split signatures before merging.
(
	verify_sha256() { return 0; }
	gh_dl() { :; }
	check_sig() { return 1; }
	java() { echo 'APKEditor must not run on unverified split' >&2; exit 99; }
	python3 - "$TEMP_DIR/sample.apkm" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    zf.writestr("base.apk", "unsigned")
PY
	if merge_splits "$TEMP_DIR/sample.apkm" "$TEMP_DIR/out.apk" com.google.android.youtube >/dev/null 2>&1; then
		echo 'Unverified split bundle passed merge_splits' >&2
		exit 1
	fi
)

# Failed targets and unsigned APKs must return non-zero to build.sh.
declare -A app_args=(
	[build_mode]=both [version]=21.16.256 [app_name]=YouTube
	[table]=YouTube [dl_from]=archive [arch]=all
	[excluded_patches]='' [included_patches]='' [exclusive_patches]=false
	[archive_dlurl]=https://example.org [apkmirror_dlurl]='' [uptodown_dlurl]=''
	[dpi]=nodpi [rv_brand]=YTRVX [patcher_args]='' [riplib]=false
	[cli]=unused [ptjar]=unused
)
get_archive_resp() { return 0; }
get_archive_pkg_name() { echo com.google.android.youtube; }
java() { echo 'PatchDefinition missing' >&2; return 1; }
if failure=$(build_rv app_args 2>&1); then
	echo 'Failed patch listing reported success' >&2
	exit 1
fi
if [[ $failure != *'PatchDefinition missing'* ]]; then
	echo 'Patch listing error was hidden' >&2
	exit 1
fi
java() { printf 'Compatible versions:\n\t21.30.216\n'; }
if failure=$(build_rv app_args 2>&1); then
	echo 'Unsupported version reported success' >&2
	exit 1
fi
if [[ $failure != *'not listed as compatible'* ]]; then
	echo "Unexpected compatibility error: $failure" >&2
	exit 1
fi
java() { printf 'Name: Example patch\nCompatible versions:\n\t21.16.256\n'; }
dl_archive() { return 1; }
if build_rv app_args; then
	echo 'Unavailable APK reported success' >&2
	exit 1
fi
printf fixture > "$TEMP_DIR/com.google.android.youtube-21.16.256-all.apk"
java() {
	if [ "${2-}" = "$APKSIGNER" ]; then
		echo 'ERROR: Missing META-INF/MANIFEST.MF'
		return 1
	fi
	printf 'Name: Example patch\nCompatible versions:\n\t21.16.256\n'
}
if build_rv app_args; then
	echo 'Unsigned APK bypassed signature check' >&2
	exit 1
fi
test ! -e "$TEMP_DIR/com.google.android.youtube-21.16.256-all.apk"
printf fixture > "$TEMP_DIR/com.google.android.youtube-21.16.256-all.apk"
check_sig() { return 0; }
log() { :; }
patch_apk() { return 1; }
if build_rv app_args; then
	echo 'Failed patch reported success' >&2
	exit 1
fi

# microg_patch filtering loop must succeed at i=0 under set -e and strip manual entries.
(
	app_args[excluded_patches]='"Custom branding" "MicroG support"'
	app_args[build_mode]=apk
	app_args[version]=21.16.256
	java() { printf 'Name: MicroG support\nCompatible versions:\n\t21.16.256\n'; }
	patch_apk() {
		local out=$2
		shift 4
		local joined="$*"
		[[ $joined == *"-d Custom branding"* ]] || { echo "Lost Custom branding: $joined" >&2; exit 99; }
		[[ $joined != *"-d MicroG support"* ]] || { echo "Manual MicroG exclusion leaked: $joined" >&2; exit 99; }
		[[ $joined == *"-e MicroG support"* ]] || { echo "Missing automatic MicroG include: $joined" >&2; exit 99; }
		touch "$out"
	}
	mkdir -p "$TEMP_DIR/build"
	BUILD_DIR="$TEMP_DIR/build"
	build_rv app_args >/dev/null
	test -f "$TEMP_DIR/build/youtube-ytrvx-v21.16.256-all.apk"
)

# config_update must match exact patch assets when PATCH_EXT is unset.
(
	cd "$TEMP_DIR"
	PATCH_EXT=""
	DEF_PATCHES_SRC="MorpheApp/morphe-patches"
	DEF_PATCHES_VER="v2.4.0"
	gh_req() { printf '{"assets":[{"name":"patches-2.4.0.mpp"},{"name":"patches-2.4.0.mpp.asc"},{"name":"patches.json"}]}'; }
	printf 'Patches: MorpheApp/patches-2.4.0.mpp  \n' > build.md
	if [ -n "$(config_update)" ]; then
		echo 'config_update falsely triggered when current patch bundle matches build.md' >&2
		exit 1
	fi
	printf 'Patches: MorpheApp/patches-2.4.0.mpp.extra  \n' > build.md
	if ! config_update | grep -q '"YouTube-Extended"'; then
		echo 'config_update matched substring instead of exact asset' >&2
		exit 1
	fi
	printf 'Patches: MorpheApp/patches-2.3.0.mpp  \n' > build.md
	if ! config_update | grep -q '"YouTube-Extended"'; then
		echo 'config_update failed to detect updated patch bundle' >&2
		exit 1
	fi
)

echo 'Download, signature, and target failure regression checks passed'
