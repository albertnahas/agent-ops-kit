#!/usr/bin/env bash
# Checks the run ledger: ops-check logs pass and fail, and the heartbeat alerts on a failed
# check, a silent loop and a costly run, and stays quiet on a healthy one.
# Usage: tests/ops.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) AGENT_OPS_NOTIFY=true AGENT_OPS_ADVISOR=  # not the advisor of whoever runs this
trap 'rm -rf "$AGENT_OPS_DIR"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }

bin/ops-check -l good -- true >/dev/null
bin/ops-check -l broken -- sh -c 'echo report missing; exit 1' >/dev/null
expect "ops-check passes through the exit code" "! bin/ops-check -l broken -- false >/dev/null"
expect "ops-check logs pass and fail" "[ \$(grep -c '\"check\":\"pass\"' $AGENT_OPS_DIR/runs.jsonl) = 1 ] && grep -q 'report missing' $AGENT_OPS_DIR/runs.jsonl"

day() { date -v-"$1"d +%FT%T 2>/dev/null || date -d "$1 days ago" +%FT%T; }  # now, days back: never in the future
for d in 12 11 10 9; do echo "{\"loop\":\"quiet\",\"date\":\"$(day $d)\",\"subtype\":\"success\",\"cost\":1}"; done >> "$AGENT_OPS_DIR/runs.jsonl"
for d in 6 5 4 3 2 1; do echo "{\"loop\":\"pricey\",\"date\":\"$(day $d)\",\"subtype\":\"success\",\"cost\":1}"; done >> "$AGENT_OPS_DIR/runs.jsonl"
echo "{\"loop\":\"pricey\",\"date\":\"$(day 0)\",\"subtype\":\"success\",\"cost\":9}" >> "$AGENT_OPS_DIR/runs.jsonl"

