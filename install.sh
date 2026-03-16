#!/usr/bin/env bash
set -euo pipefail

ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/droid-byok"
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
COMMAND_PATH="${BIN_DIR}/droid-byok"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "$ROOT" "$ROOT/backups" "$ROOT/manifests" "$BIN_DIR"

cat > "$ROOT/patch-droid-byok.js" <<'EOF_patch_droid_byok_js'
#!/usr/bin/env node

import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import process from "node:process";
import { spawnSync } from "node:child_process";

const HOME = os.homedir();
const BIN_HOME = process.env.XDG_BIN_HOME || path.join(HOME, ".local", "bin");
const DATA_HOME = process.env.XDG_DATA_HOME || path.join(HOME, ".local", "share");
const DEFAULT_TARGET = path.join(BIN_HOME, "droid");
const TOOL_ROOT = path.join(DATA_HOME, "droid-byok");
const BACKUP_DIR = path.join(TOOL_ROOT, "backups");
const MANIFEST_DIR = path.join(TOOL_ROOT, "manifests");

const WARNING_ANCHORS = [
  "byokOpenAIMismatch",
  "byokAnthropicMismatch",
  "Model name suggests OpenAI but provider is different",
  "Model name suggests Anthropic but provider is different",
];

const PATCHES = [
  { name: "openai-gpt5", search: "/gpt-?5/i", replace: "/a\\b\\B./i" },
  { name: "openai-codex", search: "/codex/i", replace: "/\\b\\B./i" },
  { name: "openai-gpt4o", search: "/gpt-?4o/i", replace: "/a\\b\\B../i" },
  { name: "openai-o-series", search: "/o[1-9]-/i", replace: "/a\\b\\B../i" },
  { name: "anthropic-claude", search: "/claude/i", replace: "/a\\b\\B./i" },
  { name: "anthropic-haiku", search: "/haiku/i", replace: "/\\b\\B./i" },
  { name: "anthropic-sonnet", search: "/sonnet/i", replace: "/a\\b\\B./i" },
  { name: "anthropic-opus", search: "/opus/i", replace: "/\\b\\B/i" },
];

for (const patch of PATCHES) {
  if (patch.search.length !== patch.replace.length) {
    throw new Error(`Patch ${patch.name} does not preserve byte length`);
  }
}

function usage() {
  console.log(
    [
      "Usage:",
      "  droid-byok status [--target <path>]",
      "  droid-byok patch [--target <path>] [--no-resign] [--force]",
      "  droid-byok restore [--manifest <path> | --latest] [--no-resign]",
      "  droid-byok uninstall",
      "",
      `Default target: ${DEFAULT_TARGET}`,
      `State dir: ${TOOL_ROOT}`,
    ].join("\n"),
  );
}

function fail(message) {
  console.error(`Error: ${message}`);
  process.exit(1);
}

function ensureDir(dir) {
  fs.mkdirSync(dir, { recursive: true });
}

function sha256(buffer) {
  return crypto.createHash("sha256").update(buffer).digest("hex");
}

function readBuffer(filePath) {
  return fs.readFileSync(filePath);
}

function indexAll(buffer, needle) {
  const out = [];
  let offset = 0;
  while (offset <= buffer.length) {
    const index = buffer.indexOf(needle, offset, "utf8");
    if (index === -1) break;
    out.push(index);
    offset = index + 1;
  }
  return out;
}

function analyze(buffer) {
  const anchors = Object.fromEntries(
    WARNING_ANCHORS.map((anchor) => [anchor, indexAll(buffer, anchor)]),
  );

  const patchStates = PATCHES.map((patch) => ({
    ...patch,
    originalOffsets: indexAll(buffer, patch.search),
    replacementOffsets: indexAll(buffer, patch.replace),
  }));

  const isPatched = patchStates.every(
    (state) =>
      state.originalOffsets.length === 0 && state.replacementOffsets.length >= 1,
  );

  const isPatchable = WARNING_ANCHORS.every((anchor) => anchors[anchor].length >= 1);

  return { anchors, patchStates, isPatched, isPatchable };
}

