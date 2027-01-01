#!/bin/zsh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Cyan Clone"
ZIP_NAME="Cyan-Clone.zip"
TRIAL=false
if [[ "${1:-}" == "--trial" ]]; then
  TRIAL=true
  APP_NAME="Cyan Clone Trial"
  ZIP_NAME="Cyan-Clone-Trial.zip"
  shift
fi
if (( $# != 0 )); then
  echo "用法：$0 [--trial]" >&2
  exit 2
fi

BUILD_TMP="$(mktemp -d)"
trap 'rm -rf "$BUILD_TMP"' EXIT
APP="$BUILD_TMP/$APP_NAME.app"
BIN="$APP/Contents/MacOS/CyanClone"

echo "› 编译 Swift 源码…"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
swiftc \
  -O \
  -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -F "$HERE/Vendor" \
  -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$BIN" \
  "$HERE"/Sources/*.swift

cp -R "$HERE/Vendor/Sparkle.framework" "$APP/Contents/Frameworks/"

echo "› 写入 Info.plist…"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Cyan Clone</string>
    <key>CFBundleDisplayName</key>
    <string>Cyan Clone</string>
    <key>CFBundleExecutable</key>
    <string>CyanClone</string>
    <key>CFBundleIdentifier</key>
    <string>com.cyan.cyanclone</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleVersion</key>
    <string>46</string>
    <key>SUFeedURL</key>
    <string>https://github.com/CyanChung/CyanClone/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>so6xqs4eUp11SDiJ9Pb3nnHxbrJafG973Ls9NXNgS7I=</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUAutomaticallyUpdate</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>zh_CN</string>
        <string>en</string>
    </array>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key>
    <string>本地索引，数据不出本机</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>需要读取移动硬盘的目录层级与文件名，以便建立可离线浏览的目录索引。不会复制或读取文件内容。</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>读取桌面文件夹的目录结构以建立索引。</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>读取文稿文件夹的目录结构以建立索引。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>读取下载文件夹的目录结构以建立索引。</string>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.cyan.cyanclone.library</string>
            <key>UTTypeDescription</key>
            <string>Cyan Clone 数据文件</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>cyan</string>
                </array>
                <key>public.mime-type</key>
                <string>application/x-cyan</string>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.cyan.cyanclone.workspace</string>
            <key>UTTypeDescription</key>
            <string>Cyan Clone 工作库</string>
            <key>UTTypeConformsTo</key>
            <array><string>com.apple.package</string></array>
            <key>UTTypeIconFile</key>
            <string>AppIcon.icns</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>cclibrary</string></array>
            </dict>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Cyan Clone 数据文件</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.cyan.cyanclone.library</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Cyan Clone 工作库</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSTypeIsPackage</key>
            <true/>
            <key>CFBundleTypeIconFile</key>
            <string>AppIcon.icns</string>
            <key>LSItemContentTypes</key>
            <array><string>com.cyan.cyanclone.workspace</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

if $TRIAL; then
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleName $APP_NAME" \
    -c "Set :CFBundleDisplayName $APP_NAME" \
    -c 'Set :CFBundleIdentifier com.cyan.cyanclone.trial' \
    -c 'Add :CyanCloneIsTrial bool true' \
    -c 'Delete :SUFeedURL' \
    -c 'Delete :SUPublicEDKey' \
    -c 'Set :SUEnableAutomaticChecks false' \
    -c 'Set :SUAutomaticallyUpdate false' \
    -c 'Set :CFBundleDocumentTypes:0:LSHandlerRank Alternate' \
    "$APP/Contents/Info.plist"
fi

if [ -f "$HERE/AppIcon.icns" ]; then
  cp "$HERE/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" >/dev/null
fi

if [ -d "$HERE/Resources" ]; then
  cp -R "$HERE/Resources/." "$APP/Contents/Resources/"
fi

# 声明中文环境：保存/打开面板这类系统 UI 才会跟着说中文
mkdir -p "$APP/Contents/Resources/zh-Hans.lproj" "$APP/Contents/Resources/zh_CN.lproj"
LOCAL_NAME="Cyan Clone"
if $TRIAL; then LOCAL_NAME="Cyan Clone 试用版"; fi
printf '"CFBundleName" = "%s";\n"CFBundleDisplayName" = "%s";\n' "$LOCAL_NAME" "$LOCAL_NAME" > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
cp "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" "$APP/Contents/Resources/zh_CN.lproj/InfoPlist.strings"
: > "$APP/Contents/Resources/zh-Hans.lproj/Localizable.strings"
: > "$APP/Contents/Resources/zh_CN.lproj/Localizable.strings"

echo "› 签名 Sparkle 组件与 App…"
FW="$APP/Contents/Frameworks/Sparkle.framework"
B="$FW/Versions/B"
SIGN() { codesign --force --sign - "$1"; }
# Sparkle 的嵌套 XPC / Autoupdate / Updater.app 必须由内向外单独签，
# --deep 一把梭会导致 XPC 服务签名无效、更新安装失败。
SIGN "$B/XPCServices/Downloader.xpc"
SIGN "$B/XPCServices/Installer.xpc"
SIGN "$B/Autoupdate"
SIGN "$B/Updater.app"
SIGN "$FW"
SIGN "$APP"
codesign --verify --deep --strict "$APP"

echo "› 打包 ZIP…"
ZIP="$BUILD_TMP/$ZIP_NAME"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
rm -rf "$HERE/$APP_NAME.app"
mv "$APP" "$HERE/$APP_NAME.app"
mv -f "$ZIP" "$HERE/$ZIP_NAME"
echo "✔ 已生成: $HERE/$APP_NAME.app"
echo "✔ 已生成: $HERE/$ZIP_NAME"

if $TRIAL; then exit 0; fi

echo "› 打包 DMG…"
DMG_TMP="$BUILD_TMP/dmg"
mkdir "$DMG_TMP"
cp -R "$HERE/$APP_NAME.app" "$DMG_TMP/"
ln -s /Applications "$DMG_TMP/Applications"
DMG="$BUILD_TMP/Cyan-Clone.dmg"
if ! hdiutil create -volname "Cyan Clone" -srcfolder "$DMG_TMP" -ov -format UDZO -quiet "$DMG"; then
  # 没有可用磁盘设备的构建环境也能离线生成只读 HFS+ 映像。
  echo "› 使用 HFS+ 母盘生成压缩映像…"
  master="$BUILD_TMP/master.dmg"
  hdiutil makehybrid -hfs -hfs-volume-name "Cyan Clone" -o "$master" "$DMG_TMP"
  hdiutil convert -ov -format UDZO -o "$DMG" "$master"
fi
hdiutil verify -quiet "$DMG"
mv -f "$DMG" "$HERE/Cyan-Clone.dmg"

echo "✔ 已生成: $HERE/Cyan-Clone.dmg"
