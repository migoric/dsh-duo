#!/bin/sh
# Verifies that a built dsh-duo.app carries everything EngineService dlopens.
set -eu
APP="${1:-.build/Build/Products/Debug-iphonesimulator/dsh-duo.app}"
missing=0
for path in \
  Frameworks/DshNodeHost.framework/DshNodeHost \
  Frameworks/NodeMobile.framework/NodeMobile \
  Frameworks/DshFlock.framework/DshFlock \
  Frameworks/DshRequireBuiltin.framework/DshRequireBuiltin \
  dsh-runtime/runtime.zip; do
  if [ -f "$APP/$path" ]; then
    printf 'OK   %s\n' "$path"
  else
    printf 'MISS %s\n' "$path"
    missing=1
  fi
done
if [ -f "$APP/dsh-runtime/runtime.zip" ]; then
  python3 - "$APP/dsh-runtime/runtime.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    name = 'files/node_modules/@dsh-go/ohos-native/index.cjs'
    if name not in z.namelist():
        sys.exit('MISS runtime loader index.cjs')
print('OK   runtime loader index.cjs')
PY
fi
[ "$missing" -eq 0 ] || { echo "engine bundle incomplete: $APP" >&2; exit 1; }
echo "engine embedded in $APP"
