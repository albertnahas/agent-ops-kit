#!/usr/bin/env bash
# Scaffolds loops with bin/new-loop in a sandbox and holds the result to the kit's own tools: the charter
# blesses and stays clean under mission-guard, a Floor edit is caught, each loop's check fails before its
# report lands and passes after, the runner logs under its loop name, and the registry passes the
# factory's fleet.py --check when the factory is around. A template change new-loop can't fill fails here.
# Usage: tests/new-loop.test.sh   Needs bash, git, jq and python3. HOME and AGENT_OPS_DIR are temp folders;
# launchctl and crontab are stubs that fail the test if anything but --retire calls them.
set -uo pipefail
cd "$(dirname "$0")/.."
kit=$PWD factory=${AGENT_OPS_FACTORY:-$HOME/.agent-ops/factory}
s=$(mktemp -d) && trap 'rm -rf "$s"' EXIT
export HOME=$s/home AGENT_OPS_DIR=$s/ops GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME" "$s/stub"
for t in launchctl crontab; do printf '#!/bin/sh\necho "%s $*" >> %s/scheduled; exit 1\n' "$t" "$s" > "$s/stub/$t"; done
printf '#!/bin/sh\necho %s\n' "'{\"result\":\"done\",\"subtype\":\"success\",\"num_turns\":3,\"total_cost_usd\":0.42,\"usage\":{\"input_tokens\":1,\"cache_read_input_tokens\":0,\"cache_creation_input_tokens\":0,\"output_tokens\":1}}'" > "$s/stub/claude"
chmod +x "$s/stub/"*; export PATH="$s/stub:$PATH"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
tty() { python3 -c 'import os, subprocess, sys; m, s = os.openpty(); os.write(m, (sys.argv[1] + "\n").encode()); sys.exit(subprocess.call(sys.argv[2:], stdin=s))' "$@"; }

git init -q --bare "$s/origin.git" && git -C "$s/origin.git" symbolic-ref HEAD refs/heads/trunk
git clone -q "$s/origin.git" "$s/app" 2>/dev/null && cd "$s/app" && git checkout -q -b trunk
git commit -q --allow-empty -m init && git push -q origin HEAD
land() { git add -A && git commit -qm "$1" && git push -q origin HEAD; }
scaffold() { "$kit/bin/new-loop" --repo "$s/app" --mission "Keep issues triaged and p95 < 200ms; never close one a person opened without a reply (> 0)." \
  --limits "At most 20 comments a day." --source "origin's commit history" \
  --schedule "0 2 * * *" --x-surface "the billing folder" "$@"; }

out=$(scaffold --name triage --runtime launchd --floor "at least 1 commit" --measure "git rev-list --count origin/trunk" --project App 2>&1)
expect "new-loop scaffolds a launchd loop from the kit's template" "[ \$? = 0 ] || { echo \"\$out\"; false; }"
c=docs/loops/triage.md
expect "the charter carries the user's words in its mission blocks" "grep -qF 'Keep issues triaged and p95 < 200ms; never close one a person opened without a reply (> 0).' $c && grep -q '^At most 20 comments a day.' $c && grep -q '^- the billing folder' $c"
expect "the Mission holds the user's Floor and Source, and no Good block" "! grep -q '^## Good' $c && grep -q '^- \*\*Floor:\*\* at least 1 commit$' $c && grep -q \"^- \\*\\*Source:\\*\\* origin's commit history$\" $c && sed -n '/^## Mission/,/<!-- \/mission -->/p' $c | grep -q '^- \*\*Floor:'"
expect "the kill switch names the launchd job" "grep -q 'launchctl bootout gui/\$(id -u)/com.agent-ops.triage' $c"
expect "reports go to the loop's own folder" "grep -q 'docs/ops-reports/triage/' $c && ! grep -q 'docs/ops-reports/YYYY' $c"
expect "the Orders file names the loop, keeps no example Orders and logs one line" "grep -q '^# Orders: triage' docs/orders/triage.md && ! grep -q wedding docs/orders/triage.md && [ \$(grep -c '| new-loop |\| from new-loop |' docs/orders/triage.md) = 1 ]"
expect "the charter links its Orders, which carry no Target" "grep -q 'docs/orders/triage.md' $c && ! grep -q '^Target:' docs/orders/triage.md"
expect "the loop gets an empty lessons file its charter names" "grep -q 'docs/lessons/triage.md' $c && grep -q '^# Lessons: triage' docs/lessons/triage.md && ! grep -q '^- ' docs/lessons/triage.md"
expect "the runner exports OPS_LOOP with cost caps" "grep -q '^export OPS_LOOP=triage' $AGENT_OPS_DIR/runners/triage.sh && grep -q 'max-budget-usd 5' $AGENT_OPS_DIR/runners/triage.sh && grep -q 'max-turns 60' $AGENT_OPS_DIR/runners/triage.sh"
expect "the plist runs the runner at 02:00 and isn't installed" "python3 -c 'import plistlib,sys; p=plistlib.load(open(sys.argv[1],\"rb\")); assert p[\"StartCalendarInterval\"]=={\"Hour\":2,\"Minute\":0} and p[\"ProgramArguments\"]==[sys.argv[2]]' $AGENT_OPS_DIR/schedules/com.agent-ops.triage.plist $AGENT_OPS_DIR/runners/triage.sh && [ ! -e $HOME/Library/LaunchAgents ]"
expect "the registry gets one row with its check and reader" "grep -q '^| triage | App | mac | com.agent-ops.triage | 0 2 \* \* \* | \`docs/loops/triage.md\` | .*checks/triage.py.* | you |' $AGENT_OPS_DIR/REGISTRY.md"
expect "the repo gets the grader, the hooks and the guard it relies on" "[ -x scripts/mission-guard ] && [ -x bin/claude-run ] && [ -f .claude/agents/pr-grader.md ] && [ -f .claude/settings.json ]"
expect "a repo's own settings are kept, with a note to wire the guard" "d=\$(mktemp -d) && git init -q \$d && mkdir \$d/.claude && echo '{}' > \$d/.claude/settings.json && \"\$kit/bin/new-loop\" --repo \$d --name other --mission m --limits l --source s --schedule '0 2 * * *' --runtime cron --floor 'unmeasured: x' | grep -q 'merge the kit.s PreToolUse guard hook' && [ \"\$(cat \$d/.claude/settings.json)\" = '{}' ]"
expect "new-loop won't overwrite a loop" "! scaffold --name triage --runtime launchd --floor 'unmeasured: x' >/dev/null 2>&1"

