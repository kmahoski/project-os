#!/usr/bin/env bash
set -euo pipefail
df -h /
# Set a different reserve on a disposable runner with a smaller volume.
minimum=${PROJECT_OS_MIN_FREE_GIB:-35}
if ! [[ "$minimum" =~ ^[1-9][0-9]{0,4}$ ]]; then
  echo 'PROJECT_OS_MIN_FREE_GIB must be a positive whole number up to 99999.' >&2
  exit 2
fi
free=$(df -k / | awk 'END {print $4}')
if (( free < minimum * 1024 * 1024 )); then
  echo "Below the $minimum GiB Project OS disk reserve. Stopping." >&2
  exit 1
fi
