#!/bin/bash
# 构建 LinkDownloader iOS 版 IPA（不签名）。
# 使用前请先接受 Xcode 许可：sudo xcodebuild -license
# 生成的 IPA 在 dist/LinkDownloader.ipa，可用 AltStore / Sideloadly / 爱思助手 等自行签名安装。
set -euo pipefail
cd "$(dirname "$0")"

# 准备 xcodegen（不存在则自动下载到仓库根的 .tools/，不提交进 git）
XCODEGEN="$(cd .. && pwd)/.tools/xcodegen/bin/xcodegen"
if [ ! -x "$XCODEGEN" ]; then
  echo "==> 下载 xcodegen"
  mkdir -p "$(dirname "$XCODEGEN")/.."
  curl -sSL -o /tmp/xcodegen.zip "https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip"
  unzip -o -q /tmp/xcodegen.zip -d "$(cd .. && pwd)/.tools/"
fi

DIST="$(pwd)/dist"

echo "==> 1/3 生成 Xcode 工程"
"$XCODEGEN" generate

echo "==> 2/3 编译（iphoneos, 不签名）"
rm -rf build "$DIST"
xcodebuild \
  -project LinkDownloader.xcodeproj \
  -scheme LinkDownloader \
  -configuration Release \
  -sdk iphoneos \
  -archivePath build/LinkDownloader.xcarchive \
  archive \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS=""

APP="build/LinkDownloader.xcarchive/Products/Applications/LinkDownloader.app"
if [ ! -d "$APP" ]; then
  echo "错误：没找到编译产物 $APP" >&2
  exit 1
fi

echo "==> 3/3 ad-hoc 签名并打包 IPA"
# 用 ad-hoc 身份签一遍，生成 _CodeSignature，让全能签等签名工具能识别/重签
if [ -d "$APP/Frameworks/Python.framework" ]; then
  codesign --force --sign - "$APP/Frameworks/Python.framework" 2>/dev/null || true
fi
codesign --force --sign - "$APP"
mkdir -p "$DIST/Payload"
cp -R "$APP" "$DIST/Payload/"
(
  cd "$DIST"
  rm -f LinkDownloader.ipa
  zip -qry LinkDownloader.ipa Payload
  rm -rf Payload
)
echo "完成：$DIST/LinkDownloader.ipa"
ls -lh "$DIST/LinkDownloader.ipa"
