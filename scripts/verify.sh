#!/usr/bin/env bash
# Stop the web dev server first. Keep the local Supabase stack running.
set -euo pipefail
cd "$(dirname "$0")/.."
export NEXT_TELEMETRY_DISABLED=1 SUPABASE_TELEMETRY_DISABLED=true

run_checked() {
  bash scripts/check-disk.sh
  "$@"
}

run_checked pnpm exec supabase config validate
node --test scripts/stack.test.mjs scripts/release.test.mjs
pnpm types:check
pnpm test:sql
pnpm test:restore
bash scripts/sql-unit.sh types --check
run_checked pnpm db:test
pnpm format:check
run_checked pnpm lint
run_checked pnpm typecheck
run_checked pnpm test
run_checked pnpm test:contract
run_checked bash scripts/check-native-source.sh
# Keeping the same Debug configuration with a different products directory
# can make Xcode prune the existing app as stale. Never redirect that build.
debug_app="$PWD/build/DerivedData/Build/Products/Debug/ProjectOS.app"
if ps -A -o comm= | grep -Fx "$debug_app/Contents/MacOS/ProjectOS" >/dev/null; then
  echo "Project OS is running. Checking the installed Debug signature in place."
else
  pnpm mac:build -quiet
fi
codesign --verify --deep --strict "$debug_app"
pnpm mac:release:check
# Compile the isolated host before the browser and its local accounts are
# waiting on the exchange. The smoke test still selects and runs its XCTest.
run_checked bash scripts/mac.sh build-for-testing -quiet
run_checked pnpm build
PROJECT_OS_E2E_PRODUCTION=1 pnpm test:e2e
# Keep the complete native suite as the latest result bundle.
pnpm mac:test
echo "Verified Project OS locally."
