#!/bin/bash
# 使用 Developer ID 签名、打包 DMG、提交 Apple 公证并装订票据。
# 同时打出 Sparkle 用的 zip，并用 EdDSA 私钥写入 appcast.xml。
# 产物输出到 dist/ 目录，可直接上传到 GitHub Releases。
#
# 用法：
#   ./scripts/release.sh              # 完整流程（构建 + 签名 + DMG + 公证 + 装订）
#   ./scripts/release.sh --skip-notary # 仅构建签名 DMG（跳过公证，用于本地自测）

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LOCAL_ENV="$ROOT_DIR/Config/Local.env"

if [[ -f "$LOCAL_ENV" ]]; then
  # shellcheck disable=SC1090
  source "$LOCAL_ENV"
fi

SKIP_NOTARY=false
for arg in "$@"; do
  case "$arg" in
    --skip-notary)
      SKIP_NOTARY=true
      ;;
    -h|--help)
      echo "用法: $0 [--skip-notary]"
      exit 0
      ;;
    *)
      echo "未知参数: $arg"
      exit 1
      ;;
  esac
done

# 校验必要配置
for var in DEVELOPMENT_TEAM APP_PROVISIONING_PROFILE EXTENSION_PROVISIONING_PROFILE; do
  if [[ -z "${!var:-}" || "${!var}" == YOUR_* || "${!var}" == your-* ]]; then
    echo "错误：请在 Config/Local.env 中配置 ${var}（可参考 Config/Local.env.example）"
    exit 1
  fi
done

if [[ "$SKIP_NOTARY" == false && ( -z "${NOTARY_KEYCHAIN_PROFILE:-}" || "${NOTARY_KEYCHAIN_PROFILE}" == your-* ) ]]; then
  echo "错误：请在 Config/Local.env 中配置 NOTARY_KEYCHAIN_PROFILE，或传 --skip-notary"
  exit 1
fi

DEVELOPER_ID_SIGNING_IDENTITY="${DEVELOPER_ID_SIGNING_IDENTITY:-Developer ID Application}"
APP_BUNDLE_ID="com.zxzx.appproxy"
EXT_BUNDLE_ID="com.zxzx.appproxy.extension"

cd "$ROOT_DIR"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "错误：未找到 xcodegen，请先执行 brew install xcodegen"
  exit 1
fi

echo "==> 使用 XcodeGen 生成工程…"
xcodegen generate

VERSION="$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)"
BUILD_NUM="$(awk -F'"' '/CURRENT_PROJECT_VERSION:/ {print $2; exit}' project.yml)"
ARCHIVE_PATH="$ROOT_DIR/build/AppProxy.xcarchive"
EXPORT_DIR="$ROOT_DIR/build/export"
EXPORT_PLIST="$ROOT_DIR/build/ExportOptions.plist"
DMG_STAGE="$ROOT_DIR/build/dmg-stage"
DIST_DIR="$ROOT_DIR/dist"
DMG_NAME="AppProxy-v${VERSION}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
ZIP_NAME="AppProxy-v${VERSION}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
SHA_PATH="$DIST_DIR/SHA256SUMS.txt"
REPO_TAG="v${VERSION}"
SPARKLE_VERSION="2.10.1"

rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$DMG_STAGE"
mkdir -p "$ROOT_DIR/build" "$DIST_DIR"

echo "==> 归档 Distribution (v${VERSION} build ${BUILD_NUM})..."
xcodebuild archive \
  -project "$ROOT_DIR/AppProxy.xcodeproj" \
  -scheme "AppProxy" \
  -configuration "Distribution" \
  -archivePath "$ARCHIVE_PATH" \
  -destination "generic/platform=macOS" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  CODE_SIGN_IDENTITY="$DEVELOPER_ID_SIGNING_IDENTITY" \
  APP_PROVISIONING_PROFILE="$APP_PROVISIONING_PROFILE" \
  EXTENSION_PROVISIONING_PROFILE="$EXTENSION_PROVISIONING_PROFILE"

echo "==> 生成临时 ExportOptions.plist..."
cat > "$EXPORT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>${DEVELOPER_ID_SIGNING_IDENTITY}</string>
    <key>teamID</key>
    <string>${DEVELOPMENT_TEAM}</string>
    <key>provisioningProfiles</key>
    <dict>
        <key>${APP_BUNDLE_ID}</key>
        <string>${APP_PROVISIONING_PROFILE}</string>
        <key>${EXT_BUNDLE_ID}</key>
        <string>${EXTENSION_PROVISIONING_PROFILE}</string>
    </dict>
