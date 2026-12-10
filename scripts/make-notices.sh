#!/usr/bin/env bash
# Writes THIRD_PARTY_NOTICES.md (to stdout, or atomically to the given file). The app bundle and the
# repo copy both come from here; CI fails if the repo copy is stale. The app has no third-party
# dependencies; if one is added, append its license here.
#
#   ./scripts/make-notices.sh THIRD_PARTY_NOTICES.md
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -gt 0 ]]; then
  OUT="$1"; TMP="$(mktemp "${OUT}.XXXXXX")"
  trap 'rm -f "$TMP"' EXIT
  "$0" > "$TMP"
  mv "$TMP" "$OUT"; trap - EXIT
  exit 0
fi

[[ ! -f Package.resolved ]] \
  || { echo "error: Package.resolved exists; add the new dependency's license to make-notices.sh" >&2; exit 1; }

cat <<HEADER
# Third-party notices

LimitsBar is released under the MIT License (see LICENSE). It ships with no
third-party software.

Claude, Codex, Gemini, Cursor, GitHub Copilot, Devin and Muse are trademarks of their
respective owners.
LimitsBar is an independent project and is not affiliated with or endorsed by them.
HEADER
