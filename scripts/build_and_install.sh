#!/bin/bash
# 构建 AppProxy，签名后安装到 /Applications，并启动应用。
# System Extension 必须从 /Applications 目录运行，否则激活会失败。
#
# 用法：
#   ./scripts/build_and_install.sh           # Debug（默认，便于日常开发）
#   ./scripts/build_and_install.sh --release # Release（长期使用更省资源）
#   ./scripts/build_and_install.sh -r

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT_DIR/AppProxy.xcodeproj"
SCHEME="AppProxy"
APP_NAME="AppProxy.app"
DERIVED_DATA="$ROOT_DIR/build/DerivedData"
DEST_APP="/Applications/$APP_NAME"

CONFIGURATION="Debug"
for arg in "$@"; do
  case "$arg" in
    --release|-r)
      CONFIGURATION="Release"
      ;;
    --debug|-d)
      CONFIGURATION="Debug"
      ;;
    -h|--help)
      echo "用法: $0 [--release|-r] [--debug|-d]"
      echo "  默认 Debug；传 --release 打 Release 包安装到 /Applications。"
      exit 0
      ;;
    *)
      echo "未知参数: $arg（可用 --help）"
      exit 1
      ;;
  esac
done

BUILD_DIR="$DERIVED_DATA/Build/Products/$CONFIGURATION"
SRC_APP="$BUILD_DIR/$APP_NAME"

cd "$ROOT_DIR"

# 从本地私有配置读取 DEVELOPMENT_TEAM（支持环境变量覆盖）
LOCAL_ENV="$ROOT_DIR/Config/Local.env"
if [[ -f "$LOCAL_ENV" ]]; then
  # shellcheck disable=SC1090
  source "$LOCAL_ENV"
fi

if [[ -z "${DEVELOPMENT_TEAM:-}" || "${DEVELOPMENT_TEAM}" == "YOUR_TEAM_ID" ]]; then
  echo "错误：未配置 DEVELOPMENT_TEAM。"
  echo "请先执行: cp Config/Local.env.example Config/Local.env 并填入你的 Apple Developer Team ID。"
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "错误：未找到 xcodegen，请先执行 brew install xcodegen"
  exit 1
fi

echo "==> 使用 XcodeGen 生成工程…"
xcodegen generate

echo "==> 编译 ${CONFIGURATION} (scheme: ${SCHEME})..."
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" \
  -destination 'platform=macOS' \
  -allowProvisioningUpdates \
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  build

if [[ ! -d "${SRC_APP}" ]]; then
  echo "错误：未找到构建产物 ${SRC_APP}"
  exit 1
fi

echo "==> 检查 System Extension 是否已嵌入..."
EXT_DIR="${SRC_APP}/Contents/Library/SystemExtensions"
if [[ ! -d "${EXT_DIR}" ]] || [[ -z "$(ls -A "${EXT_DIR}" 2>/dev/null || true)" ]]; then
  echo "错误：未在 ${EXT_DIR} 找到 .systemextension，嵌入失败"
  exit 1
fi
ls -la "${EXT_DIR}"

echo "==> 安装到 ${DEST_APP} (${CONFIGURATION})..."
# 先结束正在运行的实例，避免覆盖失败
pkill -x "AppProxy" 2>/dev/null || true
sleep 0.5

if [[ -d "${DEST_APP}" ]]; then
  rm -rf "${DEST_APP}"
fi
cp -R "${SRC_APP}" "${DEST_APP}"

echo "==> 验证签名与 Entitlements..."
codesign -dv --verbose=2 "${DEST_APP}" 2>&1 | head -n 20 || true
codesign -d --entitlements - "${DEST_APP}" 2>&1 | tail -n +1 || true

EXT_BUNDLE="$(find "${DEST_APP}/Contents/Library/SystemExtensions" -name '*.systemextension' | head -n 1)"
if [[ -n "${EXT_BUNDLE}" ]]; then
  echo "==> 扩展包: ${EXT_BUNDLE}"
  codesign -d --entitlements - "${EXT_BUNDLE}" 2>&1 | tail -n +1 || true
fi

echo "==> 启动 /Applications/AppProxy.app..."
open "${DEST_APP}"

echo ""
echo "完成（${CONFIGURATION}）。重要：每次更新代码后必须在 App 内再次点击「安装扩展 / 升级系统扩展」，"
echo "否则系统仍会运行 /Library/SystemExtensions 里的旧扩展二进制。"
echo ""
echo "验收建议："
echo "  1. 打开主窗口「概览」按步骤安装/升级扩展"
echo "  2. 关闭上游代理服务时确认菜单栏/概览提示「上游不可达」，请求快速失败"
echo "  3. 休眠唤醒或切换 Wi-Fi 后，代理会话应自动恢复"
echo "  4. systemextensionsctl list"
