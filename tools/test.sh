#!/usr/bin/env bash
# Run the whole suite. Must be green before every commit.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
exec lua tests/run.lua "$@"
