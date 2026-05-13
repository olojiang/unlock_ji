#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Unlock 纪.app"
OLD_APP_NAME="Unlock Me.app"
EXECUTABLE_NAME="UnlockMe"
SOURCE_APP="$ROOT_DIR/dist/$APP_NAME"
TARGET_APP="/Applications/$APP_NAME"
OLD_TARGET_APP="/Applications/$OLD_APP_NAME"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
BUILD_NUMBER_FILE="$ROOT_DIR/Resources/build_number.txt"

current_build="$(tr -d '[:space:]' < "$BUILD_NUMBER_FILE" 2>/dev/null || printf '0')"
if ! [[ "$current_build" =~ ^[0-9]+$ ]]; then
  current_build=0
fi
next_build=$((current_build + 1))
printf '%s\n' "$next_build" > "$BUILD_NUMBER_FILE"

echo "Building and signing $APP_NAME build $next_build..."
"$ROOT_DIR/Scripts/build_app.sh"

echo "Stopping running $EXECUTABLE_NAME processes..."
if pgrep -x "$EXECUTABLE_NAME" >/dev/null 2>&1; then
  pkill -x "$EXECUTABLE_NAME" || true

  for _ in {1..30}; do
    if ! pgrep -x "$EXECUTABLE_NAME" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done

  if pgrep -x "$EXECUTABLE_NAME" >/dev/null 2>&1; then
    pkill -9 -x "$EXECUTABLE_NAME" || true
  fi
fi

echo "Copying $APP_NAME to /Applications..."
rm -rf "$OLD_TARGET_APP"
rm -rf "$TARGET_APP"
ditto "$SOURCE_APP" "$TARGET_APP"

echo "Registering and verifying installed app..."
"$LSREGISTER" -f "$TARGET_APP"
codesign --verify --deep --strict --verbose=2 "$TARGET_APP"

echo "Launching $TARGET_APP..."
open "$TARGET_APP"

echo "Updated, signed, installed, and launched $TARGET_APP build $next_build"
