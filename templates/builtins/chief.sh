#!/usr/bin/env bash
# Runs the chief of staff once, a built-in loop written by new-loop; launchd or cron points at this file.
# It runs the heartbeat first, so the chief always reads fresh alerts, whatever time either is scheduled.
# Claude writes the brief; this sends it, and the check judges the run.
set -uo pipefail
cd {{repo}} || exit 1
export OPS_LOOP=chief AGENT_OPS_DIR={{ops}}
charter={{charter}} log={{log}} brief={{ops}}/BRIEF.md
mkdir -p "$(dirname "$log")"

if ! grep -q '^status: active' "$charter"; then
  echo "$(date +%FT%T%z) paused by charter, not starting" >> "$log"
  exit 0
fi

{{first}}bin/claude-run -p "Read $charter and run it. Today is $(date +%F)." \
  --add-dir "$AGENT_OPS_DIR" \
  --max-turns {{turns}} \
  --max-budget-usd {{budget}} \
  --permission-mode auto \
  --permission-prompts none \
  >> "$log" 2>&1

[ -f "$brief" ] && [ ! -s "$brief" ] && rm "$brief"  # nothing to say
if [ -s "$brief" ]; then  # kept when it can't go, so the check fails and the heartbeat alerts you
  subject=$(head -1 "$brief") body=$(tail -n +2 "$brief")
  if [ -n "${AGENT_OPS_NOTIFY:-}" ] && python3 -c '  # called as the heartbeat calls it: split like a shell line, with {key: message} on stdin
import json, os, shlex, subprocess, sys
sys.exit(subprocess.run([*shlex.split(os.environ["AGENT_OPS_NOTIFY"]), *sys.argv[1:]], input=json.dumps({"brief": sys.argv[1]}), text=True, timeout=300).returncode)' "$subject" "$body" >> "$log" 2>&1; then
    rm "$brief"
  else
    echo "$(date +%FT%T%z) the brief wasn't sent: AGENT_OPS_NOTIFY is unset or failed" >> "$log"
  fi
fi

bin/ops-check -- python3 {{check}} >> "$log"