printf 'not json\n{}\n' >> "$AGENT_OPS_DIR/runs.jsonl"
stub="$AGENT_OPS_DIR/stub"; mkdir "$stub"; printf '#!/bin/sh\necho auth failed >&2; exit 1\n' > "$stub/claude"; chmod +x "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=crashed bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run logs a run that printed nothing" "grep -q '\"loop\":\"crashed\".*\"subtype\":\"no_json\"' $AGENT_OPS_DIR/runs.jsonl"
printf '#!/bin/sh\necho '"'"'{"result":"limit","subtype":"success","is_error":true,"permission_denials":[{},{}],"session_id":"s-1","num_turns":1,"total_cost_usd":0,"usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":1}}'"'"'; exit 1\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=limited bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run logs is_error, the denial count and the session id" "grep '\"loop\":\"limited\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.is_error == true and .denials == 2 and .session == \"s-1\" and .exit == 1' >/dev/null"
cat > "$stub/claude" <<EOF
#!/bin/sh
echo "\$*" > "$AGENT_OPS_DIR/args"
cat <<'J'
{"result":"Done.\\n1%: an early guess\\n**1%: the fetch timed out twice; cache the page**","subtype":"success","is_error":false}
J
EOF
PATH="$stub:$PATH" OPS_LOOP=rubbed bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run asks every run for its 1% line" "grep -q -- '--append-system-prompt In your final reply, not in any file you write, include one plain line that starts \"1%:\"' $AGENT_OPS_DIR/args"
expect "claude-run logs the last 1% line as friction, its label and the bold around it stripped" "grep '\"loop\":\"rubbed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.friction == \"the fetch timed out twice; cache the page\"' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"Done.\\n1%%: ","subtype":"success","is_error":false}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=blank bin/claude-run -p hi >/dev/null 2>&1
expect "an empty 1% line logs no friction" "grep '\"loop\":\"blank\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.subtype == \"success\" and (has(\"friction\") | not)' >/dev/null"
expect "a run with no 1% line logs no friction" "grep '\"loop\":\"limited\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"friction\") | not' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"Done.\\narm: A\\n**arm: B**\\nharm: A","subtype":"success","is_error":false}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=split bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run logs the last arm line as arm" "grep '\"loop\":\"split\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.arm == \"B\"' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"Done.\\nImpact: shipped - a guess\\n**Impact: Users — answered 6 customer emails, sorted 2 refunds**","subtype":"success","is_error":false}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=helped bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run asks every run for its impact line" "grep -q 'Then one plain line that starts \"Impact:\"' $AGENT_OPS_DIR/args"
expect "claude-run logs the last impact line as its tier and words, the bold and dash stripped" "grep '\"loop\":\"helped\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.impact_tier == \"users\" and .impact == \"answered 6 customer emails, sorted 2 refunds\"' >/dev/null"
expect "a run with no impact line logs none: unknown, not none" "grep '\"loop\":\"split\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"impact\") | not' >/dev/null"
bin/ops-check -l helped -- true >/dev/null
expect "ops-check carries the run's impact onto its check line" "grep '\"loop\":\"helped\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.check == \"pass\" and .impact_tier == \"users\" and (.impact | startswith(\"answered 6\"))' >/dev/null"
bin/ops-check -l helped -- true >/dev/null
expect "a second check after the same run credits no impact" "grep '\"loop\":\"helped\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e 'has(\"impact\") | not' >/dev/null"
bin/ops-check -l measured -- sh -c 'echo published; echo "impact: money - 3 premium sales, EUR 27"' >/dev/null
expect "a check's own impact line is logged, measured rather than claimed" "grep '\"loop\":\"measured\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.impact_tier == \"money\" and .impact == \"3 premium sales, EUR 27\"' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"Done.\\n- Impact: users-facing dashboard shipped\\n```\\nImpact: money - an example\\n```","subtype":"success","is_error":false}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=shaped bin/claude-run -p hi >/dev/null 2>&1
expect "a tier must stand alone, and a line in a code fence is no impact" "grep '\"loop\":\"shaped\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"impact\") | not' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"Done.\\n## `Impact: shipped - pricing page live`","subtype":"success","is_error":false}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=shaped bin/claude-run -p hi >/dev/null 2>&1
expect "a heading or backticks around the line are fine" "grep '\"loop\":\"shaped\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.impact == \"pricing page live\" and .impact_tier == \"shipped\"' >/dev/null"
expect "a failed check vouches for no impact" "! bin/ops-check -l shaped -- false >/dev/null; grep '\"loop\":\"shaped\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.check == \"fail\" and (has(\"impact\") | not)' >/dev/null"
bin/ops-check -l nothing -- echo 'impact: none' >/dev/null
expect "a check that measured none says nothing changed" "grep '\"loop\":\"nothing\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.impact_tier == \"none\" and .impact == \"nothing changed outside the fleet\"' >/dev/null"
G="$AGENT_OPS_DIR/glued"; mkdir "$G"
printf '{"loop":"glued","exit":0,"impact":"a","impact_tier":"users"}{"loop":"glued","exit":0,"impact":"b","impact_tier":"users"}\n' > "$G/runs.jsonl"
AGENT_OPS_DIR="$G" bin/ops-check -l glued -- true >/dev/null
expect "a broken last ledger line never costs the check its line" "tail -1 $G/runs.jsonl | jq -e '.loop == \"glued\" and .check == \"pass\" and .impact_tier == \"users\"' >/dev/null"
expect "a run with no arm line logs no arm" "grep '\"loop\":\"rubbed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"arm\") | not' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"ok","subtype":"success","is_error":false,"total_cost_usd":0.5,"modelUsage":{"claude-opus-5-5":{"costUSD":0.4},"claude-haiku-5-5":{"costUSD":0.1},"odd":{"costUSD":"x"}}}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=models bin/claude-run -p hi >/dev/null 2>&1
expect "claude-run logs each model's cost, and leaves out one with no number" "grep '\"loop\":\"models\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.models == {\"claude-opus-5-5\":0.4,\"claude-haiku-5-5\":0.1} and .cost == 0.5' >/dev/null"
expect "a run with no model usage logs no models" "grep '\"loop\":\"rubbed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"models\") | not' >/dev/null"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"ok","subtype":"success","is_error":false,"total_cost_usd":0.2,"modelUsage":"broken"}'"'"'\n' > "$stub/claude"
PATH="$stub:$PATH" OPS_LOOP=oddusage bin/claude-run -p hi >/dev/null 2>&1
expect "model usage of an odd shape still logs the run" "grep '\"loop\":\"oddusage\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.cost == 0.2 and (has(\"models\") | not)' >/dev/null"
# why a run failed: the real limit text of 29 Nov 2026 at its real end (10:40:10) resets at 11:00 that day, local time in any timezone
said() {  # text, run end (local time): the reason fields of the line claude-run logs
  jq -n --arg r "$1" '{result:$r,subtype:"success",is_error:true,session_id:"s-2",num_turns:3,total_cost_usd:1.5}' > "$stub/said.json"
  printf '#!/bin/sh\ncat %s\nexit 1\n' "$stub/said.json" > "$stub/claude"
  PATH="$stub:$PATH" OPS_LOOP=said AGENT_OPS_NOW=$(python3 -c 'import sys, datetime; print(int(datetime.datetime.fromisoformat(sys.argv[1]).timestamp()))' "$2") bin/claude-run -p hi >/dev/null
  tail -1 "$AGENT_OPS_DIR/runs.jsonl" | jq -c '{reason, resets_at, session, cost}'; }
