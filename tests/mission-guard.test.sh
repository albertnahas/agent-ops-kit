#!/usr/bin/env bash
# Checks bin/mission-guard on the Floor line, the one mission line a loop's parent may change: pr passes a strict
# raise of its number and makes every other Floor or mission change X, and check advances the recorded high-water
# Floor on a raise and reports drift on anything below it. Also checks ops-check records a share's unit.
# Usage: tests/mission-guard.test.sh   Needs bash, git, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
kit=$PWD s=$(mktemp -d) && trap 'rm -rf "$s"' EXIT
export AGENT_OPS_DIR=$s/ops GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
tty() { python3 -c 'import os, subprocess, sys; m, s = os.openpty(); os.write(m, (sys.argv[1] + "\n").encode()); sys.exit(subprocess.call(sys.argv[2:], stdin=s))' "$@"; }
guard() { "$kit/bin/mission-guard" "$@"; }

git init -q --bare "$s/origin.git" && git -C "$s/origin.git" symbolic-ref HEAD refs/heads/main
git clone -q "$s/origin.git" "$s/app" 2>/dev/null && cd "$s/app" && git checkout -q -b main
c=charter.md
charter() { printf '# Loop\n\n<!-- mission -->\nShip things.\n\n- **Floor:** %s\n- **Source:** GitHub\n<!-- /mission -->\n' "$1" > $c; }
land() { git add -A && git commit -qm "$1" && git push -q origin HEAD; }
charter "at least 1 signup a week (baseline 1, 2026-11)" && land init

# pr: on a branch, one Floor edit each
pr() { git checkout -q main && git checkout -q -B edit && sed -i.bak "s/^- \*\*Floor:\*\*.*/$1/" $c && rm $c.bak && git commit -qam edit; guard pr; }
expect "a Floor raise passes pr" "o=\$(pr '- **Floor:** at least 2 signup a week (baseline 1, 2026-11)'); [ \$? = 0 ] && grep -q 'raises its Floor' <<<\"\$o\""
for edit in "lowered|at least 0 signup a week (baseline 1, 2026-11)" \
            "restated as a share|at least 40% of signups" \
            "flipped|at most 2 signup a week (baseline 1, 2026-11)" \
            "made unmeasured|unmeasured: no signup data" \
            "reworded|at least 2 signups a fortnight (baseline 1, 2026-11)"; do
  expect "a Floor ${edit%%|*} is X" "o=\$(pr '- **Floor:** ${edit#*|}'); [ \$? = 1 ] && grep -q 'lowers or restates its Floor. Grade X.' <<<\"\$o\""
done
git checkout -q main && git checkout -q -B edit && sed -i.bak '/Floor:/d' $c && rm $c.bak && git commit -qam edit
expect "a removed Floor is X" "! guard pr >/dev/null"
git checkout -q main && git checkout -q -B edit && sed -i.bak 's/Ship things./Ship anything./; s/at least 1 /at least 2 /' $c && rm $c.bak && git commit -qam edit
expect "other mission text beside a raise is still X" "o=\$(guard pr); [ \$? = 1 ] && grep -q 'changes its mission blocks. Grade X.' <<<\"\$o\""
git checkout -q main && git checkout -q -B edit && sed -i.bak 's/^- \*\*Source/- **Floor:** at least 5 signups\n&/' $c && rm $c.bak && git commit -qam edit
expect "a second Floor line is X" "! guard pr >/dev/null"
git checkout -q main

# two Floor lines, a number and a process: each pair unchanged or raised, at least one raised
pair() { git checkout -q main && git checkout -q -B edit && printf '# Two\n\n<!-- mission -->\n- **Floor:** %s\n- **Floor:** %s\n<!-- /mission -->\n' "$1" "$2" > two.md && git add two.md && git commit -qm edit; guard pr; }
pair "At least 5 replies a week" "every run's plan entry carries its reason" >/dev/null; git checkout -q main && git merge -q edit && git push -q origin main
expect "raising the numeric of two Floor lines passes, in any case" "o=\$(pair 'At least 6 replies a week' \"every run's plan entry carries its reason\"); [ \$? = 0 ] && grep -q 'raises its Floor' <<<\"\$o\""
expect "changing the process Floor beside a raise is X" "! pair 'At least 6 replies a week' \"every run's plan entry carries a reason\" >/dev/null"
expect "removing one of two Floor lines is X" "git checkout -q main && git checkout -q -B edit && sed -i.bak '/every run/d' two.md && rm two.md.bak && git commit -qam edit && ! guard pr >/dev/null"
git checkout -q main

# check: old records carry no floor field, and the high-water mark only moves up
tty "$c" "$kit/bin/mission-guard" bless $c >/dev/null
store=$AGENT_OPS_DIR/missions.json
expect "a record without a floor field compares clean" "jq -e '.[] | has(\"floor\") | not' $store >/dev/null && guard check >/dev/null"
charter "at least 3 signup a week (baseline 1, 2026-11)" && land raise
expect "check advances the stored Floor on a raise" "o=\$(guard check); [ \$? = 0 ] && grep -q '^raised: ' <<<\"\$o\" && jq -e '.[] | select(.rel == \"charter.md\") | .floor == \"- **Floor:** at least 3 signup a week (baseline 1, 2026-11)\"' $store >/dev/null"
charter "at least 2 signup a week (baseline 1, 2026-11)" && land lower
expect "check reports drift below the high-water mark" "o=\$(guard check); [ \$? = 1 ] && grep -q 'its Floor loosened or was restated since' <<<\"\$o\""
charter "at least 1 signup a week (baseline 1, 2026-11)" && land back
expect "check reports drift back at the blessed Floor after a raise" "! guard check >/dev/null"
expect "a drifted Floor leaves the high-water mark where it was" "jq -e '.[] | select(.rel == \"charter.md\") | .floor | contains(\"at least 3 \")' $store >/dev/null"
tty "two.md" "$kit/bin/mission-guard" bless two.md >/dev/null
printf '# Two\n\n<!-- mission -->\n- **Floor:** At least 7 replies a week\n- **Floor:** every run\x27s plan entry carries its reason\n<!-- /mission -->\n' > two.md && land two
expect "check advances the high-water mark of two Floor lines" "guard check >/dev/null; jq -e '.[] | select(.rel == \"two.md\") | .floor | contains(\"At least 7\")' $store >/dev/null"

cd "$kit"
bin/ops-check -l share -- echo good: 58.1% higher >/dev/null
expect "ops-check records a share's value and unit %" "grep '\"loop\":\"share\"' $AGENT_OPS_DIR/runs.jsonl | jq -e '.value == 58.1 and .unit == \"%\"' >/dev/null"
expect "a count has no unit" "bin/ops-check -l count -- echo good: 7 higher | jq -e 'has(\"unit\") | not' >/dev/null"
exit $fail