function printStatus(targetPath, buffer) {
  const analysis = analyze(buffer);
  const stats = fs.statSync(targetPath);

  console.log(`Target: ${targetPath}`);
  console.log(`Size: ${stats.size} bytes`);
  console.log(`SHA256: ${sha256(buffer)}`);
  console.log(`Patchable anchors present: ${analysis.isPatchable ? "yes" : "no"}`);
  console.log(`Patched: ${analysis.isPatched ? "yes" : "no"}`);
  console.log("");
  console.log("Anchor counts:");
  for (const [anchor, offsets] of Object.entries(analysis.anchors)) {
    console.log(`  ${anchor}: ${offsets.length}`);
  }
  console.log("");
  console.log("Pattern counts:");
  for (const patch of analysis.patchStates) {
    console.log(
      `  ${patch.name}: original=${patch.originalOffsets.length} replacement=${patch.replacementOffsets.length}`,
    );
  }
}

function parseArgs(argv) {
  const args = [...argv];
  const command = args.shift();
  if (!command || ["-h", "--help", "help"].includes(command)) {
    usage();
    process.exit(0);
  }

  const options = {
    target: DEFAULT_TARGET,
    resign: true,
    force: false,
    latest: false,
    manifest: null,
  };

  while (args.length > 0) {
    const arg = args.shift();
    if (arg === "--target") {
      options.target = args.shift() ?? fail("--target requires a path");
      continue;
    }
    if (arg === "--manifest") {
      options.manifest = args.shift() ?? fail("--manifest requires a path");
      continue;
    }
    if (arg === "--no-resign") {
      options.resign = false;
      continue;
    }
    if (arg === "--force") {
      options.force = true;
      continue;
    }
    if (arg === "--latest") {
      options.latest = true;
      continue;
    }
    fail(`Unknown argument: ${arg}`);
  }

  return { command, options };
}

function resolveTarget(filePath) {
  return fs.realpathSync(filePath);
}

function codesign(targetPath) {
  const result = spawnSync("codesign", ["--force", "--sign", "-", targetPath], {
    stdio: "pipe",
    encoding: "utf8",
  });
  if (result.status !== 0) {
    throw new Error(result.stderr || result.stdout || "codesign failed");
  }
}

function makeTimestamp() {
  return new Date().toISOString().replaceAll(":", "-");
}

function applyPatches(buffer, force) {
  const analysis = analyze(buffer);
  if (!analysis.isPatchable) {
    throw new Error("Target does not contain the BYOK warning anchors");
  }
  if (analysis.isPatched) {
    return { buffer, analysis, changed: false };
  }

  const next = Buffer.from(buffer);
  for (const patch of analysis.patchStates) {
    if (patch.originalOffsets.length !== 1 && !force) {
      throw new Error(
        `Expected exactly 1 occurrence of ${patch.search}, found ${patch.originalOffsets.length}`,
      );
    }
    for (const offset of patch.originalOffsets) {
      next.write(patch.replace, offset, "utf8");
    }
  }

  const nextAnalysis = analyze(next);
  for (const patch of nextAnalysis.patchStates) {
    if (patch.originalOffsets.length !== 0) {
      throw new Error(`Patch verification failed for ${patch.name}: original bytes still present`);
    }
    if (patch.replacementOffsets.length < 1) {
      throw new Error(`Patch verification failed for ${patch.name}: replacement bytes missing`);
    }
  }

  return { buffer: next, analysis: nextAnalysis, changed: true };
}

function backupPathFor(targetPath, hash) {
  const base = path.basename(targetPath);
  return path.join(BACKUP_DIR, `${base}.${makeTimestamp()}.${hash.slice(0, 12)}.bak`);
}

function manifestPathFor(targetPath) {
  const base = path.basename(targetPath);
  return path.join(MANIFEST_DIR, `${base}.${makeTimestamp()}.json`);
}

function writeManifest(manifest) {
  ensureDir(MANIFEST_DIR);
  const manifestPath = manifestPathFor(manifest.targetPath);
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2));
  return manifestPath;
}