# the built-ins: a fresh AGENT_OPS_DIR gets the heartbeat with its first loop; the chief of staff only on --chief
spec="$kit/skills/new-loop/questions.json" reg=$AGENT_OPS_DIR/REGISTRY.md
at() { python3 -c 'import plistlib, sys; t = plistlib.load(open(sys.argv[1], "rb"))["StartCalendarInterval"]; print(t["Minute"], t["Hour"], "* * *")' "$AGENT_OPS_DIR/schedules/com.agent-ops.$1.plist"; }
expect "a fresh setup writes the heartbeat beside the first loop, and no chief" "[ -x $AGENT_OPS_DIR/runners/heartbeat.sh ] && [ ! -e $AGENT_OPS_DIR/runners/chief.sh ] && [ ! -e docs/loops/chief.md ] && grep -q 'Schedule the heartbeat' <<<\"\$out\""
expect "the heartbeat's parent is you, with a Break-glass row, at the spec's time" "grep -q '^| heartbeat |  | mac | com.agent-ops.heartbeat | .* | you |  |  |\$' $reg && grep -q '^| heartbeat | the watchman' $reg && [ \"\$(at heartbeat)\" = \"\$(jq -r '.builtins.loops[0].schedule' $spec)\" ]"
expect "the heartbeat's runner runs the kit's heartbeat" "grep -q \"exec .*$kit/bin/heartbeat.py\" $AGENT_OPS_DIR/runners/heartbeat.sh"
expect "examples/crontab runs the built-ins at the spec's times" "[ -z \"\$(jq -r '.builtins.loops[] | .schedule + \" \" + .id' $spec | while read m h d mo w id; do grep -q \"^\$m \$h \$d \$mo \$w .*runners/\$id.sh\" $kit/examples/crontab || echo \$id; done)\" ]"
expect "the built-in names are reserved for the built-ins" "! scaffold --name chief --runtime cron --floor 'unmeasured: x' >/dev/null 2>&1 && ! scaffold --name heartbeat --runtime cron --floor 'unmeasured: x' >/dev/null 2>&1"
out=$("$kit/bin/new-loop" --chief --repo "$s/app" 2>&1)
expect "--chief installs the chief of staff: charter, queue, check, runner and schedule" "[ \$? = 0 ] && [ -x $AGENT_OPS_DIR/runners/chief.sh ] && [ -f $AGENT_OPS_DIR/checks/chief.py ] && [ -f docs/loops/chief.md ] && head -2 $AGENT_OPS_DIR/QUEUE.md | grep -q '^due | kind | item | owner' && [ -f $AGENT_OPS_DIR/DONE.md ] && [ \"\$(at chief)\" = \"\$(jq -r '.builtins.loops[1].schedule' $spec)\" ] || { echo \"\$out\"; false; }"
expect "the chief is Role chief, and it adopts the heartbeat and every loop whose parent was you" "grep -q '^| chief |  | mac | com.agent-ops.chief | .* | \`docs/loops/chief.md\` | .*checks/chief.py.* | you |  | chief |\$' $reg && grep -q '^| heartbeat |  | mac | .* | chief |  |  |\$' $reg && grep -q '^| triage | .* | chief |  |  |\$' $reg && ! grep -q 'Schedule the heartbeat' <<<\"\$out\""
expect "the chief's charter is filled, with its kill switch and its paths" "! grep -q '{{' docs/loops/chief.md && grep -q 'launchctl bootout gui/\$(id -u)/com.agent-ops.chief' docs/loops/chief.md && grep -qF \"$AGENT_OPS_DIR/QUEUE.md\" docs/loops/chief.md"
expect "the chief's runner runs the heartbeat before Claude" "[ \$(grep -n 'bin/heartbeat.py' $AGENT_OPS_DIR/runners/chief.sh | cut -d: -f1) -lt \$(grep -n 'claude-run' $AGENT_OPS_DIR/runners/chief.sh | cut -d: -f1) ]"
l=$kit/templates/listening-loop/LISTEN_LOOP.md
expect "the listening-loop template starts paused, keeps three mission blocks and the report's ten parts" "grep -q '^status: paused\$' $l && [ \$(grep -c '^<!-- mission -->' $l) = 3 ] && awk '/^<!-- mission -->/{m=1} /^<!-- \\/mission -->/{m=0} m && /privacy policy/{f=1} END{exit !f}' $l && ! grep -qi 'mochipal' $l && for h in TLDR Numbers People 'Looking for' 'Coming back' Escalations 'Orders requests' 'For strategy' Handoff 'Next run: YYYY-MM-DD'; do grep -q \"\$h\" $l || exit 1; done"
expect "--chief refuses a second chief" "! $kit/bin/new-loop --chief --repo $s/app >/dev/null 2>&1"