real=$(said "You've hit your 5-hour limit · resets 11am (Europe/Amsterdam)" 2026-11-29T10:40:10)
expect "a usage limit is quota, reset at the next named time, and the line keeps its session and cost" "[ '$real' = '{\"reason\":\"quota\",\"resets_at\":\"2026-11-29T11:00:00\",\"session\":\"s-2\",\"cost\":1.5}' ]"
expect "a reset time already past today is tomorrow's" "said \"You've hit your 5-hour limit · resets 9:30am (Europe/Amsterdam)\" 2026-11-29T10:40:10 | jq -e '.resets_at == \"2026-11-30T09:30:00\"' >/dev/null"
expect "12am is midnight and 12pm is noon" "said 'hit your limit · resets 12am' 2026-11-29T22:00:00 | jq -e '.resets_at == \"2026-11-30T00:00:00\"' >/dev/null && said 'hit your limit · resets 12pm' 2026-11-29T08:00:00 | jq -e '.resets_at == \"2026-11-29T12:00:00\"' >/dev/null"
expect "a reset with a date is that date, next year once it has passed" "said 'hit your weekly limit · resets Dec 3, 5pm' 2026-11-29T08:00:00 | jq -e '.resets_at == \"2026-12-03T17:00:00\"' >/dev/null && said 'hit your weekly limit · resets Jan 2, 5pm' 2026-12-29T08:00:00 | jq -e '.resets_at == \"2027-01-02T17:00:00\"' >/dev/null"
expect "a limit with no time it can read is still quota, with no reset" "said 'You hit your limit · resets soon' 2026-11-29T08:00:00 | jq -e '.reason == \"quota\" and .resets_at == null and .session == \"s-2\"' >/dev/null"
expect "an overloaded API, a network error and anything else are told apart" "said 'API Error: 529 overloaded_error' 2026-11-29T08:00:00 | jq -e '.reason == \"overloaded\"' >/dev/null && said \"API Error: Can't reach the API server (ENOTFOUND)\" 2026-11-29T08:00:00 | jq -e '.reason == \"network\"' >/dev/null && said 'Autocompact is thrashing' 2026-11-29T08:00:00 | jq -e '.reason == \"crash\"' >/dev/null"
expect "a run that printed nothing is a crash" "grep '\"loop\":\"crashed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.reason == \"crash\"' >/dev/null"
expect "a healthy run whose text reads like an error (timed out) logs no reason" "grep '\"loop\":\"rubbed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"reason\") | not' >/dev/null"
expect "ops-check fails a passing check after a crashed Claude run, and says so" "! bin/ops-check -l limited -- echo report ok >/dev/null && grep '\"loop\":\"limited\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.check == \"fail\" and (.detail | test(\"claude run at .* crashed \\\\(exit 1\\\\)\"))' >/dev/null"
bin/ops-check -l limited -- echo report ok >/dev/null
expect "a check's own line ends the crash: the next check can pass" "bin/ops-check -l limited -- true >/dev/null"
echo "{\"loop\":\"flagged\",\"date\":\"$(day 0)\",\"subtype\":\"success\",\"exit\":0,\"is_error\":true}" >> "$AGENT_OPS_DIR/runs.jsonl"
expect "a run that exited 0 with is_error also fails the check" "! bin/ops-check -l flagged -- true >/dev/null"
echo "{\"loop\":\"fine\",\"date\":\"$(day 0)\",\"subtype\":\"success\",\"exit\":0,\"is_error\":false}" >> "$AGENT_OPS_DIR/runs.jsonl"
expect "a healthy Claude run leaves the check alone" "bin/ops-check -l fine -- true >/dev/null"
expect "a run with no loop name is adhoc when the launchd label is 0 or unset" "XPC_SERVICE_NAME=0 bin/ops-check -- true >/dev/null; tail -1 $AGENT_OPS_DIR/runs.jsonl | grep -q '\"loop\":\"adhoc\"'"
expect "an app's own XPC name is not a loop name" "XPC_SERVICE_NAME=application.com.example.App.1.2 bin/ops-check -- true >/dev/null; tail -1 $AGENT_OPS_DIR/runs.jsonl | grep -q '\"loop\":\"adhoc\"'"
expect "OPS_LOOP wins over the launchd label" "OPS_LOOP=mine XPC_SERVICE_NAME=com.x.job bin/ops-check -- true >/dev/null; tail -1 $AGENT_OPS_DIR/runs.jsonl | grep -q '\"loop\":\"mine\"'"

echo "{\"loop\":\"adhoc\",\"date\":\"$(day 0)\",\"subtype\":\"error\",\"exit\":1,\"cost\":2}" >> "$AGENT_OPS_DIR/runs.jsonl"
echo "{\"loop\":\"adhoc\",\"date\":\"$(day 0)\",\"check\":\"fail\"}" >> "$AGENT_OPS_DIR/runs.jsonl"
out=$(bin/heartbeat.py | tail -1)
expect "heartbeat never alerts on adhoc runs" "! jq -e '.alerts | any(contains(\"adhoc\"))' <<<'$out' >/dev/null"
expect "adhoc runs still count in COSTS.md" "grep -q '^| adhoc | .*| \\\$2.00 |' $AGENT_OPS_DIR/COSTS.md"
expect "heartbeat flags the failed check" "jq -e '.alerts | any(startswith(\"check:broken\"))' <<<'$out' >/dev/null"
expect "heartbeat flags the silent loop" "jq -e '.alerts | index(\"silent:quiet\")' <<<'$out' >/dev/null"
expect "heartbeat flags the costly run" "jq -e '.alerts | any(startswith(\"cost:pricey\"))' <<<'$out' >/dev/null"
# the advisor's share says nothing about the loop's own work, and usual is the last 14 runs
adv=$(mktemp -d)
run() { echo "{\"loop\":\"$1\",\"date\":\"$(day $2)\",\"subtype\":\"success\",\"cost\":$3,\"models\":$4}"; }
{ for d in 6 5 4 3 2 1; do run advised $d 1 '{"claude-opus-5-6":1}'; run worse $d 1 '{"claude-opus-5-6":1}'; run onlyfable $d 1 '{"claude-fable-5-2":1}'; done
  run advised 0 5 '{"claude-opus-5-6":1.5,"claude-fable-5-2":3.5}'; run worse 0 5 '{"claude-opus-5-6":4,"claude-fable-5-2":1}'; run onlyfable 0 5 '{"claude-fable-5-2":5}'
  for d in $(seq 40 15); do run grew $d 1 '{"claude-opus-5-6":1}'; done; for d in $(seq 14 1); do run grew $d 4 '{"claude-opus-5-6":4}'; done; run grew 0 5 '{"claude-opus-5-6":5}'
  for d in 6 5 4 3 2 1; do run main $d 2.01 '{"claude-fable-5-2":2,"claude-haiku-5-5":0.01}'; run tiny $d 2.3 '{"claude-fable-5-2":2,"claude-haiku-5-5":0.3}'; run split $d 11.5 '{"claude-fable-5-2":10,"claude-sonnet-5-5":1.5}'; run both $d 13 '{"claude-fable-5-2":10,"claude-sonnet-5-5":3}'; run odd $d 1 '{"claude-opus-5-6":1}'; done
  run switched 7 2 '{"claude-opus-5-6":2}'; for d in 6 5 4 3 2 1; do run switched $d 2 '{"claude-fable-5-2":2}'; done; run switched 0 20 '{"claude-fable-5-2":20}'
  run main 0 20.01 '{"claude-fable-5-2":20,"claude-haiku-5-5":0.01}'; run tiny 0 2.4 '{"claude-fable-5-2":2.2,"claude-haiku-5-5":0.2}'; run split 0 16 '{"claude-fable-5-2":10,"claude-sonnet-5-5":6}'; run both 0 56 '{"claude-fable-5-2":50,"claude-sonnet-5-5":6}'; run odd 0 4.5 "{\"claude-opus-5-6\":4.5,\"claude-fable-5-2\":1$(printf '0%.0s' $(seq 400)),\"fable\":true}"
  for d in 8 7 6 5 4 2 1; do run mixed $d 1 '{"claude-opus-5-6":1}'; done; run mixed 3 6 '{"claude-opus-5-6":6}'; run mixed 0 5 '{"claude-opus-5-6":5}'; } > "$adv/runs.jsonl"
