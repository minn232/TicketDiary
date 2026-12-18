#!/bin/sh
set -eu

config_path="${SRCROOT}/Runner/GoogleService-Info.plist"
resource_path="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
destination="${resource_path}/GoogleService-Info.plist"

if [ ! -f "$config_path" ]; then
  # 설정을 제거하고 다시 빌드할 때 이전 프로젝트 설정이 앱에 남지 않게 한다.
  rm -f "$destination"
  echo "warning: GoogleService-Info.plist is missing. This build cannot receive Firebase push notifications."
  exit 0
fi

config_bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :BUNDLE_ID' "$config_path")
if [ "$config_bundle_id" != "$PRODUCT_BUNDLE_IDENTIFIER" ]; then
  echo "error: Firebase BUNDLE_ID does not match the Runner bundle identifier."
  exit 1
fi

mkdir -p "$resource_path"
cp "$config_path" "$destination"
