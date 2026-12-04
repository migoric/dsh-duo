#!/bin/sh
# Xcode build phase: embeds the on-device NodeMobile engine when dsh-Go's
# tooling/ios/prepare-engine.sh has been run. Without it the app is remote-only.
#
# Override the upstream checkout with DSH_GO_ROOT=/path/to/dsh-Go.
set -eu

ROOT="$(cd "$SRCROOT" && pwd)"
DSH_GO="${DSH_GO_ROOT:-$ROOT/../dsh-Go}"
ENGINE="$DSH_GO/app/ios/Engine"
if [ ! -f "$ENGINE/.ready" ]; then
  echo "note: $ENGINE isn't prepared; this build connects to remote hosts only."
  exit 0
fi

# A stale prepared runtime would still load loose .so names after native rebuild.
python3 - "$ENGINE/runtime.zip" <<'PYZIP'
import sys, zipfile
try:
    with zipfile.ZipFile(sys.argv[1]) as archive:
        name = 'files/node_modules/@dsh-go/ohos-native/index.cjs'
        if archive.namelist().count(name) != 1:
            raise ValueError('loader member must be unique')
        text = archive.read(name).decode('utf-8')
        expected = ("  flock: 'DshFlock.framework/DshFlock',",
                    "  'require-builtin': 'DshRequireBuiltin.framework/DshRequireBuiltin',")
        if any(text.count(mapping) != 1 for mapping in expected) or any(
            old in text for old in ('libdsh_flock.so', 'libdsh_require_builtin.so')
        ):
            raise ValueError('addon layout differs')
except (OSError, ValueError, KeyError, zipfile.BadZipFile):
    sys.exit('error: Prepared iOS runtime has an incompatible addon layout; rerun dsh-Go tooling/ios/prepare-engine.sh before building.')
PYZIP

case "$PLATFORM_NAME" in
  iphoneos) SLICE=ios-arm64 ;;
  iphonesimulator) SLICE=ios-arm64-simulator ;;
  *) echo "error: no engine for $PLATFORM_NAME"; exit 1 ;;
esac

BUILT="$ENGINE/build/$PLATFORM_NAME"
STAMP="$BUILT/.inputs-dsh-duo"
INPUTS="$(cat "$DSH_GO/runtime/ios/host/"* "$DSH_GO/runtime/ohos/host/publication_binding.cc" \
  "$DSH_GO/app/ohos/entry/src/main/cpp/host_core.cpp" "$DSH_GO/app/ohos/entry/src/main/cpp/host_core.h" \
  "$DSH_GO/tooling/ios/build-engine-native.sh" "$ROOT/Scripts/embed-engine.sh" | shasum -a 256)"
if [ ! -f "$STAMP" ] || [ "$(cat "$STAMP")" != "$INPUTS" ] ||
   [ ! -f "$BUILT/DshNodeHost.framework/DshNodeHost" ] ||
   [ ! -f "$BUILT/DshFlock.framework/DshFlock" ] ||
   [ ! -f "$BUILT/DshRequireBuiltin.framework/DshRequireBuiltin" ]; then
  env -i PATH="$PATH" HOME="$HOME" DEVELOPER_DIR="${DEVELOPER_DIR:-}" \
    /bin/bash "$DSH_GO/tooling/ios/build-engine-native.sh" "$PLATFORM_NAME" "$BUILT"
  printf '%s' "$INPUTS" >"$STAMP"
fi

# build-ish needs ld.lld / meson / ninja from Homebrew; pick them up even when
# Xcode's environment doesn't include brew's bin directories.
TOOL_PATH="$PATH"
BREW_PREFIX="$(command -v brew >/dev/null 2>&1 && brew --prefix 2>/dev/null || true)"
if [ -n "$BREW_PREFIX" ]; then
  for dir in "$BREW_PREFIX/opt/llvm/bin" "$BREW_PREFIX/opt/lld/bin" "$BREW_PREFIX/bin"; do
    [ -d "$dir" ] && TOOL_PATH="$dir:$TOOL_PATH"
  done
fi

GUEST_BUILT="$BUILT/guest"
if [ "${DSH_DUO_SKIP_GUEST:-0}" != "1" ]; then
  if env -i PATH="$TOOL_PATH" HOME="$HOME" DEVELOPER_DIR="${DEVELOPER_DIR:-}" \
       /bin/bash "$DSH_GO/tooling/ios/build-guest-addon.sh" "$PLATFORM_NAME" "$GUEST_BUILT"; then
    :
  elif [ "${DSH_DUO_REQUIRE_GUEST:-0}" = "1" ]; then
    echo "error: guest addon build failed" >&2
    exit 1
  else
    echo "note: guest addon unavailable (Linux guest disabled); core engine still embedded."
  fi
fi

FRAMEWORKS="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
RESOURCES="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$FRAMEWORKS" "$RESOURCES/dsh-runtime"
rm -rf "$FRAMEWORKS/NodeMobile.framework" "$FRAMEWORKS/DshNodeHost.framework" \
  "$FRAMEWORKS/DshFlock.framework" "$FRAMEWORKS/DshRequireBuiltin.framework" \
  "$FRAMEWORKS/DshGuest.framework" "$FRAMEWORKS/DshGuestBridge.framework"
cp -R "$ENGINE/NodeMobile.xcframework/$SLICE/NodeMobile.framework" "$FRAMEWORKS/"
rm -rf "$FRAMEWORKS/NodeMobile.framework/Headers" "$FRAMEWORKS/NodeMobile.framework/Modules" \
  "$FRAMEWORKS/NodeMobile.framework/_CodeSignature"
cp -R "$BUILT/DshNodeHost.framework" "$BUILT/DshFlock.framework" "$BUILT/DshRequireBuiltin.framework" "$FRAMEWORKS/"
if [ -f "$GUEST_BUILT/DshGuest.framework/DshGuest" ]; then
  cp -R "$GUEST_BUILT/DshGuest.framework" "$GUEST_BUILT/DshGuestBridge.framework" "$FRAMEWORKS/"
fi
cp "$ENGINE/runtime.zip" "$RESOURCES/dsh-runtime/runtime.zip"

# iOS-native tools (phone/browser/system) are not in the OHOS-composed archive.
for group in phone browser system; do
  if [ -d "$DSH_GO/runtime/ios/$group" ]; then
    mkdir -p "$RESOURCES/dsh-runtime/$group"
    for file in "$DSH_GO/runtime/ios/$group"/*; do
      cp "$file" "$RESOURCES/dsh-runtime/$group/"
    done
  fi
done

if [ "${CODE_SIGNING_ALLOWED:-YES}" = "NO" ] || [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  exit 0
fi
for item in NodeMobile.framework DshNodeHost.framework DshFlock.framework DshRequireBuiltin.framework \
            DshGuest.framework DshGuestBridge.framework; do
  [ -d "$FRAMEWORKS/$item" ] || continue
  /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} \
    --preserve-metadata=identifier,entitlements "$FRAMEWORKS/$item"
done
