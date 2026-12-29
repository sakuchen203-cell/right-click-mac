#!/bin/zsh
# 构建 右键助手.app（只需要命令行工具，不需要 Xcode）。产物：build.noindex/右键助手.app
set -e
cd "${0:A:h}"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk   # 27 SDK 的 SwiftUI 宏需要完整 Xcode
[[ -d $SDK ]] || SDK=$(xcrun --show-sdk-path)
T=arm64-apple-macos13.0
OUT=build.noindex; APP=$OUT/右键助手.app; X=$APP/Contents/PlugIns/FinderMenu.appex
[[ -d Resources/Templates ]] || python3 tools/make_templates.py Resources/Templates
rm -rf $APP; mkdir -p $APP/Contents/{MacOS,Resources,Frameworks} $X/Contents/MacOS
F=(-O -swift-version 5 -sdk $SDK -target $T)
swiftc $F -o $APP/Contents/MacOS/RightClickHelper Shared/*.swift App/*.swift & a=$!
swiftc $F -parse-as-library -application-extension -module-name FinderMenu -Xlinker -e -Xlinker _NSExtensionMain -o $X/Contents/MacOS/FinderMenu Shared/*.swift Ext/*.swift & b=$!
if [[ ! -f Resources/AppIcon.icns ]]; then
  I=$OUT/AppIcon.iconset; mkdir -p $I; swiftc -sdk $SDK -target $T tools/make_icon.swift -o $OUT/make_icon; $OUT/make_icon $I; iconutil -c icns $I -o Resources/AppIcon.icns
fi
wait $a; wait $b
cp App/Info.plist $APP/Contents/; cp Ext/Info.plist $X/Contents/
cp -R Resources/ $APP/Contents/Resources/; cp vendor/7zz $APP/Contents/Resources/; cp vendor/*.dylib $APP/Contents/Frameworks/; cp -R vendor/Licenses $APP/Contents/Resources/
# 固定用本机证书「快截本机签名」：签名身份不变，更新后不用重新授权。别人的电脑上没有，改用临时签名
CERT=28C21CE8D8524716EBF0F99531A37D843725EF41
security find-identity -p codesigning | grep -q $CERT || { echo "注意：没有证书「快截本机签名」，改用临时签名"; CERT=-; }
codesign -f -s $CERT $APP/Contents/Resources/7zz $APP/Contents/Frameworks/*.dylib
codesign -f -s $CERT --entitlements Ext/ext.entitlements $X
codesign -f -s $CERT $APP
codesign --verify --deep --strict $APP && echo "构建完成：$PWD/$APP"
