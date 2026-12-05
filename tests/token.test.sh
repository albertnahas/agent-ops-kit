#!/usr/bin/env bash
# Checks the Keychain login: claude-run and score's judges hand claude the long-lived token kept in the macOS Keychain,
# an exported CLAUDE_CODE_OAUTH_TOKEN wins, and with neither, claude keeps its own sign-in.
# Usage: tests/token.test.sh   Needs bash and python3. Writes only to temp folders; security and claude are stubs.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d)
w=$(mktemp -d); trap 'rm -rf "$AGENT_OPS_DIR" "$w"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
mkdir "$w/bin"
printf '#!/bin/sh\n[ -f %s/nokey ] && exit 44\n[ "$*" = "find-generic-password -s claude-code-oauth-token -w" ] && echo from-keychain\n' "$w" > "$w/bin/security"
cat > "$w/bin/claude" <<STUB
#!/bin/sh
cat >/dev/null; printf '%s' "\${CLAUDE_CODE_OAUTH_TOKEN-unset}" > "$w/seen"; printf '%s' "\${CLAUDE_CODE_SUBPROCESS_ENV_SCRUB-}" > "$w/scrub"
echo '{"result":"{\\\\"verdict\\\\":\\\\"pass\\\\",\\\\"evidence\\\\":\\\\"\\\\"}","subtype":"success","is_error":false,"total_cost_usd":0}'
STUB
chmod +x "$w/bin/"*
mkdir -p "$AGENT_OPS_DIR/evals/rubrics"; echo '{"bar": 80, "criteria": [{"id": "q", "rule": "r", "judge": "j?"}]}' > "$AGENT_OPS_DIR/evals/rubrics/n.json"
echo fine > "$w/art"
run() { env -u CLAUDE_CODE_OAUTH_TOKEN PATH="$w/bin:$PATH" OPS_LOOP=t "$@" </dev/null >/dev/null 2>&1; cat "$w/seen" 2>/dev/null; rm -f "$w/seen"; }
expect "claude-run hands claude the Keychain token" "[ \"\$(run bin/claude-run -p hi)\" = from-keychain ]"
run bin/claude-run -p hi >/dev/null
expect "claude-run leaves env scrub off, so --dangerously-skip-permissions still holds" "[ -z \"\$(cat $w/scrub)\" ]"
expect "score's judge gets the same token" "[ \"\$(run bin/score --rubric n $w/art)\" = from-keychain ]"
expect "an exported token wins over the Keychain" "[ \"\$(run env CLAUDE_CODE_OAUTH_TOKEN=mine bin/claude-run -p hi)\" = mine ]"
cp "$w/bin/security" "$w/security.ok"; printf '#!/bin/sh\nexec sleep 30\n' > "$w/bin/security"; chmod +x "$w/bin/security"
start=$(date +%s); out=$(env -u CLAUDE_CODE_OAUTH_TOKEN PATH="$w/bin:$PATH" bin/claude-token)
expect "a Keychain lookup that hangs gives up after 10 seconds" "[ -z \"$out\" ] && [ \$(( \$(date +%s) - start )) -le 15 ]"
mv "$w/security.ok" "$w/bin/security"; touch "$w/nokey"; echo other > "$w/art2"
expect "with no Keychain entry, claude keeps its own sign-in" "[ \"\$(run bin/claude-run -p hi)\" = unset ] && [ \"\$(run bin/score --rubric n $w/art2)\" = unset ]"
exit $fail