o=$(AGENT_OPS_DIR=$adv AGENT_OPS_ADVISOR=fable bin/heartbeat.py | tail -1)
expect "a run is costly on the loop's own spend: not on its advisor's, on a level it has held for 14 runs or on one it reached lately" "[ \"\$(jq -c '[.alerts[] | select(startswith(\"cost:\"))] | sort' <<<'$o')\" = '[\"cost:both\",\"cost:main\",\"cost:odd\",\"cost:onlyfable\",\"cost:worse\"]' ]"
expect "known gap: a loop on the advisor's model that switched to it within 15 runs isn't flagged" "! jq -e '.alerts | index(\"cost:switched\")' <<<'$o' >/dev/null"
expect "the alert names the loop's own spend" "grep -q 'worse: last run cost \\\$4.00 without its advisor (\\\$5.00 with it), over 3x its usual \\\$1.00' $adv/ALERTS.md"
mkdir "$adv/claude"; echo '{"advisorModel":"fable"}' > "$adv/claude/settings.json"
expect "the advisor is the one in Claude Code's settings" "env -u AGENT_OPS_ADVISOR AGENT_OPS_DIR=$adv CLAUDE_CONFIG_DIR=$adv/claude bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"cost:worse\") and (index(\"cost:advised\") | not)' >/dev/null"
expect "with no advisor set, every model counts" "env -u AGENT_OPS_ADVISOR AGENT_OPS_DIR=$adv CLAUDE_CONFIG_DIR=$adv bin/heartbeat.py | tail -1 | grep -q cost:advised"
expect "heartbeat leaves the healthy loop alone" "! jq -e '.alerts | any(contains(\"good\"))' <<<'$out' >/dev/null"
expect "heartbeat flags malformed ledger lines and keeps going" "jq -e '[.alerts[] | select(startswith(\"ledger:\"))] | length == 2' <<<'$out' >/dev/null"
expect "heartbeat writes COSTS.md" "grep -q '| pricey | 7 | 0 | 0 | \\\$15.00' $AGENT_OPS_DIR/COSTS.md"
expect "a run and its check line are one run in COSTS.md" "grep -q '^| fine | 1 |' $AGENT_OPS_DIR/COSTS.md"
expect "heartbeat logs its own pass line" "tail -1 $AGENT_OPS_DIR/runs.jsonl | grep -q '\"loop\": \"heartbeat\"'"
expect "an alert is sent once, then held for 3 days" "[ \"\$(bin/heartbeat.py | tail -1 | jq -c .sent)\" = '[]' ]"
expect "heartbeat writes every alert, sent or held, to ALERTS.md" "grep -q '^## check:broken\$' $AGENT_OPS_DIR/ALERTS.md && grep -q '^> broken: outcome check failed' $AGENT_OPS_DIR/ALERTS.md && grep -q '^## silent:quiet\$' $AGENT_OPS_DIR/ALERTS.md && grep -q \"^Updated \$(date +%F) \" $AGENT_OPS_DIR/ALERTS.md"
# with a registry, a loop that has no row is retired: no alerts, unless it ran after the registry's last edit
reg=$(mktemp -d); for d in 9 8 7 6; do echo "{\"loop\":\"gone\",\"date\":\"$(day $d)\",\"check\":\"fail\"}"; echo "{\"loop\":\"kept\",\"date\":\"$(day $d)\",\"check\":\"pass\"}"; done > "$reg/runs.jsonl"
printf '## Registry\n\n| Loop | Job |\n|---|---|\n| `Kept` | x |\n\n## Services\n\n| Service | Job |\n|---|---|\n| svc | y |\n' > "$reg/REGISTRY.md"
o=$(AGENT_OPS_DIR=$reg bin/heartbeat.py | tail -1)
expect "a loop retired from the registry neither fails nor goes silent" "! jq -e '.alerts | any(endswith(\":gone\"))' <<<'$o' >/dev/null"
expect "a registered loop still alerts, matched ignoring case and backticks" "jq -e '.alerts | index(\"silent:kept\")' <<<'$o' >/dev/null"
echo "{\"loop\":\"stray\",\"date\":\"$(date +%FT%T)\",\"check\":\"pass\"}" >> "$reg/runs.jsonl"; python3 -c 'import os, sys, time; os.utime(sys.argv[1], (time.time() - 2 * 86400,) * 2)' "$reg/REGISTRY.md"  # edited after gone's runs, before stray's
expect "a run after the registry's last edit with no row is unregistered" "AGENT_OPS_DIR=$reg bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"unregistered:stray\") and (index(\"unregistered:gone\") | not)' >/dev/null"
expect "AGENT_OPS_REGISTRY points the heartbeat at another registry" "mv $reg/REGISTRY.md $reg/R.md && AGENT_OPS_DIR=$reg AGENT_OPS_REGISTRY=$reg/R.md bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"unregistered:stray\")' >/dev/null"
chmod 000 "$reg/R.md"
expect "an unreadable registry is an alert, and every loop still alerts" "AGENT_OPS_DIR=$reg AGENT_OPS_REGISTRY=$reg/R.md bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"registry\") and index(\"check:gone\")' >/dev/null"
chmod 644 "$reg/R.md"; printf '# Loops\n\n| Loop |\n|---|\n| kept |\n' > "$reg/R.md"
expect "a registry with no Registry or Services table is an alert, and every loop still alerts" "AGENT_OPS_DIR=$reg AGENT_OPS_REGISTRY=$reg/R.md bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"registry\") and index(\"check:gone\")' >/dev/null"
rm -rf "$reg"
# a chief's runner runs the heartbeat beside the scheduled one; the lock makes them take turns
dr=$(mktemp -d); echo "{\"loop\":\"w\",\"date\":\"$(day 0)\",\"check\":\"fail\"}" > "$dr/runs.jsonl"
for i in 1 2 3; do AGENT_OPS_DIR=$dr AGENT_OPS_NOTIFY="sh -c 'sleep 1; echo sent >> $dr/sends2' n" bin/heartbeat.py >/dev/null & done; wait
expect "of three side-by-side heartbeats with a fresh alert, exactly one sends it" "[ \$(wc -l < $dr/sends2) = 1 ]"
rm -rf "$dr"
h=$(mktemp -d); echo "{\"loop\":\"x\",\"date\":\"$(day 1)\",\"check\":\"fail\"}" > "$h/runs.jsonl"; AGENT_OPS_DIR=$h bin/heartbeat.py >/dev/null
echo "{\"loop\":\"x\",\"date\":\"$(day 0)\",\"check\":\"fail\"}" >> "$h/runs.jsonl"
expect "a check failing again the next day is held too" "[ \"\$(AGENT_OPS_DIR=$h bin/heartbeat.py | tail -1 | jq -c .sent)\" = '[]' ]"; rm -rf "$h"
bin/ops-check -l measured -- sh -c 'echo good: 7 higher; echo good: 42 lower 30; echo 42 open lines; exit 1' >/dev/null
bin/ops-check -l unbarred -- sh -c 'echo good: 3.5 higher' >/dev/null
expect "ops-check records a check's last Good number, on a fail too" "grep '\"loop\":\"measured\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.value == 42 and .better == \"lower\" and .bar == 30 and .check == \"fail\"' >/dev/null"
expect "ops-check records a Good with no bar, and none when a check prints none" "grep '\"loop\":\"unbarred\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.value == 3.5 and (has(\"bar\") | not)' >/dev/null && grep '\"loop\":\"good\"' $AGENT_OPS_DIR/runs.jsonl | jq -e 'has(\"value\") | not' >/dev/null"
bin/ops-check -l crlf -- printf 'good: 5 higher 3 \r\n' >/dev/null
bin/ops-check -l malformed -- sh -c 'echo good: 1.2.3 higher; echo good: . lower' >/dev/null
expect "ops-check reads a Good line with CRLF or trailing blanks" "grep '\"loop\":\"crlf\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.value == 5 and .bar == 3' >/dev/null"
expect "a malformed Good line is ignored and the check is still logged" "grep '\"loop\":\"malformed\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.check == \"pass\" and (has(\"value\") | not)' >/dev/null"
bin/ops-check -l fresh -- echo good: 49 total >/dev/null
echo "{\"loop\":\"grown\",\"date\":\"$(day 9)\",\"check\":\"pass\",\"total\":40}" >> $AGENT_OPS_DIR/runs.jsonl
echo "{\"loop\":\"grown\",\"date\":\"$(day 8)\",\"check\":\"pass\",\"total\":44}" >> $AGENT_OPS_DIR/runs.jsonl
echo "{\"loop\":\"grown\",\"date\":\"$(day 2)\",\"check\":\"pass\",\"total\":47}" >> $AGENT_OPS_DIR/runs.jsonl
bin/ops-check -l grown -- echo good: 49 total 3 >/dev/null
expect "a running total is recorded, with no gain before it has a week of history" "grep '\"loop\":\"fresh\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.total == 49 and (has(\"value\") | not)' >/dev/null"
expect "a running total's value is its gain since the last total a week or more before" "grep '\"loop\":\"grown\"' $AGENT_OPS_DIR/runs.jsonl | tail -1 | jq -e '.total == 49 and .value == 5 and .better == \"higher\" and .bar == 3' >/dev/null"
expect "ops-check with no command is a usage error, not a pass" "! bin/ops-check -l empty -- 2>/dev/null && ! grep -q '\"loop\":\"empty\"' $AGENT_OPS_DIR/runs.jsonl"

