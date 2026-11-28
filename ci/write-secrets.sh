#!/bin/bash
# Write the gitignored xcconfigs from environment variables (all optional).
set -euo pipefail
cd "$(dirname "$0")/.."
{
  echo "GUARDIAN_API_KEY = ${GUARDIAN_API_KEY:-}"
  echo "NYT_API_KEY = ${NYT_API_KEY:-}"
} > Config/Secrets.xcconfig
echo "DEVELOPMENT_TEAM = ${APPLE_TEAM_ID:-}" > Config/Local.xcconfig
