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
case $in in *NOQUOTE*) v='{"verdict":"fail","evidence":"words not in it"}';; *BAD*) v='{"verdict":"fail","evidence":"BAD"}';; *) v='{"verdict":"pass","evidence":""}';; esac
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
exit $fail