</dict>
</plist>
EOF

echo "==> 导出 Developer ID 签名包..."
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$EXPORT_PLIST"

EXPORTED_APP="$EXPORT_DIR/AppProxy.app"
if [[ ! -d "$EXPORTED_APP" ]]; then
  echo "错误：导出失败，未找到 $EXPORTED_APP"
  exit 1
fi

echo "==> 校验主应用与系统扩展签名..."
codesign --verify --deep --strict --verbose=2 "$EXPORTED_APP"

echo "==> 制作 DMG ($DMG_NAME)..."
mkdir -p "$DMG_STAGE"
cp -R "$EXPORTED_APP" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "AppProxy ${VERSION}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

# 给 DMG 本身签名
codesign --force --timestamp --sign "$DEVELOPER_ID_SIGNING_IDENTITY" "$DMG_PATH"

if [[ "$SKIP_NOTARY" == false ]]; then
  echo "==> 提交 Apple 公证（通常需 1~5 分钟）..."
  xcrun notarytool submit "$DMG_PATH" \
    --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
    --wait

  echo "==> 装订公证票据..."
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"

  echo "==> Gatekeeper 校验..."
  spctl -a -t open --context context:primary-signature -vvv "$DMG_PATH"
else
  echo "==> 已跳过公证（--skip-notary）"
fi

if [[ "$SKIP_NOTARY" == false ]]; then
  echo "==> 给 App 装订公证票据，供自动更新包使用..."
  xcrun stapler staple "$EXPORTED_APP"
  xcrun stapler validate "$EXPORTED_APP"
fi

echo "==> 制作 Sparkle 更新包 ($ZIP_NAME)..."
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$EXPORTED_APP" "$ZIP_PATH"

update_appcast() {
  local key_path="$ROOT_DIR/build/sparkle_eddsa_private.key"
  trap 'rm -f "$key_path"' RETURN
  rm -f "$key_path"
  if [[ -n "${SPARKLE_EDDSA_PRIVATE_KEY:-}" ]]; then
    printf '%s' "$SPARKLE_EDDSA_PRIVATE_KEY" | tr -d '[:space:]' > "$key_path"
  elif [[ -f "$ROOT_DIR/Config/sparkle_eddsa_private.key" ]]; then
    tr -d '[:space:]' < "$ROOT_DIR/Config/sparkle_eddsa_private.key" > "$key_path"
  else
    echo "警告：未配置 SPARKLE_EDDSA_PRIVATE_KEY，已跳过 appcast 签名。自动更新不会发布这条版本。"
    return 0
  fi
  chmod 600 "$key_path"

  local tools_root="$ROOT_DIR/build/sparkle-tools/${SPARKLE_VERSION}"
  local tools="$tools_root/bin"
  if [[ ! -x "$tools/sign_update" ]]; then
    echo "==> 下载 Sparkle ${SPARKLE_VERSION} 签名工具..."
    mkdir -p "$tools_root"
    curl -fsSL -o "$tools_root/Sparkle.tar.xz" \
      "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
    tar -xJf "$tools_root/Sparkle.tar.xz" -C "$tools_root"
  fi

  local signature length
  signature="$("$tools/sign_update" --ed-key-file "$key_path" -p "$ZIP_PATH" | tr -d '[:space:]')"
  length="$(stat -f%z "$ZIP_PATH")"
  rm -f "$key_path"
  if [[ -z "$signature" ]]; then
    echo "错误：Sparkle 签名失败"
    exit 1
  fi

  python3 "$ROOT_DIR/scripts/update_appcast.py" \
    --appcast "$ROOT_DIR/appcast.xml" \
    --build "$BUILD_NUM" \
    --short-version "$VERSION" \
    --url "https://github.com/onevv/AppProxy/releases/download/${REPO_TAG}/${ZIP_NAME}" \
    --signature "$signature" \
    --length "$length"
  echo "==> 已写入 appcast.xml (${VERSION} / build ${BUILD_NUM})"
}

update_appcast

echo "==> 生成 SHA-256 校验和..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "$(basename "$SHA_PATH")")
cat "$SHA_PATH"

echo ""
echo "发布包已就绪："
echo "  DMG:    $DMG_PATH"
echo "  ZIP:    $ZIP_PATH"
echo "  SHA256: $SHA_PATH"