land "triage loop"
guarded=$(grep -lx '[[:space:]]*<!-- mission -->[[:space:]]*' docs/loops/*.md docs/orders/*.md)
tty "$(for f in $guarded; do printf '%s ' "${f##*/}"; done | sed 's/ $//')" "$kit/bin/mission-guard" bless $guarded >/dev/null
expect "mission-guard blesses the charter and finds it clean" "out=\$($kit/bin/mission-guard check); [ \$? = 0 ] && grep -q \"^\$(wc -w <<<\"\$guarded\" | tr -d ' ') of \" <<<\"\$out\""
git checkout -q -b lower && sed -i.bak 's/at least 1 commit$/at least 0 commits/' $c && rm $c.bak && git commit -qam lower
expect "mission-guard pr makes a Floor edit X" "! $kit/bin/mission-guard pr >/dev/null"
git checkout -q trunk && git checkout -q -b orders && echo "$(date +%F) | first review | you" >> docs/orders/triage.md && git commit -qam orders
expect "mission-guard orders passes the scaffolded Orders with one appended line" "$kit/bin/mission-guard orders >/dev/null"
git checkout -q trunk

check="$kit/bin/ops-check -- python3 $AGENT_OPS_DIR/checks/triage.py"
expect "the check fails before today's report lands" "! OPS_LOOP=triage $check >/dev/null"
report() { mkdir -p "docs/ops-reports/$1" && printf '## TLDR\n- x\n## KPIs\nx\n## Findings\nx\n## Actions taken\nx\n## Escalations\nx\n## Handoff\nx\n' > "docs/ops-reports/$1/$(date +%F).md"; }
report triage
git checkout -q -b "ops/triage-$(date +%F)-report" && land report && git checkout -q trunk
expect "ops-check passes the loop's own check once its report is on a branch" "OPS_LOOP=triage $check | grep -q '\"loop\":\"triage\",.*\"check\":\"pass\"'"
"$AGENT_OPS_DIR/runners/triage.sh"
expect "the runner logs Claude's run and the check under the loop's name" "grep -q '\"loop\":\"triage\".*\"subtype\":\"success\".*\"cost\":0.42' $AGENT_OPS_DIR/runs.jsonl && tail -1 $AGENT_OPS_DIR/runs.jsonl | grep -q '\"loop\":\"triage\",.*\"check\":\"pass\"'"

