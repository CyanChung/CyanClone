#!/bin/zsh
# 从正式版 DMG 生成两份 GitHub Release 附件。只在本机签名，不推送。
set -euo pipefail

cd "${0:A:h}"
version="${1:?用法: ./publish_update.sh 2.0 说明文字 [DMG路径]}"
notes="${2:?需要填写本版更新说明}"
source_dmg="${3:-Cyan-Clone.dmg}"
repo="https://github.com/CyanChung/CyanClone"
public_key="so6xqs4eUp11SDiJ9Pb3nnHxbrJafG973Ls9NXNgS7I="
fail() { print -u2 -r -- "$1"; exit 1; }
[[ "$version" =~ ^[0-9]+([.][0-9]+){1,2}$ ]] || fail "请传入数字版本号，例如 2.0"
[[ -f "$source_dmg" ]] || fail "找不到正式版 DMG，请先构建。"
asset="CyanClone-$version.dmg"
prefix="$repo/releases/download/v$version/"
dest="release/v$version"
[[ ! -e "$dest" ]] || fail "已存在 $dest，请先核对原有附件。"

# -p 只查询已有公钥。生成新密钥会使旧版无法验证更新。
key=$(Vendor/bin/generate_keys -p) || fail "未找到原 Sparkle 签名密钥，请在上次发版的 Mac 登录原钥匙串。"
[[ "$key" == "$public_key" ]] || fail "钥匙串公钥与已发布版本不一致，已停止。"

mkdir -p release
work=$(mktemp -d "$PWD/release/.sign.XXXXXX")
mount_dir="$work/volume"
mounted=0
cleanup() {
    if (( mounted )); then
        hdiutil detach "$mount_dir" -quiet || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$mount_dir" "$work/archives"
archive="$work/archives/$asset"
cp -X "$source_dmg" "$archive"
hdiutil verify -quiet "$archive"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount_dir" "$archive"
mounted=1
app="$mount_dir/Cyan Clone.app"
codesign --verify --deep --strict "$app"
field() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
[[ "$(field CFBundleIdentifier)" == com.cyan.cyanclone && "$(field CFBundleShortVersionString)" == "$version" ]] || fail "DMG 不是指定版本的正式版。"
[[ "$(field SUPublicEDKey)" == "$public_key" && "$(field SUFeedURL)" == "$repo/releases/latest/download/appcast.xml" ]] || fail "更新公钥或地址不符。"
[[ "$(field SUEnableAutomaticChecks)" == true && "$(field SUAutomaticallyUpdate)" == true ]] || fail "自动更新未启用。"
build=$(field CFBundleVersion)
[[ "$build" == <-> ]] || fail "内部版本号无效。"
minimum=$(field LSMinimumSystemVersion)
hdiutil detach -quiet "$mount_dir"
mounted=0

printf '## %s\n%s\n' "$version" "$notes" > "$work/archives/CyanClone-$version.md"
Vendor/bin/generate_appcast --download-url-prefix "$prefix" \
    --release-notes-url-prefix "$prefix" --embed-release-notes \
    --maximum-deltas 0 --disable-signing-warning "$work/archives"

feed="$work/archives/appcast.xml"
xml() { /usr/bin/xmllint --nonet --xpath "$1" "$feed"; }
item="/rss/channel/item"
[[ "$(xml "count($item)")" == 1 && "$(xml "count($item/enclosure)")" == 1 ]] || fail "更新条目数异常。"
sparkle="namespace-uri()='http://www.andymatuschak.org/xml-namespaces/sparkle'"
value() { xml "string($item/*[$sparkle and local-name()='$1'])"; }
[[ "$(value shortVersionString)" == "$version" && "$(value version)" == "$build" && "$(value minimumSystemVersion)" == "$minimum" ]] || fail "appcast 版本信息与安装包不符。"
[[ "$(xml "string($item/enclosure/@url)")" == "$prefix$asset" ]] || fail "下载地址不符。"
[[ "$(xml "string($item/enclosure/@length)")" == "$(stat -f %z "$archive")" ]] || fail "下载长度不符。"
sig=$(xml "string($item/enclosure/@*[$sparkle and local-name()='edSignature'])")
[[ -n "$sig" ]] || fail "缺少 Sparkle 签名。"
Vendor/bin/sign_update --verify "$archive" "$sig"
cmp "$source_dmg" "$archive"
mkdir "$work/verified"
mv "$archive" "$feed" "$work/verified/"
mv "$work/verified" "$dest"
print -r -- "已核验 $version (Build $build)。仅上传 $dest/ 中的 $asset 和 appcast.xml。"
print -r -- "核对下载地址 $prefix$asset"
