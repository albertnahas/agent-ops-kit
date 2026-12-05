#!/usr/bin/env bash
# Checks bin/score: code criteria count, an uncalibrated judge is advisory, calibration makes it count, an unquoted fail is
# unknown, verdicts are cached, and a loop's binding collects its artifacts.
# Usage: tests/score.test.sh   Needs bash, jq and python3. Writes only to a temp folder; the judge is a stub.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d)
trap 'rm -rf "$AGENT_OPS_DIR"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
E=$AGENT_OPS_DIR/evals; mkdir -p $E/rubrics $E/loops $E/labels $AGENT_OPS_DIR/art

# The stub judge passes an artifact unless it holds BAD, and then quotes it; NOQUOTE makes it fail without a quote.
export SCORE_CLAUDE=$AGENT_OPS_DIR/judge CALLS=$AGENT_OPS_DIR/calls
cat > $SCORE_CLAUDE <<'EOF'
#!/bin/sh
in=$(cat); echo x >> "$CALLS"
line=$(printf '%s\n' "$in" | sed -n '/^<artifact>$/{n;p;q;}')
case $in in *SIGNEDOUT*) jq -cn '{result:"Failed to authenticate",is_error:true,total_cost_usd:0}'; exit 0;; *GARBLE*) echo 'not json'; exit 0;; *NOQUOTE*) v='{"verdict":"fail","evidence":"words not in it"}';; *SHORT*) v='{"verdict":"fail","evidence":"SH"}';;
  *ELIDE*) v='{"verdict":"fail","evidence":"\"ELIDE the start of it\" ... \"the end of it.\""}';; *MIXED*) v='{"verdict":"fail","evidence":"MIXED the start of it ... words not in it"}';;
  *BAD*) v=$(jq -cn --arg q "$line" '{verdict:"fail",evidence:$q}');; *) v='{"verdict":"pass","evidence":""}';; esac
jq -cn --arg r "$v" '{result:$r,total_cost_usd:0.01}'
EOF
chmod +x $SCORE_CLAUDE
cat > $E/rubrics/note.json <<'EOF'
{"bar": 80, "trust": {"each": 2}, "criteria": [
 {"id": "no-dash", "rule": "no em dash", "code": "! grep -q '—'"},
 {"id": "clear", "rule": "says one thing", "judge": "Does it say one thing?"}]}
EOF
A=$AGENT_OPS_DIR/art
echo "fine" > $A/good1; echo "also fine" > $A/good2; echo "BAD note" > $A/bad1; echo "dash — here" > $A/dash; echo "NOQUOTE" > $A/nq

out=$(bin/score --rubric note $A/good1 $A/bad1 $A/dash)
expect "a code fail counts, an uncalibrated judge fail is advisory" "grep -q '^fail  no-dash' <<<\"\$out\" && grep -q '^advisory  clear' <<<\"\$out\""
expect "Quality is the share of artifacts with no counted fail, against the bar" "grep -qx 'quality: 66.7 higher 80' <<<\"\$out\""
expect "quality.jsonl logs the score, its cost, the counted and the advisory fails" "tail -1 $AGENT_OPS_DIR/quality.jsonl | jq -e '.quality == 66.7 and .cost == 0.03 and .counted == [\"no-dash\"] and .failed == [\"no-dash\"] and .advisory == [\"clear\"]' >/dev/null"
calls=$(wc -l < $CALLS)
bin/score --rubric note $A/good1 $A/bad1 $A/dash >/dev/null
expect "a rerun reads cached verdicts and calls no judge" "[ \$(wc -l < $CALLS) = $calls ]"
expect "a fail the judge can't quote is unknown, not fail" "bin/score --rubric note $A/nq | grep -q '^unknown  clear'"

printf '%s\n' "{\"artifact\":\"$A/good1\",\"criterion\":\"clear\",\"label\":\"pass\"}" "{\"artifact\":\"$A/good2\",\"criterion\":\"clear\",\"label\":\"pass\"}" \
  "{\"artifact\":\"$A/bad1\",\"criterion\":\"clear\",\"label\":\"fail\"}" "{\"artifact\":\"$A/dash\",\"criterion\":\"clear\",\"label\":\"fail\"}" > $E/labels/note.jsonl
