#!/usr/bin/env node

import fs from "node:fs";
import path from "node:path";

const repoRoot = path.resolve(process.argv[2] ?? process.cwd());
const srcDir = path.join(repoRoot, "src");
const outPath = path.join(repoRoot, "install.sh");

const files = [
  { src: "patch-droid-byok.js", dest: "patch-droid-byok.js", mode: "0644" },
  { src: "droid-byok", dest: "droid-byok", mode: "0755" },
  { src: "uninstall-droid-byok.sh", dest: "uninstall-droid-byok.sh", mode: "0755" },
];

function read(name) {
  return fs.readFileSync(path.join(srcDir, name), "utf8").replace(/\n$/, "");
}

function tagFor(name) {
  return `EOF_${name.replaceAll(/[^A-Za-z0-9]/g, "_")}`;
}

function heredoc(dest, content) {
  const tag = tagFor(dest);
  return [`cat > "$ROOT/${dest}" <<'${tag}'`, content, tag].join("\n");
}

const payload = files.map((file) => ({ ...file, content: read(file.src) }));

const script = `#!/usr/bin/env bash
set -euo pipefail

ROOT="\${XDG_DATA_HOME:-$HOME/.local/share}/droid-byok"
BIN_DIR="\${XDG_BIN_HOME:-$HOME/.local/bin}"
COMMAND_PATH="\${BIN_DIR}/droid-byok"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "$ROOT" "$ROOT/backups" "$ROOT/manifests" "$BIN_DIR"

${payload.map((file) => heredoc(file.dest, file.content)).join("\n\n")}

${payload.map((file) => `chmod ${file.mode} "$ROOT/${file.dest}"`).join("\n")}

BACKUP_PATH=""
if [[ -e "$COMMAND_PATH" || -L "$COMMAND_PATH" ]]; then
  if [[ -L "$COMMAND_PATH" ]] && [[ "$(readlink "$COMMAND_PATH")" == "$ROOT/droid-byok" ]]; then
    rm "$COMMAND_PATH"
  else
    BACKUP_PATH="$COMMAND_PATH.bak-$TIMESTAMP"
    mv "$COMMAND_PATH" "$BACKUP_PATH"
  fi
fi

cat > "$ROOT/install-state.env" <<EOF_STATE
COMMAND_PATH='$COMMAND_PATH'
BACKUP_PATH='$BACKUP_PATH'
EOF_STATE

ln -s "$ROOT/droid-byok" "$COMMAND_PATH"

echo "Installed droid-byok."
echo "Command: $COMMAND_PATH"
echo ""
echo "Examples:"
echo "  droid-byok status"
echo "  droid-byok patch"
echo "  droid-byok restore --latest"
echo "  droid-byok uninstall"
if [[ -n "$BACKUP_PATH" ]]; then
  echo ""
  echo "Existing command backup: $BACKUP_PATH"
fi
`;

fs.writeFileSync(outPath, script);
fs.chmodSync(outPath, 0o755);
console.log(outPath);