# the watchman survives any ledger: bad bytes, a cut last line, odd field types, Z and offset dates, a future date
j=$(mktemp -d)
{ echo "{\"loop\":\"z\",\"date\":\"$(day 2)Z\",\"check\":\"pass\"}"; echo "{\"loop\":\"z\",\"date\":\"$(day 1).5-0100\",\"check\":\"pass\"}"; echo "{\"loop\":\"z\",\"date\":\"$(day 0)+05:30\",\"check\":\"pass\"}"
  echo '{"loop":["l"],"date":"2026-11-01T10:00:00"}'; echo '{"loop":"c","date":"","cost":"9"}'; echo '{"loop":"c","date":"2999-01-01T00:00:00"}'
  echo "{\"loop\":\"c\",\"date\":\"$(day 1)\",\"subtype\":\"success\",\"cost\":\"lots\"}"; printf 'nul\0 and \303(\n'; printf '{"loop":"cut","date":"2026-11-0'; } > "$j/runs.jsonl"
expect "heartbeat skips junk lines with an alert and logs its own line apart" "AGENT_OPS_DIR=$j bin/heartbeat.py | tail -1 | jq -e '[.alerts[] | select(startswith(\"ledger:\"))] | length == 5' >/dev/null && tail -1 $j/runs.jsonl | jq -e '.loop == \"heartbeat\"' >/dev/null"
rm -rf "$j"
# hooks in heartbeat.d filter the alerts and name files to commit; a broken one is an alert, never a crash; the notifier gets the due alerts by key
k=$(mktemp -d); mkdir "$k/heartbeat.d"
{ echo "{\"loop\":\"crashed-ok\",\"date\":\"$(day 0)\",\"subtype\":\"success\",\"exit\":1}"; echo "{\"loop\":\"x\",\"date\":\"$(day 0)\",\"check\":\"fail\"}"; } > "$k/runs.jsonl"
printf '#!/usr/bin/env python3\nimport json, sys\nc = json.load(sys.stdin)\na = {k: v for k, v in c["alerts"].items() if not k.startswith("check:")}\na["seen"] = str(len(c["runs"]))\nprint(json.dumps({"alerts": a, "commit": ["EXTRA.md"]}))\n' > "$k/heartbeat.d/10-filter"
printf '#!/bin/sh\necho '"'"'{"alerts": {}, "commit": "X.md"}'"'"'\n' > "$k/heartbeat.d/21-string"; printf '#!/bin/sh\nprintf "\\377\\376"\n' > "$k/heartbeat.d/22-bytes"; chmod +x "$k/heartbeat.d/21-string" "$k/heartbeat.d/22-bytes"
printf '#!/bin/sh\necho not json\n' > "$k/heartbeat.d/20-broken"; printf '#!/bin/sh\nexit 3\n' > "$k/heartbeat.d/30-ignored"
chmod +x "$k/heartbeat.d/10-filter" "$k/heartbeat.d/20-broken"
o=$(AGENT_OPS_DIR=$k AGENT_OPS_NOTIFY="sh -c 'cat > $k/due.json' n" bin/heartbeat.py | tail -1)
expect "heartbeat counts a run that says success but exited non-zero as crashed" "jq -e '.alerts | index(\"run:crashed-ok\")' <<<'$o' >/dev/null"
expect "a heartbeat hook drops and adds alerts" "jq -e '.alerts | (index(\"check:x\") | not) and index(\"seen\")' <<<'$o' >/dev/null"
expect "a hook naming its commit as a string, or printing bad bytes, is an alert" "jq -e '.alerts | index(\"hook:21-string\") and index(\"hook:22-bytes\")' <<<'$o' >/dev/null"
expect "a broken hook is an alert and leaves the alerts as they were" "jq -e '.alerts | index(\"hook:20-broken\") and index(\"seen\")' <<<'$o' >/dev/null"
expect "a hook that isn't executable doesn't run" "! jq -e '.alerts | index(\"hook:30-ignored\")' <<<'$o' >/dev/null"
expect "the notifier gets the due alerts by key on stdin" "jq -e 'has(\"seen\") and has(\"run:crashed-ok\")' $k/due.json >/dev/null"
rm -rf "$k"
for n in false /no/such/notifier "'unclosed"; do j=$(mktemp -d); echo "{\"loop\":\"x\",\"date\":\"$(day 0)\",\"check\":\"fail\"}" > "$j/runs.jsonl"
  expect "a notifier that fails ($n) makes the heartbeat's own line a fail" "AGENT_OPS_DIR=$j AGENT_OPS_NOTIFY=\"$n\" bin/heartbeat.py >/dev/null 2>&1; tail -1 $j/runs.jsonl | jq -e '.check == \"fail\" and (.detail | contains(\"notifier\"))' >/dev/null"; rm -rf "$j"; done

