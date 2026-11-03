#!/bin/zsh
# Builds the Customer test app (local emulators only) as its own package,
# <id>.qa, so it installs beside the normal app and never touches its sign-in:
# Firebase Auth's saved session cannot be brought back from a backup once a
# test build has replaced it. Prints the APK's path.
set -e
cd "$(dirname "$0")/../../customer"
debug_json=android/app/src/debug/google-services.json
trap 'rm -f "$debug_json"' EXIT
# The Google Services plugin needs a client for the package; only this build sees it.
python3 - <<'PY'
import copy, json
d = json.load(open('android/app/google-services.json'))
base = next(c for c in d['client'] if c['client_info']['android_client_info']['package_name'] == 'com.app.spideli.customer.services')
qa = copy.deepcopy(base)
qa['client_info']['android_client_info']['package_name'] += '.qa'
d['client'].append(qa)
json.dump(d, open('android/app/src/debug/google-services.json', 'w'))
PY
rm -f build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --debug --target-platform android-arm64 --android-project-arg=qaSuffix=.qa \
  --dart-define=USE_FIREBASE_EMULATOR=true --dart-define=FIREBASE_EMULATOR_HOST=127.0.0.1 2>&1 | tail -2 | cut -c1-160
echo "$PWD/build/app/outputs/flutter-apk/app-debug.apk"
