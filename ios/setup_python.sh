#!/bin/bash
# 准备嵌入的 Python 运行时与依赖（一次性 / 可重复执行）。
# 产物不提交进 git，由本脚本重新生成：
#   Frameworks/Python.xcframework    —— BeeWare Python-Apple-support 3.13（iOS 设备 + 模拟器切片）
#   LinkDownloader/python/           —— 标准库 + lib-dynload + site-packages + app 核心模块 + ios_bridge.py
set -euo pipefail
cd "$(dirname "$0")"

PY_VER="3.13"
PY_BUILD="b19"
PY_TARBALL="Python-${PY_VER}-iOS-support.${PY_BUILD}.tar.gz"
PY_URL="https://github.com/beeware/Python-Apple-support/releases/download/${PY_VER}-${PY_BUILD}/${PY_TARBALL}"

YTDLP="2026.12.12"
YTDLP_EJS="0.9.0"

ROOT="$(cd .. && pwd)"
SRC_APP="$ROOT/src/app"
WORK="/tmp/linkdl-setup"
DST="$ROOT/ios/LinkDownloader/python"

echo "==> 下载 Python 运行时"
mkdir -p "$WORK" "$ROOT/ios/Frameworks"
curl -sSL -o "$WORK/$PY_TARBALL" "$PY_URL"

echo "==> 解压运行时"
rm -rf "$WORK/extract"
mkdir -p "$WORK/extract"
tar xzf "$WORK/$PY_TARBALL" -C "$WORK/extract"
XC="$WORK/extract/Python.xcframework"

echo "==> 复制 Python.xcframework"
rm -rf "$ROOT/ios/Frameworks/Python.xcframework"
cp -R "$XC" "$ROOT/ios/Frameworks/"

echo "==> 组装 python/ 目录（标准库 + 设备端扩展模块）"
rm -rf "$DST"
mkdir -p "$DST/lib/python${PY_VER}"
cp -R "$XC/lib/python${PY_VER}/." "$DST/lib/python${PY_VER}/"
cp -R "$XC/ios-arm64/lib-arm64/python${PY_VER}/lib-dynload" "$DST/lib/python${PY_VER}/lib-dynload"

echo "==> 裁剪不必要的标准库"
STD="$DST/lib/python${PY_VER}"
rm -rf "$STD/test" "$STD/idlelib" "$STD/ensurepip" "$STD/tkinter" "$STD/lib2to3" \
       "$STD/turtledemo" "$STD/turtle.py" "$STD/venv"
find "$STD" -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
cd "$STD/lib-dynload"
rm -f _testbuffer* _testcapi* _testclinic* _testexternalinspection* _testimportmultiple* \
      _testinternalcapi* _testlimitedcapi* _testmultiphase* _testsinglephase* _ctypes_test* \
      _xxtestfuzz* xxlimited* xxsubtype* _interpchannels* _interpqueues* _interpreters* 2>/dev/null || true
cd "$ROOT/ios"

echo "==> 下载纯 Python 依赖（yt-dlp 等）"
SP="$DST/lib/python${PY_VER}/site-packages"
mkdir -p "$WORK/wheels"
python3 -m pip download --no-deps --only-binary=:all: \
  -d "$WORK/wheels" \
  "yt-dlp==$YTDLP" "yt-dlp-ejs==$YTDLP_EJS" requests segno certifi idna urllib3 >/dev/null 2>&1
for w in "$WORK"/wheels/*-py3-none-any.whl; do
  python3 -m zipfile -e "$w" "$SP/"
done
rm -f "$SP/README.txt"

echo "==> 拷贝 app 核心模块"
mkdir -p "$DST/app" "$DST/app/fonts"
cd "$SRC_APP"
for f in __init__.py core.py extractors.py collection.py bilibili.py danmaku.py config.py explain.py login_check.py \
         history.py details.py fastdl.py fastfd.py fragfix.py clip.py bili_lists.py core_update.py app_update.py gdrive.py \
         cloud_guide.py secure_store.py runtime_update.py page_sniff.py sniffer.py browser.py motion_photo.py comments.py \
         comment_page.py help_guide.py; do
  cp "$f" "$DST/app/"
done
cp fonts/*.ttf fonts/OFL.txt "$DST/app/fonts/" 2>/dev/null || true
printf '# 构建时生成，不要手改\nYTDLP = "%s"\nYTDLP_EJS = "%s"\n' "$YTDLP" "$YTDLP_EJS" > "$DST/app/_bundled.py"

echo "==> 生成 ios_bridge.py（适配 iOS 的桥接层）"
cp "$ROOT/src/android/app/src/main/python/android_bridge.py" "$DST/ios_bridge.py"
# 追加 iOS 专用 glue（进度走文件、dispatch 统一入口）—— 由仓库里的 ios/glue.py 提供
python3 - "$DST/ios_bridge.py" "$ROOT/ios/glue.py" <<'PYEOF'
import sys
p, glue_path = sys.argv[1], sys.argv[2]
glue = open(glue_path, encoding="utf-8").read()
with open(p, "a", encoding="utf-8") as f:
    f.write("\n\n" + glue)
PYEOF

echo "完成：$DST"
du -sh "$DST"