# git: it syncs only its own repo, and two writers to runs.jsonl never wedge it
r=$(mktemp -d); git init -q --bare "$r/o.git"; git clone -q "$r/o.git" "$r/a" 2>/dev/null; git clone -q "$r/o.git" "$r/b" 2>/dev/null
g2() { git -C "$1" -c user.name=t -c user.email=t@t "${@:2}"; }
echo '{"loop":"b","date":"2026-11-01T10:00:00","check":"pass"}' > "$r/b/runs.jsonl"; g2 "$r/b" add -A; g2 "$r/b" commit -qm b; g2 "$r/b" push -q origin HEAD
echo '{"loop":"a","date":"2026-11-01T11:00:00","check":"pass"}' > "$r/a/runs.jsonl"
AGENT_OPS_DIR="$r/a" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bin/heartbeat.py >/dev/null
expect "two writers' ledger lines merge and push" "g2 $r/a fetch -q && [ \$(g2 $r/a show origin/HEAD:runs.jsonl | grep -c '\"loop\"') = 3 ] && ! grep -q '<<<<' $r/a/runs.jsonl"
echo '{}' > "$r/a/missions.json"; g2 "$r/a" add missions.json; g2 "$r/a" commit -qm m; g2 "$r/a" push -q origin HEAD; echo '{"x":1}' > "$r/a/missions.json"; mkdir "$r/a/fleet"; echo page > "$r/a/fleet/dashboard.html"
g2 "$r/b" pull -q; echo remote > "$r/b/note.md"; g2 "$r/b" add note.md; g2 "$r/b" commit -qm b2; g2 "$r/b" push -q origin HEAD
expect "heartbeat commits only the ledger, COSTS.md and ALERTS.md, and syncs past other local edits" "AGENT_OPS_DIR=$r/a GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bin/heartbeat.py >/dev/null && g2 $r/a fetch -q && [ \"\$(g2 $r/a diff --name-only HEAD~1 HEAD | sort | tr '\\n' ' ')\" = 'ALERTS.md COSTS.md runs.jsonl ' ] && [ \"\$(g2 $r/a status --porcelain)\" = \"\$(printf ' M missions.json\\n?? alerts.json\\n?? fleet/')\" ] && [ \$(g2 $r/a rev-parse HEAD) = \$(g2 $r/a rev-parse origin/HEAD) ]"
g2 "$r/b" pull -q; echo '{"b":1}' > "$r/b/missions.json"; g2 "$r/b" commit -qam b3; g2 "$r/b" push -q origin HEAD
expect "local edits that clash with the remote fail the sync and stay as they were" "AGENT_OPS_DIR=$r/a GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bin/heartbeat.py >/dev/null; tail -1 $r/a/runs.jsonl | grep -q 'clash with the remote' && [ \"\$(cat $r/a/missions.json)\" = '{\"x\":1}' ] && [ -z \"\$(g2 $r/a ls-files -u)\$(g2 $r/a stash list)\" ]"
mkdir -p "$r/a/inner/.git"; echo '{"loop":"i","date":"2026-11-01T11:00:00","check":"pass"}' > "$r/a/inner/runs.jsonl"; head=$(g2 "$r/a" rev-parse HEAD)
expect "an empty .git inside never commits the enclosing repo" "AGENT_OPS_DIR=$r/a/inner bin/heartbeat.py >/dev/null && [ \$(g2 $r/a rev-parse HEAD) = $head ]"
mkdir "$r/c" && git init -q --bare "$r/c/o.git" && git clone -q "$r/c/o.git" "$r/c/w" 2>/dev/null && mkdir "$r/c/w/heartbeat.d"
printf '#!/bin/sh\necho made > "$AGENT_OPS_DIR/EXTRA.md"; echo "{\\"alerts\\": {}, \\"commit\\": [\\"EXTRA.md\\", \\"GONE.md\\"]}"\n' > "$r/c/w/heartbeat.d/board"; chmod +x "$r/c/w/heartbeat.d/board"
expect "the sync commits the files a hook names" "AGENT_OPS_DIR=$r/c/w GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bin/heartbeat.py >/dev/null && [ \"\$(g2 $r/c/w show --name-only --format= HEAD | sort | tr '\\n' ' ')\" = 'ALERTS.md COSTS.md EXTRA.md runs.jsonl ' ]"
rm -rf "$r"

