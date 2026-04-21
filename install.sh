#!/usr/bin/env bash
#
# install.sh — set up a grindstone working directory
#
# Usage: ./install.sh <target-dir>
#
# Creates <target-dir>/.claude/ with symlinks pointing back to this repo's
# commands/, skills/, and agents/ directories. After install, cd into
# <target-dir> and launch Claude Code inside a Docker Sandbox to run /fuzz.

set -euo pipefail

if [ $# -ne 1 ]; then
  echo "Usage: $0 <target-dir>" >&2
  echo "" >&2
  echo "Example: $0 ~/fuzzing" >&2
  exit 2
fi

TARGET="$1"
SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for component in commands skills agents; do
  if [ ! -d "$SOURCE_DIR/$component" ]; then
    echo "error: $SOURCE_DIR/$component not found — is this a grindstone repo?" >&2
    exit 1
  fi
done

mkdir -p "$TARGET/.claude"
TARGET_CLAUDE="$(cd "$TARGET/.claude" && pwd)"

for component in commands skills agents; do
  link="$TARGET_CLAUDE/$component"
  src="$SOURCE_DIR/$component"

  if [ -e "$link" ] || [ -L "$link" ]; then
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$src" ]; then
      echo "ok: $link already points to $src"
      continue
    fi
    echo "error: $link exists and does not point to $src" >&2
    echo "       remove it manually, then re-run install" >&2
    exit 1
  fi

  ln -s "$src" "$link"
  echo "linked: $link -> $src"
done

cat <<EOF

Install complete.

Next steps:
  cd $TARGET
  docker sandbox run claude . -- --dangerously-skip-permissions

Then inside the sandbox session:
  /fuzz <target-repo-or-path>

Campaign data will land in \${XDG_DATA_HOME:-\$HOME/.local/share}/grindstone/campaigns/
EOF