cq="python3 $AGENT_OPS_DIR/checks/chief.py"
expect "the chief's check passes an empty queue" "$cq | grep -q 'queue valid, 0 open lines' && $cq | grep -q '^good: 0 higher'"
echo "$(date +%F) | check | look at x | chief | read it | read | agent" >> $AGENT_OPS_DIR/QUEUE.md
expect "the chief's check fails a chief item due today that wasn't worked" "! o=\$($cq) && grep -q 'line 3: chief item due' <<<\"\$o\""
sed -i.bak '3,$d' $AGENT_OPS_DIR/QUEUE.md && rm $AGENT_OPS_DIR/QUEUE.md.bak
expect "--chief writes the queue cap once, at the kit's default of 50" "jq -e '.queue_cap == 50' $AGENT_OPS_DIR/chief.json >/dev/null && ! grep -qE '\\b(30|50)\\b' docs/loops/chief.md $AGENT_OPS_DIR/checks/chief.py"
echo '{"queue_cap": 3}' > $AGENT_OPS_DIR/chief.json
d=2099-01-01; for l in "founder|chief|a" "agent|you|b" "agent|chief|c" "agent|chief|d" "agent|you|e" "agent|chief|f"; do IFS='|' read src own it <<<"$l"; echo "$d | k | $it | $own | n | w | $src" >> $AGENT_OPS_DIR/QUEUE.md; done
expect "the chief's check reads the queue cap from chief.json" "! o=\$($cq) && grep -q '6 open lines, the queue cap is 3' <<<\"\$o\""
expect "--over-cap picks the oldest agent lines the human doesn't own, never a founder or a you line" "[ \"\$($cq --over-cap | cut -d'|' -f3 | tr -d ' ' | tr '\\n' ' ')\" = 'c d f ' ]"
echo '{"queue_cap": 1}' > $AGENT_OPS_DIR/chief.json
sed -i.bak '/| chief | n | w | agent$/d' $AGENT_OPS_DIR/QUEUE.md && rm $AGENT_OPS_DIR/QUEUE.md.bak
expect "over the cap with only founder and you lines left, --over-cap picks none and the check still fails" "[ -z \"\$($cq --over-cap)\" ] && ! $cq >/dev/null"
echo '{"queue_cap": 50}' > $AGENT_OPS_DIR/chief.json && sed -i.bak '3,$d' $AGENT_OPS_DIR/QUEUE.md && rm $AGENT_OPS_DIR/QUEUE.md.bak
printf 'One thing needs you\nRenew the domain by Friday.\n' > $AGENT_OPS_DIR/BRIEF.md
expect "with no notifier the brief is kept and the chief's check fails" "env -u AGENT_OPS_NOTIFY $AGENT_OPS_DIR/runners/chief.sh; [ -f $AGENT_OPS_DIR/BRIEF.md ] && tail -1 $AGENT_OPS_DIR/runs.jsonl | jq -e '.loop == \"chief\" and .check == \"fail\" and (.detail | contains(\"BRIEF.md\"))' >/dev/null"
expect "every chief run starts with a heartbeat run" "grep -E '\"loop\": ?\"(heartbeat|chief)\"' $AGENT_OPS_DIR/runs.jsonl | tail -3 | jq -r .loop | tr '\n' ' ' | grep -qx 'heartbeat chief chief ' && [ -f $AGENT_OPS_DIR/ALERTS.md ]"
n=$(grep -c '"loop": "heartbeat"' $AGENT_OPS_DIR/runs.jsonl)
(cd / && AGENT_OPS_NOTIFY="sh -c 'printf \"%s|%s\" \"\$1\" \"\$2\" > $s/sent; cat > $s/stdin' notify" $AGENT_OPS_DIR/runners/chief.sh)
expect "the chief's runner, started from anywhere, sends the brief through AGENT_OPS_NOTIFY, with it as JSON on stdin, and passes its check" "[ \"\$(cat $s/sent)\" = 'One thing needs you|Renew the domain by Friday.' ] && jq -e '.brief == \"One thing needs you\"' $s/stdin >/dev/null && [ ! -e $AGENT_OPS_DIR/BRIEF.md ] && tail -1 $AGENT_OPS_DIR/runs.jsonl | jq -e '.loop == \"chief\" and .check == \"pass\"' >/dev/null"
expect "the heartbeat runs again on the next chief run, whenever the last one was" "[ \$(grep -c '\"loop\": \"heartbeat\"' $AGENT_OPS_DIR/runs.jsonl) = \$((n + 1)) ]"
: > $AGENT_OPS_DIR/BRIEF.md; $AGENT_OPS_DIR/runners/chief.sh
expect "an empty brief is nothing to say: removed, and the check passes" "[ ! -e $AGENT_OPS_DIR/BRIEF.md ] && tail -1 $AGENT_OPS_DIR/runs.jsonl | jq -e '.check == \"pass\"' >/dev/null"

