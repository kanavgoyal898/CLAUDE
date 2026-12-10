#!/usr/bin/env bash
# Repo checks: CLAUDE.md stays under the line limit, and no tracked file contains emoji.
set -euo pipefail
cd "$(dirname "$0")/.."

MAX_LINES=199
status=0

lines=$(wc -l < CLAUDE.md | tr -d ' ')
if [ "$lines" -gt "$MAX_LINES" ]; then
  echo "CLAUDE.md has $lines lines; keep it under 200 (it loads into every session)."
  status=1
fi

# Emoji and pictograph blocks, plus the emoji variation selector.
emoji='[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}\x{2B00}-\x{2BFF}\x{FE0F}]'
while IFS= read -r -d '' file; do
  if perl -CSD -ne "if (/$emoji/) { print \"$file:\$.: contains an emoji\n\"; \$f=1 } END { exit(\$f ? 1 : 0) }" "$file"; then :; else status=1; fi
done < <(git ls-files -z)

[ "$status" -eq 0 ] && echo "All checks passed."
exit "$status"
