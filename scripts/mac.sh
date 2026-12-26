#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/check-disk.sh
run="${1:-build}"
configuration=Debug
if [[ "$run" == release-check ]]; then
  configuration=Release
elif [[ "$run" == test || "$run" == build-for-testing ]]; then
  # Give XCTest its own app bundle, defaults and sandbox even while the
  # standalone client is running. Both use the same local Supabase endpoint.
  configuration=Testing
fi
args=(-project apps/macos/ProjectOS.xcodeproj -scheme ProjectOS -configuration "$configuration"
      -derivedDataPath "$PWD/build/DerivedData" -destination "platform=macOS,arch=$(uname -m)" -jobs 4
      -disablePackageRepositoryCache -onlyUsePackageVersionsFromResolvedFile COMPILER_INDEX_STORE_ENABLE=NO)
case "$run" in
  build|build-for-testing) ;;
  release-check)
    run=build
    args+=(CODE_SIGNING_ALLOWED=NO)
    ;;
  test)
    bundle="$PWD/build/latest-ProjectOS-macOS.xcresult"
    if [[ -d "$bundle" && ! -L "$bundle" ]]; then
      find "$bundle" -depth -delete
    fi
    args+=(-resultBundlePath "$bundle")
    ;;
  *) echo "Expected build, release-check, build-for-testing or test" >&2; exit 2 ;;
esac
# Let the caller's timeout reach Xcode itself, including the browser interop test.
exec xcodebuild "${args[@]}" "$run" "${@:2}"
