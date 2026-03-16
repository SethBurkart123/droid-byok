#!/usr/bin/env bash
set -euo pipefail

SOURCE_PATH="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE_PATH" ]]; do
  SOURCE_DIR="$(cd "$(dirname "$SOURCE_PATH")" && pwd)"
  SOURCE_PATH="$(readlink "$SOURCE_PATH")"
  [[ "$SOURCE_PATH" != /* ]] && SOURCE_PATH="${SOURCE_DIR}/${SOURCE_PATH}"
done

ROOT_DIR="$(cd "$(dirname "$SOURCE_PATH")" && pwd)"
STATE_FILE="$ROOT_DIR/install-state.env"

COMMAND_PATH="${HOME}/.local/bin/droid-byok"
BACKUP_PATH=""

if [[ -f "$STATE_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$STATE_FILE"
fi

if [[ -L "$COMMAND_PATH" ]] && [[ "$(readlink "$COMMAND_PATH")" == "$ROOT_DIR/droid-byok" ]]; then
  rm "$COMMAND_PATH"
fi

if [[ -n "${BACKUP_PATH:-}" ]] && [[ -e "$BACKUP_PATH" ]]; then
  mv "$BACKUP_PATH" "$COMMAND_PATH"
  echo "Restored previous command to: $COMMAND_PATH"
fi

rm -rf "$ROOT_DIR"

echo "Uninstalled droid-byok."