out=$(scaffold --name growth --runtime cron --schedule "30 6 * * 1-5" --floor "at least 1000 commits" --measure "git rev-list --count origin/trunk" --parent triage --budget 2.5 --turns 20 --mission "merged PRs | week" --project "A|B" 2>&1)
expect "new-loop scaffolds a cron loop next to the first" "[ \$? = 0 ] && grep -q '^30 6 \* \* 1-5 PATH=.* AGENT_OPS_DIR=.*runners/growth.sh' $AGENT_OPS_DIR/schedules/growth.cron"
expect "a | in an answer is escaped in the KPI table and the registry" "grep -qF '| merged PRs \\| week | at least 1000 commits |' docs/loops/growth.md && grep -qF '| growth | A\\|B | cron |' $AGENT_OPS_DIR/REGISTRY.md"
report growth && land growth
expect "a check fails when the Floor's number isn't met" "! python3 $AGENT_OPS_DIR/checks/growth.py > $s/growth.out && grep -q 'is not at least the Floor of 1000' $s/growth.out"
out=$(scaffold --name weekly --runtime cloud --schedule "0 9 * * 1" --floor "unmeasured: no issue data yet" --parent triage 2>&1)
expect "new-loop writes a cloud routine prompt that points at the charter" "[ \$? = 0 ] && grep -q 'Read docs/loops/weekly.md and run it' $AGENT_OPS_DIR/schedules/weekly.routine.md && [ ! -e $AGENT_OPS_DIR/runners/weekly.sh ]"
expect "a loop with a Parent has it in the registry and its Orders" "grep -q '^| weekly |  | cloud | routine:weekly | .* | triage |  |  |\$' $AGENT_OPS_DIR/REGISTRY.md && grep -q '^Parent: triage, at the checkpoints it picks' docs/orders/weekly.md && grep -qx \"Next check: $(date +%F)\" docs/orders/weekly.md"
out=$(scaffold --name revenue --runtime cloud --schedule "0 9 * * 4" --floor 'at least $600 gross in the last 30 days' --measure "echo 700" --parent triage 2>&1)
expect "a Floor with a currency sign is a measured Floor" "[ \$? = 0 ] && grep -qF '| revenue |' $AGENT_OPS_DIR/REGISTRY.md"
out=$(AGENT_OPS_REGISTRY=$s/elsewhere/fleet-registry.md scaffold --name movable --runtime cloud --schedule "0 9 * * 2" --floor "unmeasured: x" 2>&1)
expect "AGENT_OPS_REGISTRY moves the registry row out of AGENT_OPS_DIR" "[ \$? = 0 ] && grep -q '^| movable |' $s/elsewhere/fleet-registry.md && ! grep -q '^| movable |' $AGENT_OPS_DIR/REGISTRY.md && grep -q 'fleet-registry.md' <<<\"\$out\""
mkdir -p $s/spelt && printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Role | Handle | Stands for | Delivers to |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n' > $s/spelt/REGISTRY.md
spelt() { AGENT_OPS_REGISTRY=$s/spelt/REGISTRY.md scaffold --runtime cloud --schedule "0 9 * * 3" --floor "unmeasured: x" --delivers-to you "$@"; }
expect "a registry with Stands for refuses a loop with no handle, or a Stands for that doesn't spell it" \
  "! spelt --name quiet >/dev/null 2>&1 && ! spelt --name loud --handle help --stands-for 'Handles every Letter Problem' >/dev/null 2>&1 && ! grep -qE '^\| (quiet|loud) \|' $s/spelt/REGISTRY.md"
expect "a handle that is a built-in's, under 3 or over 6 letters is refused" \
  "! spelt --name beat --handle pulse --stands-for 'Pings Unattended Loops for Silent Errors' >/dev/null 2>&1 && ! spelt --name tiny --handle x --stands-for X >/dev/null 2>&1 && ! spelt --name huge --handle shipped --stands-for 'Sweeps Heals Improves Protects Plus Every Day' >/dev/null 2>&1 && ! grep -qE '^\| (beat|tiny|huge) \|' $s/spelt/REGISTRY.md"
expect "the row gets its handle and what it stands for, each cell under its own column" \
  "spelt --name helper --handle HELP --stands-for 'Handles Every Letter Problem' >/dev/null 2>&1 && grep -q '^| helper |  | cloud | routine:helper | 0 9 \* \* 3 | .* | you |  | help | Handles Every Letter Problem | you |\$' $s/spelt/REGISTRY.md"
expect "a handle another row has, or that row's name, is refused" \
  "! spelt --name helper2 --handle help --stands-for 'Handles Every Letter Problem' >/dev/null 2>&1 && ! grep -q '^| helper2 |' $s/spelt/REGISTRY.md"
printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Escalates to | Role |\n|---|---|---|---|---|---|---|---|---|---|---|\n' > $s/spelt/old.md
expect "an older registry's Read by, Supervisor and Escalates to get the parent" \
  "AGENT_OPS_REGISTRY=$s/spelt/old.md scaffold --name olden --runtime cloud --schedule '0 9 * * 4' --floor 'unmeasured: x' --parent triage >/dev/null 2>&1 && grep -q '^| olden | .* | triage | triage | triage |  |\$' $s/spelt/old.md"