cal=$(bin/score --calibrate note)
expect "calibration reports TPR and TNR against the labels" "grep -q 'clear: TPR 1.0 on 2 passes, TNR 0.5 on 2 fails' <<<\"\$cal\""
expect "a judge under its TNR floor still doesn't count" "grep -qx 'counted: no-dash' <<<\"\$cal\""
echo "BAD again" > $A/bad2; sed -i.bak "s#$A/dash\",\"criterion\":\"clear#$A/bad2\",\"criterion\":\"clear#" $E/labels/note.jsonl
cal=$(bin/score --calibrate note)
expect "a judge that agrees with the labels counts" "grep -qx 'counted: clear, no-dash' <<<\"\$cal\""
expect "a counted judge fail fails the artifact" "bin/score --rubric note $A/bad1 | grep -q '^fail  clear'"
sed -i.bak 's/Does it say one thing?/Does it say exactly one thing?/' $E/rubrics/note.json
expect "editing a judge's question drops its calibration until it is calibrated again" "bin/score --rubric note $A/bad1 | grep -q '^advisory  clear'"

printf '{"rubric": "note", "collect": "ls good1 bad1", "cwd": "%s"}\n' "$A" > $E/loops/demo.json
expect "score <loop> grades what its binding collects and logs it under the loop" "bin/score demo | grep -q '^quality: ' && tail -1 $AGENT_OPS_DIR/quality.jsonl | jq -e '.loop == \"demo\" and .artifacts == 2' >/dev/null"
expect "a broken rubric exits 2" "echo '{\"criteria\":[{\"id\":\"x\"}]}' > $E/rubrics/broken.json; bin/score --rubric broken $A/good1 2>/dev/null; [ \$? = 2 ]"
expect "score never fails a run on a bad score" "bin/score --rubric note $A/bad1 $A/dash >/dev/null"
out=$(OPS_LOOP=demo bin/ops-check -- false)
expect "ops-check scores a loop with a binding and keeps its outcome" "grep -q '^quality: ' <<<\"\$out\" && tail -1 $AGENT_OPS_DIR/runs.jsonl | jq -e '.check == \"fail\"' >/dev/null"
expect "ops-check leaves a loop with no binding alone" "! OPS_LOOP=other bin/ops-check -- true | grep -q quality"
printf '{"rubric": "note", "collect": "true", "cwd": "%s"}\n' "$A" > $E/loops/idle.json
expect "a run that produced nothing logs no Quality" "n=\$(wc -l < $AGENT_OPS_DIR/quality.jsonl); bin/score idle | grep -q 'nothing to score' && [ \$(wc -l < $AGENT_OPS_DIR/quality.jsonl) = \$n ]"
cp $E/rubrics/note.json $E/rubrics/memo.json
printf '[{"rubric": "note", "collect": "ls good1", "cwd": "%s"}, {"rubric": "memo", "collect": "ls dash", "cwd": "%s"}]\n' "$A" "$A" > $E/loops/both.json
expect "a binding with two parts pools their artifacts into one Quality, criteria named by rubric" "bin/score both | grep -q '^fail  memo/no-dash' && tail -1 $AGENT_OPS_DIR/quality.jsonl | jq -e '.rubric == \"note+memo\" and .quality == 50 and .artifacts == 2 and .failed == [\"memo/no-dash\"]' >/dev/null"
printf '[{"rubric": "note", "collect": "true", "cwd": "%s"}, {"rubric": "memo", "collect": "ls dash", "cwd": "%s"}]\n' "$A" "$A" > $E/loops/half.json
expect "a part that made nothing this run keeps the others named by rubric" "bin/score half | grep -q '^fail  memo/no-dash'"
echo "SHORT but long enough to need a quote" > $A/short; echo "GARBLE" > $A/garble
expect "a fail quoting fewer than 12 characters is unknown" "bin/score --rubric note $A/short | grep -q '^unknown  clear.*unquoted'"
expect "a judge that answers no JSON is unknown, and a judge's unknown doesn't fail the artifact" "out=\$(bin/score --rubric note $A/garble); grep -q '^unknown  clear' <<<\"\$out\" && grep -qx 'quality: 100.0 higher 80' <<<\"\$out\" && tail -1 $AGENT_OPS_DIR/quality.jsonl | jq -e '.unknown == [\"clear\"]' >/dev/null"
echo "SIGNEDOUT" > $A/out
expect "a judge that can't run (signed out) exits 2 so the heartbeat alerts" "bin/score --rubric note $A/out 2>&1 | grep -q \"judge can't run: Failed to authenticate\"; bin/score --rubric note $A/out >/dev/null 2>&1; [ \$? = 2 ]"
echo "ELIDE the start of it, a middle, the end of it here" > $A/elide; echo "MIXED the start of it" > $A/mixed
expect "a fail that elides with ..., quotes each piece and ends on a stop is a real fail when every piece is in the artifact" "bin/score --rubric note $A/elide | grep -q '^advisory  clear'"
expect "an elided quote with a piece not in the artifact is unknown" "bin/score --rubric note $A/mixed | grep -q '^unknown  clear.*unquoted'"
echo '{"bar": 80, "criteria": [{"id": "broken", "rule": "r", "code": "exit 3"}]}' > $E/rubrics/broken2.json
expect "a code criterion that can't run fails the artifact" "bin/score --rubric broken2 $A/good1 | grep -qx 'quality: 0.0 higher 80'"
echo 'fine' > "$A/it's a file"
expect "an artifact path with spaces and quotes is graded" "bin/score --rubric note \"$A/it's a file\" | grep -qx 'quality: 100.0 higher 80'"
echo "BAD third" > $A/bad3
expect "past its cost limit a run judges nothing more and caches no unknown" "SCORE_MAX_COST=0 bin/score --rubric note $A/bad3 | grep -q 'not judged: past' && ! grep -q '\"artifact\": \"$A/bad3\".*not judged' $AGENT_OPS_DIR/scores.jsonl"
expect "switching the judge's model drops its calibration" "SCORE_JUDGE_MODEL=sonnet bin/score --rubric note $A/bad1 | grep -q '^advisory  clear'"
printf '{"rubric": "note", "collect": "exit 5", "cwd": "%s"}\n' "$A" > $E/loops/failing.json
expect "a collect that fails exits 2" "bin/score failing 2>/dev/null; [ \$? = 2 ]"
T=bin/score-text; printf '# Title\nDeadline: x\nReply via: https://a\nhello world — here\n[Albert: fill]\n' > $A/t.md
expect "score-text: head lines, forbid after a marker, skip, require, words and line length" "$T --head '^# ' --head '^Deadline' $A/t.md && ! $T --head '^Nope' $A/t.md >/dev/null && ! $T --after '^Reply via' --forbid '—' $A/t.md >/dev/null && $T --after '^Reply via' --skip '^\\[Albert' --forbid 'fill' $A/t.md && ! $T --require 'absent' $A/t.md >/dev/null && $T --words 1 30 $A/t.md && ! $T --words 50 60 $A/t.md >/dev/null && ! $T --max-line 5 $A/t.md >/dev/null"
out=$($T --forbid 'hello' --words 50 60 $A/t.md)
expect "score-text says why it fails" "grep -q 'has .hello.; [0-9]* words, not 50 to 60' <<<\"\$out\""
echo '{"max_cost": 0}' > $E/limits.json; echo "BAD fourth" > $A/bad4
expect "evals/limits.json sets the fleet's judge budget, and 0 turns judges off" "bin/score --rubric note $A/bad4 | grep -q 'not judged: past'"
expect "the environment overrides limits.json" "SCORE_MAX_COST=1 bin/score --rubric note $A/bad4 | grep -q '^advisory  clear'"
echo '{"max_cost": "abc"}' > $E/limits.json
expect "a limit that isn't a number exits 2, so the heartbeat alerts" "bin/score --rubric note $A/good1 2>&1 | grep -q 'max_cost must be a number'; bin/score --rubric note $A/good1 2>/dev/null; [ \$? = 2 ]"
echo '{"max_cost": "nan"}' > $E/limits.json
expect "a limit of nan exits 2 rather than lifting the cap" "bin/score --rubric note $A/good1 2>/dev/null; [ \$? = 2 ]"
echo '[1]' > $E/limits.json
expect "a limits file that isn't an object exits 2" "bin/score --rubric note $A/good1 2>/dev/null; [ \$? = 2 ]"
rm $E/limits.json
exit $fail
