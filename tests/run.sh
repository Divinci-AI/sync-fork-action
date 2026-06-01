#!/usr/bin/env bash
# Run the whole test suite. Exits non-zero if any test fails.
#
#   ./tests/run.sh
#
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

fail=0
for t in test_validation.sh test_sync.sh; do
  echo "── ${t} ─────────────────────────────────────────────"
  bash "$t" || fail=1
  echo
done

if [[ "$fail" -ne 0 ]]; then
  echo "❌ test suite FAILED"
  exit 1
fi
echo "✅ all tests passed"