expect "launchd refuses a schedule it can't express" "! scaffold --name ranged --runtime launchd --schedule '0 9 * * 1-5' --floor 'unmeasured: x' >/dev/null 2>&1"
expect "a second loop adds no second heartbeat" "[ \$(grep -c '^| heartbeat |' $AGENT_OPS_DIR/REGISTRY.md) = 2 ]"
expect "the registry holds all three loops" "[ \$(grep -cE '^\| (triage|growth|weekly) \|' $AGENT_OPS_DIR/REGISTRY.md) = 3 ]"
out=$(scaffold --name desk --runtime app --floor "unmeasured: x" 2>&1)
expect "new-loop writes a desktop app task the registry and kill switch name" "[ \$? = 0 ] && [ -f $AGENT_OPS_DIR/schedules/desk.task.md ] && grep -q '^| desk |  | app | task:desk |' $AGENT_OPS_DIR/REGISTRY.md && grep -q 'disable the scheduled task \`desk\`' docs/loops/desk.md"
touch $AGENT_OPS_DIR/schedules/app-triage.cron $AGENT_OPS_DIR/schedules/nope.cron
out=$("$kit/bin/new-loop" --reschedule --repo "$s/app" --name triage --runtime cron --schedule "15 3 * * *" 2>&1)
expect "--reschedule moves a loop from launchd to cron" "[ \$? = 0 ] && grep -q '^| triage | App | cron | cron:triage.sh | 15 3 \* \* \* |' $AGENT_OPS_DIR/REGISTRY.md && grep -q '^15 3 ' $AGENT_OPS_DIR/schedules/triage.cron && [ ! -e $AGENT_OPS_DIR/schedules/com.agent-ops.triage.plist ] && [ -x $AGENT_OPS_DIR/runners/triage.sh ]"
expect "--reschedule rewrites the kill switch and says it's a founder PR" "grep -q \"Hard stop:\*\* \\\`crontab -l | grep -v 'runners/triage.sh'\" $c && grep -q 'founder PR' <<<\"\$out\" && grep -q 'Stop the old schedule: launchctl bootout gui/\$(id -u)/com.agent-ops.triage; rm ~/Library/LaunchAgents/com.agent-ops.triage.plist' <<<\"\$out\""
expect "--reschedule refuses a loop it doesn't know, before touching its files" "! $kit/bin/new-loop --reschedule --repo $s/app --name nope --runtime cron --schedule '0 1 * * *' >/dev/null 2>&1 && [ -e $AGENT_OPS_DIR/schedules/nope.cron ]"
expect "--reschedule leaves other loops' files alone" "[ -e $AGENT_OPS_DIR/schedules/app-triage.cron ]"
"$kit/bin/new-loop" --reschedule --repo "$s/app" --name growth --runtime launchd --schedule "0 7 * * *" >/dev/null
expect "--reschedule keeps the runner's own caps, decimals included" "grep -q 'max-budget-usd 2.5' $AGENT_OPS_DIR/runners/growth.sh && grep -q 'max-turns 20' $AGENT_OPS_DIR/runners/growth.sh && [ ! -e $AGENT_OPS_DIR/schedules/growth.cron ]"
expect "every question and default in the spec is a new-loop flag" "h=\$($kit/bin/new-loop --help); [ -z \"\$(jq -r '.new[].id, .defaults[].id' $kit/skills/new-loop/questions.json | while read q; do grep -q -- \"--\$q \" <<<\"\$h\" || echo \$q; done)\" ]"
need=$(jq -r '[.new[] | select(.required) | "--" + .id] | join(", ")' "$kit/skills/new-loop/questions.json")
expect "a starter is asked only the spec's required questions" "[ \"\$($kit/bin/new-loop 2>&1 | tail -1)\" = \"new-loop: error: missing \$need\" ]"
git init -q "$s/My Shop (v2)" && (cd "$s/My Shop (v2)" && "$kit/bin/new-loop" --mission "Answer every support email within a day.
Never promise a refund." --source "the support inbox" --floor "unmeasured: no inbox access yet" --runtime cloud --schedule "0 8 * * *" --project Shop >/dev/null)
sc="$s/My Shop (v2)/docs/loops/my-shop-v2.md"
expect "the essentials alone scaffold a loop, named after its repo, with the spec's default limits" "grep -qF \"\$(jq -r '.defaults[] | select(.id == \"limits\") | .default' $kit/skills/new-loop/questions.json)\" \"\$sc\" && grep -q '^| my-shop-v2 | Shop | cloud | routine:my-shop-v2 |' $AGENT_OPS_DIR/REGISTRY.md"
expect "a two-line mission makes a one-line KPI row" "grep -qx '| Answer every support email within a day. Never promise a refund. | unmeasured: no inbox access yet | below the Floor |' \"\$sc\""
git init -q "$s/Über Café" && (cd "$s/Über Café" && mkdir -p sub && cd sub && "$kit/bin/new-loop" --mission m --source s --floor 'unmeasured: x' --runtime cloud --schedule '0 8 * * *' >/dev/null)
expect "accented folder names become plain letters, found from a subfolder" "[ -f '$s/Über Café/docs/loops/uber-cafe.md' ]"
blank=$("$kit/bin/new-loop" --mission '  ' --source s --floor 'unmeasured: x' --runtime cloud --schedule '0 8 * * *' 2>&1)
expect "a blank required answer counts as missing" "grep -q 'missing --mission\$' <<<\"\$blank\""
git init -q "$s/日本" && expect "a folder name with nothing usable asks for --name" "o=\$(cd $s/日本 && $kit/bin/new-loop --mission m --source s --floor 'unmeasured: x' --runtime cloud --schedule '0 8 * * *' 2>&1); [ \$? != 0 ] && grep -q 'pass one when' <<<\"\$o\"" 
expect "adhoc is reserved for runs with no loop name" "(cd $s/日本 && ! $kit/bin/new-loop --name adhoc --mission m --source s --floor 'unmeasured: x' --runtime cloud --schedule '0 8 * * *' >$s/adhoc.out 2>&1) && grep -q 'nobody or adhoc' $s/adhoc.out"
expect "nothing was installed with launchctl or crontab" "[ ! -e $s/scheduled ]"

o2=$s/ops2; out=$(AGENT_OPS_DIR=$o2 scaffold --name boss --runtime cron --floor 'unmeasured: x' --role chief 2>&1)
expect "a fresh setup whose first loop is the chief gets the heartbeat, read by that chief" "[ \$? = 0 ] && grep -q '^| heartbeat |  | cron | cron:heartbeat.sh | .* | boss |' $o2/REGISTRY.md && grep -q '^| boss | .* | chief |\$' $o2/REGISTRY.md"
expect "a chief of your own runs the heartbeat before Claude too" "[ \$(grep -n 'bin/heartbeat.py' $o2/runners/boss.sh | cut -d: -f1) -lt \$(grep -n 'claude-run' $o2/runners/boss.sh | cut -d: -f1) ] && ! grep -q 'heartbeat.py' $AGENT_OPS_DIR/runners/growth.sh"
AGENT_OPS_DIR=$o2 "$o2/runners/boss.sh"
expect "so its run logs the heartbeat, then itself" "grep -E '\"loop\": ?\"(heartbeat|boss)\"' $o2/runs.jsonl | jq -r .loop | head -2 | tr '\n' ' ' | grep -qx 'heartbeat boss '"
expect "a chief of your own is told to work the heartbeat's alerts" "grep -q 'ALERTS.md' $o2/runners/boss.sh && grep -qF -- \"--add-dir $o2\" $o2/runners/boss.sh"
expect "--reschedule won't move a chief off this machine" "! AGENT_OPS_DIR=$o2 $kit/bin/new-loop --reschedule --repo $s/app --name boss --runtime cloud --schedule '0 6 * * *' >/dev/null 2>&1 && grep -q 'bin/heartbeat.py' $o2/runners/boss.sh"
expect "--reschedule keeps a chief's heartbeat line" "AGENT_OPS_DIR=$o2 $kit/bin/new-loop --reschedule --repo $s/app --name boss --runtime cron --schedule '0 6 * * *' >/dev/null && grep -q 'bin/heartbeat.py' $o2/runners/boss.sh"
o4=$s/ops4; git init -q $s/app4 && mkdir -p $o4 && printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Delivers to | Role |\n|---|---|---|---|---|---|---|---|---|---|\n| chief |  | cron | x | daily | x | x | you |  |  |\n' > $o4/REGISTRY.md
expect "--chief writes nothing when a loop is already named chief" "! AGENT_OPS_DIR=$o4 $kit/bin/new-loop --chief --repo $s/app4 >/dev/null 2>&1 && [ ! -e $s/app4/docs ] && [ ! -e $o4/runners/chief.sh ] && [ ! -e $o4/QUEUE.md ]"
expect "--chief refuses when your own loop is the chief" "! AGENT_OPS_DIR=$o2 $kit/bin/new-loop --chief --repo $s/app >/dev/null 2>&1 && ! grep -q '^| chief |' $o2/REGISTRY.md"
expect "--role chief is refused while the built-in chief is there" "! scaffold --name lead --runtime cron --floor 'unmeasured: x' --role chief >/dev/null 2>&1 && ! grep -q '^| lead |' $AGENT_OPS_DIR/REGISTRY.md"
expect "--role chief is refused on a runtime that can't run the heartbeat first" "o=\$(AGENT_OPS_DIR=$s/ops3 scaffold --name far --runtime cloud --floor 'unmeasured: x' --role chief 2>&1); [ \$? != 0 ] && grep -q 'launchd or cron' <<<\"\$o\""
out=$("$kit/bin/new-loop" --retire chief 2>&1)
expect "--retire stops the built-in chief and removes its files and row" "[ \$? = 0 ] && grep -q \"launchctl bootout gui/\$(id -u)/com.agent-ops.chief\" $s/scheduled && [ ! -e $AGENT_OPS_DIR/runners/chief.sh ] && [ ! -e $AGENT_OPS_DIR/schedules/com.agent-ops.chief.plist ] && [ ! -e $AGENT_OPS_DIR/checks/chief.py ] && ! grep -q '^| chief |' $AGENT_OPS_DIR/REGISTRY.md && [ -f docs/loops/chief.md ] && [ -f $AGENT_OPS_DIR/QUEUE.md ]"
expect "--retire gives the chief's loops back to you" "grep -q '^| heartbeat | .* | you |  |  |\$' $AGENT_OPS_DIR/REGISTRY.md && grep -q '^| triage | .* | you |  |  |\$' $AGENT_OPS_DIR/REGISTRY.md"
out=$(scaffold --name lead --runtime cron --floor 'unmeasured: x' --role chief 2>&1)
expect "with the built-in gone, your own loop can be the chief, and adopts the heartbeat" "[ \$? = 0 ] && grep -q '^| heartbeat | .* | lead |  |  |\$' $AGENT_OPS_DIR/REGISTRY.md"
expect "a second chief of your own is refused" "! scaffold --name lead2 --runtime cron --floor 'unmeasured: x' --role chief >/dev/null 2>&1 && ! grep -q '^| lead2 |' $AGENT_OPS_DIR/REGISTRY.md"
"$kit/bin/new-loop" --reschedule --name heartbeat --runtime launchd --schedule '30 7 * * *' >/dev/null
expect "--reschedule won't move the heartbeat off this machine" "! $kit/bin/new-loop --reschedule --name heartbeat --runtime cloud --schedule '0 7 * * *' >/dev/null 2>&1 && [ -x $AGENT_OPS_DIR/runners/heartbeat.sh ]"
expect "--reschedule moves the heartbeat and keeps its own runner" "grep -q '^| heartbeat |  | mac | com.agent-ops.heartbeat | 30 7 ' $AGENT_OPS_DIR/REGISTRY.md && grep -q 'bin/heartbeat.py' $AGENT_OPS_DIR/runners/heartbeat.sh"
expect "--retire refuses the heartbeat while a chief runs it" "o=\$(AGENT_OPS_DIR=$o2 $kit/bin/new-loop --retire heartbeat 2>&1); [ \$? != 0 ] && grep -q 'retire boss first' <<<\"\$o\" && grep -q '^| heartbeat |' $o2/REGISTRY.md"
AGENT_OPS_DIR=$o2 "$kit/bin/new-loop" --retire boss >/dev/null
mkdir -p $s/stub2 && printf '#!/bin/sh\nif [ "$1" = -l ]; then printf "0 9 * * * ops-check -l my-shop-v2 -- python3 /o/checks/my-shop-v2.py\\n0 7 * * * /o/runners/heartbeat.sh\\n"; else cat > %s/newtab; fi\n' "$s" > $s/stub2/crontab && chmod +x $s/stub2/crontab
out=$(AGENT_OPS_DIR=$o2 PATH=$s/stub2:$PATH "$kit/bin/new-loop" --retire heartbeat 2>&1)
expect "--retire removes the heartbeat's Registry and Break-glass rows, and its crontab line" "[ \$? = 0 ] && ! grep -q '^| heartbeat |' $o2/REGISTRY.md && [ \"\$(cat $s/newtab)\" = '0 9 * * * ops-check -l my-shop-v2 -- python3 /o/checks/my-shop-v2.py' ]"
expect "--chief after the heartbeat was retired writes a new one, whatever the ledger remembers" "AGENT_OPS_DIR=$o2 $kit/bin/new-loop --chief --repo $s/app4 >/dev/null && [ -x $o2/runners/heartbeat.sh ] && grep -q '^| heartbeat | .* | chief |' $o2/REGISTRY.md"
expect "--retire of a routine removes the crontab line that runs its check" "PATH=$s/stub2:\$PATH $kit/bin/new-loop --retire my-shop-v2 >/dev/null && [ \"\$(cat $s/newtab)\" = '0 7 * * * /o/runners/heartbeat.sh' ]"
o5=$s/ops5; mkdir -p $o5 && echo '{"loop":"old","date":"2020-01-01T00:00:00","check":"pass"}' > $o5/runs.jsonl
out=$(AGENT_OPS_DIR=$o5 AGENT_OPS_REGISTRY=$s/reg5.md scaffold --name boss5 --runtime cron --floor 'unmeasured: x' --role chief 2>&1)
expect "a chief in a used ops folder with no heartbeat gets one, read by it" "[ \$? = 0 ] && grep -q '^| heartbeat |  | cron | .* | boss5 |' $s/reg5.md && [ -x $o5/runners/heartbeat.sh ] || { echo \"\$out\"; false; }"
expect "the schedules carry AGENT_OPS_REGISTRY, so the heartbeat reads the same registry" "grep -qF 'AGENT_OPS_REGISTRY=$s/reg5.md' $o5/schedules/heartbeat.cron && grep -qF 'AGENT_OPS_REGISTRY=$s/reg5.md' $o5/schedules/boss5.cron"
expect "a loop the registry already has writes nothing" "! AGENT_OPS_DIR=$s/ops6 AGENT_OPS_REGISTRY=$s/reg5.md scaffold --name boss5 --runtime cron --floor 'unmeasured: x' --repo $s/app4 >/dev/null 2>&1 && [ ! -e $s/ops6 ] && [ ! -e $s/app4/docs/loops/boss5.md ]"
expect "--retire refuses a loop it doesn't know" "! $kit/bin/new-loop --retire nope >/dev/null 2>&1"

if [ -f "$factory/fleet/fleet.py" ]; then
  expect "the registry passes the factory's fleet.py --check" "python3 $factory/fleet/fleet.py --check"
else
  echo "skip  fleet.py --check: no factory at $factory (set AGENT_OPS_FACTORY)"
fi
exit $fail
