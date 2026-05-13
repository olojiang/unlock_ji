#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Unlock 纪.app"
OLD_APP_NAME="Unlock Me.app"
SOURCE_APP="$ROOT_DIR/dist/$APP_NAME"
TARGET_APP="/Applications/$APP_NAME"
OLD_TARGET_APP="/Applications/$OLD_APP_NAME"

"$ROOT_DIR/Scripts/build_app.sh"

rm -rf "$OLD_TARGET_APP"
rm -rf "$TARGET_APP"
ditto "$SOURCE_APP" "$TARGET_APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP"

echo "Installed $TARGET_APP"
echo "If Finder Services menu does not show it immediately, run the app once from /Applications."
