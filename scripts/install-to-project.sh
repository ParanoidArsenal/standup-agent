#!/usr/bin/env bash
# Install the /standup Claude Code command along with required MCP servers
# (jira, gitlab, mattermost, caila) into any target project directory.
#
# Usage:
#   scripts/install-to-project.sh <target-project-dir>
#
# What it copies:
#   - .mcp.json                       (MCP server registrations)
#   - .env.mcp.example                (template for credentials)
#   - .env.mcp                        (only if missing at target)
#   - scripts/run-mcp.sh              (MCP launcher wrapper)
#   - scripts/collect-standup-data.sh (standup data collector)
#   - scripts/collect-git-activity.sh (git activity collector)
#   - mcp-servers/{jira,gitlab,mattermost,caila} (without node_modules)
#   - .claude/commands/standup.md     (the slash command)
#   - .claude/settings.local.json     (enables MCP servers; merges if present)

set -euo pipefail

TARGET="${1:?Usage: $0 <target-project-dir>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$(dirname "$SCRIPT_DIR")"

if [ ! -d "$TARGET" ]; then
  echo "Target directory does not exist: $TARGET" >&2
  exit 1
fi

TARGET="$(cd "$TARGET" && pwd)"

if [ "$TARGET" = "$SOURCE" ]; then
  echo "Target must differ from source: $SOURCE" >&2
  exit 1
fi

echo "Installing standup-prep-agent into: $TARGET"
echo "Source: $SOURCE"

mkdir -p "$TARGET/scripts" "$TARGET/.claude/commands" "$TARGET/mcp-servers"

cp "$SOURCE/.mcp.json"              "$TARGET/.mcp.json"
cp "$SOURCE/.env.mcp.example"       "$TARGET/.env.mcp.example"
cp "$SOURCE/scripts/run-mcp.sh"     "$TARGET/scripts/run-mcp.sh"
chmod +x "$TARGET/scripts/run-mcp.sh"

for f in collect-standup-data.sh collect-git-activity.sh; do
  if [ -f "$SOURCE/scripts/$f" ]; then
    cp "$SOURCE/scripts/$f" "$TARGET/scripts/$f"
    chmod +x "$TARGET/scripts/$f"
  fi
done

if [ -f "$SOURCE/.claude/commands/standup.md" ]; then
  cp "$SOURCE/.claude/commands/standup.md" "$TARGET/.claude/commands/standup.md"
fi

rsync -a --exclude node_modules "$SOURCE/mcp-servers/" "$TARGET/mcp-servers/"

if [ -f "$SOURCE/.env.mcp" ] && [ ! -f "$TARGET/.env.mcp" ]; then
  cp "$SOURCE/.env.mcp" "$TARGET/.env.mcp"
  echo "Copied .env.mcp (contains secrets — review before committing)"
elif [ -f "$TARGET/.env.mcp" ]; then
  echo "Kept existing $TARGET/.env.mcp"
else
  echo "No .env.mcp in source — copy .env.mcp.example to .env.mcp and fill it in"
fi

SETTINGS="$TARGET/.claude/settings.local.json"
SERVERS_JSON='["jira","gitlab","mattermost","caila"]'

if [ ! -f "$SETTINGS" ]; then
  cat > "$SETTINGS" <<EOF
{
  "permissions": { "allow": [], "deny": [], "ask": [] },
  "enabledMcpjsonServers": $SERVERS_JSON
}
EOF
  echo "Created $SETTINGS"
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$SETTINGS" <<'PY'
import json, sys
path = sys.argv[1]
with open(path) as f:
    data = json.load(f)
wanted = ["jira", "gitlab", "mattermost", "caila"]
existing = data.get("enabledMcpjsonServers") or []
merged = list(dict.fromkeys(list(existing) + wanted))
data["enabledMcpjsonServers"] = merged
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
print(f"Merged enabledMcpjsonServers in {path}: {merged}")
PY
else
  echo "python3 not found — please manually add to $SETTINGS:"
  echo "  \"enabledMcpjsonServers\": $SERVERS_JSON"
fi

echo ""
echo "Done. Next steps in $TARGET:"
echo "  1. Edit .env.mcp with your tokens if not already set"
echo "  2. Run: claude  (the /standup command and MCP servers are now available)"
echo "  3. MCP servers auto-build on first launch via scripts/run-mcp.sh"