# mission-guard: bless what's on the default branch (master here, to prove it isn't assumed), then catch drift
g=$(mktemp -d); git init -q --bare -b master "$g/origin.git"; git clone -q "$g/origin.git" "$g/w" 2>/dev/null
c() { git -C "$g/w" -c user.name=t -c user.email=t@t "$@"; }
printf '# C\n<!-- mission -->\nNever lower a baseline.\n<!-- /mission -->\nsteps\n' > "$g/w/C.md"
printf 'plain\n' > "$g/w/N.md"; printf '<!-- mission -->\nopen\n' > "$g/w/U.md"
c add . && c commit -qm c && c push -q origin HEAD:master
expect "mission-guard refuses a file with no blocks" "! bin/mission-guard bless $g/w/N.md 2>/dev/null"
expect "mission-guard refuses an unclosed block" "! bin/mission-guard bless $g/w/U.md 2>/dev/null"
expect "a failed bless records nothing" "[ ! -e $AGENT_OPS_DIR/missions.json ]"
bin/mission-guard bless "$g/w/C.md" >/dev/null
expect "mission-guard check is clean after bless" "bin/mission-guard check | grep -q '^1 of 1 charters clean'"
sed -i.bak 's/Never lower/Always lower/' "$g/w/C.md" && rm "$g/w/C.md.bak"
expect "mission-guard won't bless an unpushed edit" "! bin/mission-guard bless $g/w/C.md 2>/dev/null"
expect "mission-guard check ignores an unpushed edit" "bin/mission-guard check >/dev/null"
expect "mission-guard pr flags the edit in a checkout" "! (cd $g/w && $PWD/bin/mission-guard pr >/dev/null)"
expect "mission-guard pr needs no store" "o=\$(cd $g/w && AGENT_OPS_DIR=\$(mktemp -d) $PWD/bin/mission-guard pr); grep -q '^C.md: ' <<<\"\$o\""
expect "mission-guard pr passes a steps-only change" "(d=\$(mktemp -d) && git clone -q $g/origin.git \$d/c && echo more >> \$d/c/C.md && cd \$d/c && $PWD/bin/mission-guard pr >/dev/null)"
expect "mission-guard pr flags a change to the guard itself" "(d=\$(mktemp -d) && git clone -q $g/origin.git \$d/c && mkdir -p \$d/c/scripts && echo 'print(0)' > \$d/c/scripts/mission-guard && cd \$d/c && $PWD/bin/mission-guard pr >/dev/null; [ \$? = 1 ])"
expect "mission-guard pr flags a CI workflow change" "(d=\$(mktemp -d) && git clone -q $g/origin.git \$d/c && mkdir -p \$d/c/.github/workflows && echo x > \$d/c/.github/workflows/ci.yml && cd \$d/c && $PWD/bin/mission-guard pr >/dev/null; [ \$? = 1 ])"
expect "mission-guard pr fails closed with no origin" "(d=\$(mktemp -d) && git init -q \$d && cd \$d && $PWD/bin/mission-guard pr >/dev/null; [ \$? = 2 ])"
c commit -qam edit && c push -q origin HEAD:master
expect "mission-guard check fails on a pushed edit, with the diff" "o=\$(bin/mission-guard check); [ \$? = 1 ] && grep -q '^    +Always lower' <<<\"\$o\""
out=$(bin/heartbeat.py | tail -1)
expect "heartbeat alerts on mission drift, keyed by the charter" "jq -e '.alerts | any(startswith(\"mission:\") and endswith(\"/w/C.md\"))' <<<'$out' >/dev/null"
cp $AGENT_OPS_DIR/missions.json $AGENT_OPS_DIR/m.bak; echo '{' > $AGENT_OPS_DIR/missions.json
expect "a broken missions.json is a guard failure, not drift" "bin/heartbeat.py | tail -1 | jq -e '.alerts | index(\"mission-guard\")' >/dev/null"
mv $AGENT_OPS_DIR/m.bak $AGENT_OPS_DIR/missions.json
bin/mission-guard bless "$g/w/C.md" >/dev/null
expect "a bless after the push clears it" "bin/mission-guard check >/dev/null"
o=$(mktemp -d); git clone -q "$g/origin.git" "$o/c" 2>/dev/null; mkdir -p "$o/c/docs/orders"
printf '# Orders\n| Order | Moves | Stop rule | Read date |\n|---|---|---|---|\n\n## Changes\n\ndate | why | by\n2026-11-22 | created | you\n' > "$o/c/docs/orders/x.md"
git -C "$o/c" add . && git -C "$o/c" -c user.name=t -c user.email=t@t commit -qm o && git -C "$o/c" push -q origin HEAD:master
python3 - "$o/c/docs/orders/x.md" <<'PY'
import sys; p=sys.argv[1]; s=open(p).read()
open(p,'w').write(s.replace("|---|---|---|---|\n","|---|---|---|---|\n| Ship a page | visits | none | 2026-12-01 |\n")+"2026-11-23 | new order | sup |\n")
PY
expect "mission-guard orders passes one order with one Changes line" "(cd $o/c && $PWD/bin/mission-guard orders >/dev/null)"
echo "2026-11-23 | another | sup |" >> "$o/c/docs/orders/x.md"
expect "mission-guard orders refuses two Changes lines" "! (cd $o/c && $PWD/bin/mission-guard orders >/dev/null)"
git -C "$o/c" checkout -q -- . ; echo x > "$o/c/README.md"
expect "mission-guard orders refuses a non-Orders file" "! (cd $o/c && $PWD/bin/mission-guard orders >/dev/null)"
git -C "$o/c" checkout -q -- . ; git -C "$o/c" clean -qf; cp examples/orders.md "$o/c/docs/orders/new.md"
expect "mission-guard orders passes a new Orders file from the example" "(cd $o/c && $PWD/bin/mission-guard orders >/dev/null)"
rm "$o/c/docs/orders/new.md"; mkdir -p "$o/c/.github/workflows"; echo on: push > "$o/c/.github/workflows/ci.yml"
git -C "$o/c" add . && git -C "$o/c" -c user.name=t -c user.email=t@t commit -qm ci && git -C "$o/c" push -q origin HEAD:master
git -C "$o/c" mv .github/workflows/ci.yml .github/ci.yml
expect "mission-guard pr flags a protected file renamed out" "! (cd $o/c && $PWD/bin/mission-guard pr >/dev/null)"
rm -rf "$o"
rm -rf "$g"
a=$(mktemp -d); mkdir "$a/bin"
printf '#!/bin/sh\ncase "$*" in "pr view"*) echo "$GH_LOGIN";; *permission*) [ -n "$GH_PERM" ] && echo "$GH_PERM" || exit 1;; esac\n' > "$a/bin/gh"; chmod +x "$a/bin/gh"
gate() { PATH="$a/bin:$PATH" GH_LOGIN=$1 GH_PERM=$2 bin/mission-guard author 7 >/dev/null; echo $?; }
expect "mission-guard author passes a collaborator who can push" "[ \$(gate me write) = 0 ]"
expect "mission-guard author makes a read-only stranger X" "[ \$(gate stranger read) = 1 ]"
expect "mission-guard author fails closed when it can't read access" "[ \$(gate me '') = 2 ]"
rm -rf "$a"

exit $fail
