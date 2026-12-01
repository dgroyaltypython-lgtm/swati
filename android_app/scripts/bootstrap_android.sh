#!/usr/bin/env bash
set -euo pipefail
# Generate a fresh Android Gradle project from the Flutter SDK installed on the build machine.
# This avoids pinning an obsolete Gradle/Android Gradle Plugin combination in the repository.
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
flutter create --no-pub --platforms=android --org com.swatistracker --project-name swatis_tracker "$TMP_DIR/shell"
rm -rf android
cp -R "$TMP_DIR/shell/android" ./android
# Flutter's generated project label is replaced with the branded app name.
python3 - <<'PY'
from pathlib import Path
p = Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text(encoding='utf-8')
s = s.replace('android:label="swatis_tracker"', 'android:label="Swati\'s Tracker"')
if 'android.permission.INTERNET' not in s:
    s = s.replace('<application', '    <uses-permission android:name="android.permission.INTERNET" />\n    <application', 1)
p.write_text(s, encoding='utf-8')
PY
