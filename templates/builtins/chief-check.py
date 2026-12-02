#!/usr/bin/env python3
"""Outcome check for the chief of staff, a built-in loop written by new-loop. No model, free. Its Floor: at most 30
open queue lines, each with seven fields and a real due date, no chief item due today or earlier left unworked, and
no brief left unsent. Its North Star: items finished in the last 28 days, not counting moot, merged or dropped ones.
Run it through ops-check: ops-check -l chief -- python3 <this file>"""
import datetime as dt, re, sys
from pathlib import Path

OPS = Path({{ops}})
today = dt.date.today()
fails = []
queue = OPS / "QUEUE.md"
lines = queue.read_text().splitlines()[2:] if queue.exists() else []
if not queue.exists():
    fails.append("no QUEUE.md")
items = [(n, [f.strip() for f in l.split("|")]) for n, l in enumerate(lines, 3) if l.strip()]
if len(items) > 30:
    fails.append(f"{len(items)} open lines, the Floor is 30")
for n, f in items:
    try:
        due = len(f) == 7 and all(f) and dt.date.fromisoformat(f[0])
    except ValueError:
        due = None
    if not due:
        fails.append(f"line {n}: needs seven fields and a due date")
    elif f[3] == "chief" and due <= today:
        fails.append(f"line {n}: chief item due {f[0]} not worked")
if (OPS / "BRIEF.md").exists():
    fails.append("BRIEF.md wasn't sent")
print("; ".join(fails) or f"queue valid, {len(items)} open lines")

done = OPS / "DONE.md"
since = (today - dt.timedelta(days=28)).isoformat()
rows = [l.split("|", 3) for l in (done.read_text().splitlines() if done.exists() else [])]
print(f"good: {sum(len(f) == 4 and since < f[0].strip() <= today.isoformat() and not re.match(r'moot|merged|dropped', f[3].strip(), re.I) for f in rows)} higher")
sys.exit(bool(fails))
