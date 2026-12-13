# The last `Impact: <tier> - <words>` line of some lines, outside code fences, as {impact_tier, impact} ({} when there is none):
# what a run changed outside the fleet. A list item, heading, bold or backticks around it are fine; the tier (users, money,
# shipped, internal or none) must stand alone, so users-facing is no tier; none with no words is nothing changed. Read by
# claude-run (a run's final reply) and ops-check (a check's own output), so both parse it the same way.
def impact: reduce .[] as $l ({}; if $l | test("^\\s*```") then .f = (.f | not) elif .f then . else
  (($l | capture("^[\\s*>#`-]*impact:[\\s*`]*(?<t>users|money|shipped|internal|none)(?=$|[\\s*:,—–`]|-(\\s|$))[\\s*:,—–`-]*(?<w>.*?)[\\s*`]*$"; "i")) // null) as $c | if $c then .m = $c else . end end) | .m
  | if . == null then {} else {impact_tier: (.t | ascii_downcase), impact: (if .w == "" and (.t | ascii_downcase) == "none" then "nothing changed outside the fleet" else .w[:200] end)} | select(.impact != "") // {} end;
