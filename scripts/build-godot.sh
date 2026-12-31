#!/bin/bash
# Godot 4.x iOS 导出 + 无签名 IPA 打包
# 用法: bash build-godot.sh <项目目录> <产物名> [预设名] [Godot版本]
# 依赖: macOS runner（自带 python3 / xcodebuild）
set -e

DIR="$1"
NAME="${2:-app}"
PRESET="${3:-iOS}"
VER="${4:-4.8-stable}"
TPL_DIR="${VER//-/.}"

cd "$DIR"

echo "===== 检查 Godot 工程 ====="
if [ ! -f project.godot ]; then
  echo "ERROR: 不是 Godot 工程（缺 project.godot）"
  exit 1
fi
if ! grep -q 'platform="iOS"' export_presets.cfg 2>/dev/null; then
  echo "ERROR: export_presets.cfg 里没有 iOS 导出预设。先给项目加一个名为 \"${PRESET}\" 的 iOS 预设。"
  exit 1
fi

echo "===== 下载 Godot ${VER} 与导出模板 ====="
GODOT_HOME="$RUNNER_TEMP/godot"
mkdir -p "$GODOT_HOME"
ARCH=$(uname -m)
echo "runner arch: ${ARCH}"
URL_ARCH="https://github.com/godotengine/godot/releases/download/${VER}/Godot_v${VER}_macos.${ARCH}.zip"
URL_UNIV="https://github.com/godotengine/godot/releases/download/${VER}/Godot_v${VER}_macos.universal.zip"
curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "$GODOT_HOME/godot.zip" "$URL_ARCH" \
  || curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "$GODOT_HOME/godot.zip" "$URL_UNIV"
unzip -q "$GODOT_HOME/godot.zip" -d "$GODOT_HOME"
xattr -dr com.apple.quarantine "$GODOT_HOME/Godot.app" 2>/dev/null || true
GODOT_BIN="$GODOT_HOME/Godot.app/Contents/MacOS/Godot"
"$GODOT_BIN" --version

curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "$GODOT_HOME/templates.tpz" \
  "https://github.com/godotengine/godot/releases/download/${VER}/Godot_v${VER}_export_templates.tpz"
mkdir -p "$HOME/Library/Application Support/Godot/export_templates"
unzip -q "$GODOT_HOME/templates.tpz" -d "$GODOT_HOME/tpl"
rm -rf "$HOME/Library/Application Support/Godot/export_templates/${TPL_DIR}"
mv "$GODOT_HOME/tpl/templates" "$HOME/Library/Application Support/Godot/export_templates/${TPL_DIR}"

echo "===== 导出 Xcode 工程（预设: ${PRESET}）====="
EXPORT_DIR="$RUNNER_TEMP/ios-export"
mkdir -p "$EXPORT_DIR"
"$GODOT_BIN" --headless --path . --export-release "$PRESET" "$EXPORT_DIR"
ls -la "$EXPORT_DIR"

PROJ=$(find "$EXPORT_DIR" -maxdepth 2 -name '*.xcodeproj' -print -quit)
if [ -z "$PROJ" ]; then
  echo "ERROR: 导出后找不到 .xcodeproj（检查预设的 export_path 与导出日志）"
  exit 1
fi
echo "xcodeproj: $PROJ"

SCHEME=$(xcodebuild -list -json -project "$PROJ" | python3 -c "import sys,json;print(json.load(sys.stdin)['project']['schemes'][0])")
if [ -z "$SCHEME" ]; then
  echo "ERROR: 无法确定 scheme"
  xcodebuild -list -project "$PROJ"
  exit 1
fi
echo "scheme: $SCHEME"

echo "===== 编译（无签名）====="
set -o pipefail
xcodebuild -project "$PROJ" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$RUNNER_TEMP/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  EXPANDED_CODE_SIGN_IDENTITY="" build 2>&1 | tail -n 80

echo "===== 打包 IPA ====="
APP=$(find "$RUNNER_TEMP/DerivedData/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' | head -n 1)
if [ -z "$APP" ]; then
  echo "ERROR: 构建产物里没有 .app"
  exit 1
fi
echo "app: $APP"

WORK="$RUNNER_TEMP/pkg"
rm -rf "$WORK"
mkdir -p "$WORK/Payload"
cp -R "$APP" "$WORK/Payload/"

cd "$WORK"
zip -qry "$GITHUB_WORKSPACE/${NAME}-unsigned.ipa" Payload
cd "$GITHUB_WORKSPACE"

ls -lh "${NAME}-unsigned.ipa"
shasum -a 256 "${NAME}-unsigned.ipa"
echo "DONE"