function patchCommand(options) {
  ensureDir(TOOL_ROOT);
  ensureDir(BACKUP_DIR);

  const targetPath = resolveTarget(options.target);
  const original = readBuffer(targetPath);
  const originalHash = sha256(original);
  const { buffer: patched, changed } = applyPatches(original, options.force);

  if (!changed) {
    console.log(`Already patched: ${targetPath}`);
    return;
  }

  const backupPath = backupPathFor(targetPath, originalHash);
  fs.copyFileSync(targetPath, backupPath);

  const tempPath = `${targetPath}.tmp-${process.pid}`;
  fs.writeFileSync(tempPath, patched, { mode: fs.statSync(targetPath).mode });
  fs.renameSync(tempPath, targetPath);

  if (options.resign && process.platform === "darwin") {
    codesign(targetPath);
  }

  const after = readBuffer(targetPath);
  const manifest = {
    kind: "droid-byok-patch",
    createdAt: new Date().toISOString(),
    targetPath,
    backupPath,
    originalSha256: originalHash,
    patchedSha256: sha256(after),
    resignApplied: options.resign && process.platform === "darwin",
    patches: PATCHES,
  };
  const manifestPath = writeManifest(manifest);

  console.log(`Patched: ${targetPath}`);
  console.log(`Backup: ${backupPath}`);
  console.log(`Manifest: ${manifestPath}`);
  console.log(`Restore command: droid-byok restore --manifest ${manifestPath}`);
}

function resolveManifestForRestore(options) {
  if (options.manifest) return options.manifest;
  if (!options.latest) fail("restore requires --manifest <path> or --latest");

  ensureDir(MANIFEST_DIR);
  const manifests = fs
    .readdirSync(MANIFEST_DIR)
    .map((name) => path.join(MANIFEST_DIR, name))
    .filter((filePath) => filePath.endsWith(".json"))
    .sort();

  if (manifests.length === 0) fail("No manifests found");
  return manifests[manifests.length - 1];
}

function restoreCommand(options) {
  const manifestPath = resolveManifestForRestore(options);
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));

  if (!manifest.backupPath || !manifest.targetPath) {
    fail(`Invalid manifest: ${manifestPath}`);
  }
  if (!fs.existsSync(manifest.backupPath)) {
    fail(`Backup does not exist: ${manifest.backupPath}`);
  }

  const targetPath = resolveTarget(manifest.targetPath);
  fs.copyFileSync(manifest.backupPath, targetPath);
  if (options.resign && process.platform === "darwin") {
    codesign(targetPath);
  }

  console.log(`Restored: ${targetPath}`);
  console.log(`Backup used: ${manifest.backupPath}`);
  console.log(`SHA256: ${sha256(readBuffer(targetPath))}`);
}

function main() {
  const { command, options } = parseArgs(process.argv.slice(2));
  if (command === "status") {
    const targetPath = resolveTarget(options.target);
    printStatus(targetPath, readBuffer(targetPath));
    return;
  }
  if (command === "patch") {
    patchCommand(options);
    return;
  }
  if (command === "restore") {
    restoreCommand(options);
    return;
  }
  fail(`Unknown command: ${command}`);
}

main();
EOF_patch_droid_byok_js

cat > "$ROOT/droid-byok" <<'EOF_droid_byok'
#!/usr/bin/env bash
set -euo pipefail

SOURCE_PATH="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE_PATH" ]]; do
  SOURCE_DIR="$(cd "$(dirname "$SOURCE_PATH")" && pwd)"
  SOURCE_PATH="$(readlink "$SOURCE_PATH")"
  [[ "$SOURCE_PATH" != /* ]] && SOURCE_PATH="${SOURCE_DIR}/${SOURCE_PATH}"
done

ROOT_DIR="$(cd "$(dirname "$SOURCE_PATH")" && pwd)"

if [[ "${1:-}" == "uninstall" ]]; then
  shift
  exec "$ROOT_DIR/uninstall-droid-byok.sh" "$@"
fi

exec node "$ROOT_DIR/patch-droid-byok.js" "$@"
EOF_droid_byok

cat > "$ROOT/uninstall-droid-byok.sh" <<'EOF_uninstall_droid_byok_sh'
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
EOF_uninstall_droid_byok_sh

chmod 0644 "$ROOT/patch-droid-byok.js"
chmod 0755 "$ROOT/droid-byok"
chmod 0755 "$ROOT/uninstall-droid-byok.sh"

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
