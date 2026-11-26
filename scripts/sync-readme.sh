#!/usr/bin/env bash
# Copy bootstrap.sh into the paste block in README.md. Run after editing bootstrap.sh.
# Check only (non-zero if out of date): scripts/sync-readme.sh --check
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

new="$(awk '
  /<!-- bootstrap:start -->/ { print; print "```bash"; print "bash <(cat <<'"'"'BOOTSTRAP'"'"'";
                               while ((getline l < "bootstrap.sh") > 0) print l;
                               print "BOOTSTRAP"; print ")"; print "```"; skip = 1; next }
  /<!-- bootstrap:end -->/   { skip = 0 }
  !skip
' README.md)"

if [[ "${1:-}" == --check ]]; then
  [[ "$new" == "$(cat README.md)" ]] && echo "README in sync" || { echo "README out of date: run scripts/sync-readme.sh"; exit 1; }
else
  printf '%s\n' "$new" > README.md && echo "README updated"
fi
