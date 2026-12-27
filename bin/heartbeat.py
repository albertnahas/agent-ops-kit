#!/usr/bin/env python3
"""The night watchman. No LLM, so little can break. Run it daily from cron or launchd.

Reads $AGENT_OPS_DIR/runs.jsonl (written by claude-run and ops-check) and alerts when a loop:
- failed its last outcome check (or, with no check, its last Claude run crashed: not success, a non-zero exit, or is_error)
- went silent: no run for twice its usual gap
- cost over 3x its usual on the last run, and more than any of the 14 before it. Usual is the median of those 14, and the
  advisor's share is left out of both: it is called on some runs and not others, so it says nothing about the loop's own work.
  A model every one of those runs used is the loop's own, advisor or not
Runs logged as adhoc (claude-run or ops-check with no loop name) are no loop: they count in COSTS.md and never alert.
With a registry ($AGENT_OPS_REGISTRY, default $AGENT_OPS_DIR/REGISTRY.md), a loop with no row in its Registry or Services
table is retired: it never alerts, unless it ran after the registry's last edit, which is an unregistered alert.
One heartbeat runs at a time (it locks $AGENT_OPS_DIR/alerts.json), so one a chief runs beside a scheduled one can't double-send.
Also runs bin/mission-guard check and alerts when a blessed charter's marked blocks drifted.
Writes COSTS.md and ALERTS.md (every alert raised now, for the chief of staff, whose runner runs the heartbeat first), sends each alert at most every 3 days through $AGENT_OPS_NOTIFY (a command
called with a subject and a body; unset, it prints them), then logs its own line: pass, or fail
when the notifier failed. If $AGENT_OPS_DIR is itself a git repo with a remote, it commits
runs.jsonl, COSTS.md, ALERTS.md and what hooks name, nothing else, and pushes (runs.jsonl merges as a union, so two writers
never conflict), so a second watchman in the cloud can check that line is fresh
(examples/heartbeat-watch-prompt.md); a failed sync logs a fail line and leaves local edits as they were.
The sync holds .git/ops-git.lock (flock), waiting up to 3 minutes for whoever has it.
A ledger line that isn't a run (no loop name, a date that isn't one or is in the future, bytes that aren't
UTF-8) is skipped with an alert, never a crash.

Hooks: each executable in $AGENT_OPS_DIR/heartbeat.d runs in name order after the built-in checks, with
{"alerts": {key: message}, "runs": [...]} on stdin, and prints {"alerts": {...}, "commit": [paths]}: the alerts
from here on (so a hook can add, replace or drop them) and any files it wrote that the sync should commit. A hook
that fails or prints anything else leaves the alerts as they were and adds one of its own. The notifier also gets
the due alerts as JSON on stdin, so a router can send each to its own place by key."""
import datetime as dt, fcntl, json, os, re, shlex, subprocess, time
from pathlib import Path

OPS = Path(os.environ.get("AGENT_OPS_DIR", Path.home() / ".agent-ops"))
LEDGER = OPS / "runs.jsonl"
OPS.mkdir(parents=True, exist_ok=True)
now = dt.datetime.now()
alerts = {}
run_lock = (OPS / "alerts.json").open("a")  # one run at a time on its own state, so two never send the same alerts
for _ in range(600):
    try: fcntl.flock(run_lock, fcntl.LOCK_EX | fcntl.LOCK_NB); break
    except BlockingIOError: time.sleep(1)
else: alerts["heartbeat-lock"] = "Another heartbeat has held its lock for 10 minutes, so this one ran beside it. The other may be stuck: look at its process."

def when(date):
    """A ledger date as local time without a zone, so writers with and without offsets compare; None if it isn't one.
    Z, ±HHMM and any fraction are rewritten first: Python 3.9, the macOS system python, reads only ±HH:MM and 3 or 6 digits."""
    try:
        date = re.sub(r"Z$|([+-]\d\d):?(\d\d)$", lambda m: f"{m[1]}:{m[2]}" if m[1] else "+00:00", date)
        t = dt.datetime.fromisoformat(re.sub(r"\.(\d+)", lambda m: "." + m[1][:6].ljust(6, "0"), date))
    except (TypeError, ValueError): return None
    return t.astimezone().replace(tzinfo=None) if t.tzinfo else t

runs = []
text = LEDGER.read_bytes().decode(errors="replace").replace("\0", "") if LEDGER.exists() else ""
for n, line in enumerate(text.splitlines(), 1):
    if not line.strip():
        continue
    try: r = json.loads(line)
    except ValueError: r = None
    t = isinstance(r, dict) and when(r.get("date"))
    if not (t and isinstance(r.get("loop"), str) and r["loop"] and t <= now + dt.timedelta(minutes=5)):
        alerts[f"ledger:{n}"] = f"runs.jsonl line {n} isn't a run (a loop, and a date that isn't in the future), so it was skipped: {line[:100]}"
        continue
    if not isinstance(r.get("cost"), (int, float)): r.pop("cost", None)
    runs.append({**r, "at": t})
runs.sort(key=lambda r: r["at"])  # the latest run is the last one, whatever order the lines were appended in
by_loop = {}
for r in runs:
    if r["loop"] != "heartbeat":
        by_loop.setdefault(r["loop"], []).append(r)
median = lambda xs: sorted(xs)[len(xs) // 2]

def advisor():
    """The advisorModel in Claude Code's user settings, an alias or a model id, or None. $AGENT_OPS_ADVISOR overrides it."""
    if "AGENT_OPS_ADVISOR" in os.environ: return os.environ["AGENT_OPS_ADVISOR"] or None
    try: name = json.loads((Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "settings.json").read_text()).get("advisorModel")
    except (OSError, ValueError, AttributeError): return None
    return name if isinstance(name, str) else None

ADVISOR = advisor()
def own_costs(runs):
    """Each run's cost without its advisor's share. A loop's main model is in every run and an advisor only in some, so when
    every run that logged its models used the advisor's, that model is the loop's own and nothing is left out.
    A loop that runs on the advisor's model is misread for up to 15 runs after one of its runs used another."""
    shares = [{m: v for m, v in ms.items() if ADVISOR and ADVISOR in m} if isinstance(ms := r.get("models"), dict) else None for r in runs]
    if all(s for s in shares if s is not None): return [r["cost"] for r in runs]
    return [r["cost"] - sum(v for v in (s or {}).values() if type(v) in (int, float) and 0 <= v <= r["cost"]) for r, s in zip(runs, shares)]

crashed = lambda r: r.get("subtype") != "success" or bool(r.get("exit") or r.get("is_error"))  # a crash can still say success

def registered(path):
    """The names in the registry's Registry and Services tables, plain and ignoring case, or None when there's no
    registry, or it can't be read (with an alert, so every loop keeps alerting)."""
    if not path.is_file(): return None
    try: text = path.read_text(errors="replace")
    except OSError as e:
        alerts["registry"] = f"The heartbeat can't read the registry, so it treats every loop as registered: {e}"
        return None
    names, table, seen = set(), False, False
    for line in text.splitlines():
        if line.startswith("## "): table = line[3:].strip() in ("Registry", "Services"); seen |= table
        elif table and line.startswith("|") and not re.match(r"\|\s*(Loop|Service)\s*\||\|\s*:?-", line, re.I):
            names.add(line.split("|")[1].strip(" `*").lower())
    if not seen:
        alerts["registry"] = f"{path.name} has no ## Registry or ## Services table, so the heartbeat treats every loop as registered."
        return None
    return names

REGISTRY = Path(os.environ.get("AGENT_OPS_REGISTRY", OPS / "REGISTRY.md")).expanduser()
known = registered(REGISTRY)
for loop, rs in by_loop.items():
    if loop == "adhoc": continue
    if known is not None and loop.lower() not in known:  # retired, or never registered: only a run after the registry's last edit is news
        if rs[-1]["at"].timestamp() > REGISTRY.stat().st_mtime:
            alerts[f"unregistered:{loop}"] = f"{loop} ran at {rs[-1]['at']:%d %b %H:%M} but has no row in {REGISTRY.name}: add one, or stop it."
        continue
    checks = [r for r in rs if "check" in r]
    claude = [r for r in rs if "check" not in r]
    if checks and checks[-1]["check"] != "pass":
        alerts[f"check:{loop}"] = f"{loop}: outcome check failed: {checks[-1].get('detail')}"
    elif not checks and crashed(claude[-1]):
        last = claude[-1]
        alerts[f"run:{loop}"] = f"{loop}: last run ended as {last.get('subtype')} (exit {last.get('exit')})."
    times = [r["at"] for r in (checks or claude)]
    gaps = [g for g in ((b - a).total_seconds() for a, b in zip(times, times[1:])) if g >= 60]  # repeats aren't a schedule
    if len(gaps) >= 3 and (now - times[-1]).total_seconds() > 2 * median(gaps):
        alerts[f"silent:{loop}"] = f"{loop} hasn't run since {times[-1]:%d %b %H:%M}; it usually runs every {median(gaps) / 3600:.0f}h."
    *costs, last = own_costs([r for r in claude if r.get("cost")][-15:]) or [0]
    if len(costs) >= 5 and claude[-1].get("cost") and last > max(3 * median(costs), *costs):
        whole = claude[-1]["cost"]
        alerts[f"cost:{loop}"] = f"{loop}: last run cost ${last:.2f}{f' without its advisor (${whole:.2f} with it)' if last < whole else ''}, over 3x its usual ${median(costs):.2f}."

guard = subprocess.run([str(Path(__file__).with_name("mission-guard")), "check"], capture_output=True, text=True)
for item in re.split(r"\n(?=\S)", guard.stdout.strip()):
    kind, _, rest = item.partition(": ")
    if kind == "drift":
        alerts[f"mission:{rest.split(':', 1)[0]}"] = "A charter's mission blocks changed without your bless. Revert it, or bless it if it was you:\n" + rest
    elif kind == "unreadable":
        alerts[f"mission-unreadable:{rest.split(':', 1)[0]}"] = "mission-guard couldn't read a charter, so it isn't guarded right now: " + rest
if guard.returncode and not re.search(r"^(drift|unreadable): ", guard.stdout, re.M):
    alerts["mission-guard"] = "mission-guard failed, so no charter is guarded right now: " + (guard.stderr or guard.stdout).strip()[-400:]

def hook(path):
    """A hook's alerts and files to commit, or None and why it failed."""
    context = json.dumps({"alerts": alerts, "runs": [{**r, "at": f"{r['at']:%FT%T}"} for r in runs]})
    try: out = subprocess.run([str(path)], input=context, capture_output=True, text=True, errors="replace", timeout=900, env={**os.environ, "AGENT_OPS_DIR": str(OPS)})
    except (OSError, subprocess.TimeoutExpired) as e: return None, str(e)[:300]
    try:
        res = json.loads(out.stdout); files = res.get("commit", [])
        if not out.returncode and all(isinstance(k, str) and isinstance(v, str) for k, v in res["alerts"].items()) and isinstance(files, list) and all(isinstance(f, str) for f in files):
            return (res["alerts"], files), None
    except (ValueError, TypeError, KeyError, AttributeError): pass
    return None, f"exited {out.returncode}: {(out.stderr or out.stdout).strip()[-300:]}"

commit = [LEDGER.name, "COSTS.md"]
for path in sorted(p for p in (OPS / "heartbeat.d").glob("*") if p.is_file() and os.access(p, os.X_OK)):
    res, why = hook(path)
    if res: alerts, commit = res[0], commit + res[1]
    else: alerts[f"hook:{path.name}"] = f"The heartbeat hook {path.name} failed, so its checks didn't run: {why}"
commit.append("ALERTS.md")

since = lambda days: now - dt.timedelta(days=days)
cost = lambda rs, days: sum(r.get("cost") or 0 for r in rs if "check" not in r and r["at"] >= since(days))
failed = lambda r: r.get("check") == "fail" or ("check" not in r and crashed(r))
rows = ["| loop | runs 7d | failed 7d | denied calls 7d | cost 7d | cost 30d | last run |", "|---|---|---|---|---|---|---|"]
for loop, rs in sorted(by_loop.items(), key=lambda kv: -cost(kv[1], 30)):
    week = [r for r in rs if r["at"] >= since(7)]
    rows.append(f"| {loop} | {sum('check' not in r for r in week)} | {sum(map(failed, week))} | {sum(r.get('denials') or 0 for r in week)} | ${cost(rs, 7):.2f} | ${cost(rs, 30):.2f} | {rs[-1]['at']:%Y-%m-%dT%H:%M} |")
(OPS / "COSTS.md").write_text(f"# Loop runs and cost\n\nUpdated {now:%Y-%m-%d %H:%M} by heartbeat.py. Cost is Claude's API-equivalent estimate; paid APIs a loop calls are not in it.\n\n" + "\n".join(rows) + "\n")
(OPS / "ALERTS.md").write_text(f"# Heartbeat alerts\n\nUpdated {now:%Y-%m-%d %H:%M} by heartbeat.py: every alert raised now, sent or held.\n" +
                               "".join(f"\n## {k}\n\n" + "".join(f"> {l}".rstrip() + "\n" for l in v.splitlines()) for k, v in alerts.items()))  # quoted, so a diff line is never a heading

state_file = OPS / "alerts.json"
state = json.loads(state_file.read_text().strip() or "{}")  # the lock made it, empty
due = {k: v for k, v in alerts.items() if k not in state or now - dt.datetime.fromisoformat(state[k]) > dt.timedelta(days=3)}
undelivered = None
if due:
    subject, body = f"{len(due)} loop alert(s)", "\n\n".join(due.values())
    notify = os.environ.get("AGENT_OPS_NOTIFY")
    try:
        sent = subprocess.run([*shlex.split(notify), subject, body] if notify else ["printf", "%s\n\n%s\n", subject, body], input=json.dumps(due), stderr=subprocess.PIPE, text=True, timeout=300)
        undelivered = sent.returncode and f"the notifier exited {sent.returncode}: {sent.stderr.strip()[-200:]}"
    except (OSError, ValueError, subprocess.TimeoutExpired) as e:  # a notifier that won't start or finish, or AGENT_OPS_NOTIFY that won't parse
        undelivered = f"the notifier didn't start or finish: {e}"
    if not undelivered:
        state.update({k: now.isoformat() for k in due})
state_file.write_text(json.dumps({k: v for k, v in state.items() if k in alerts}))  # resolved alerts can fire again

def log(check, detail):
    lead = "\n" if LEDGER.exists() and not LEDGER.read_bytes().endswith(b"\n") and LEDGER.stat().st_size else ""
    with LEDGER.open("a") as f:
        f.write(lead + json.dumps({"loop": "heartbeat", "date": now.isoformat(timespec="seconds"), "check": check, "detail": detail}) + "\n")

log("fail" if undelivered else "pass", f"{len(alerts)} alert(s)" + (f", none delivered: {undelivered}" if undelivered else ""))
git = lambda *a: subprocess.run(["git", *a], cwd=OPS, capture_output=True, text=True)
if git("rev-parse", "--show-toplevel").stdout.strip() == str(OPS.resolve()) and git("remote").stdout.strip():  # never a parent repo
    attrs = OPS / git("rev-parse", "--git-path", "info/attributes").stdout.strip()  # read during a rebase too, unlike .gitattributes
    if "runs.jsonl merge=union" not in (attrs.read_text() if attrs.exists() else ""):
        attrs.parent.mkdir(exist_ok=True)
        with attrs.open("a") as f: f.write("runs.jsonl merge=union\n")
    lock = (OPS / git("rev-parse", "--git-path", "ops-git.lock").stdout.strip()).open("a")  # the lock any other script syncing this repo takes
    for _ in range(180):
        try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB); break
        except BlockingIOError: time.sleep(1)
    git("add", "--", *[c for c in commit if (OPS / c).exists()])  # a missing path would stage nothing
    git("commit", "-qm", f"heartbeat {now:%F}")  # only these: other edits stay local
    up = git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}").stdout.strip().partition("/")
    head, sync = git("rev-parse", "HEAD").stdout.strip(), git("fetch", "-q", *(up[::2] if up[2] else ()))
    if not sync.returncode:  # rebase onto the tracking ref, not FETCH_HEAD, which a fetch running beside this one can fill with every branch
        sync = git("rebase", "-q", "--autostash", "/".join(up[::2]) if up[2] else "@{u}")
    clash = not sync.returncode and git("ls-files", "-u").stdout  # the pull went through, but local edits clash with it
    if clash: git("reset", "-q", "--hard", head); git("stash", "pop", "-q")  # so put the tree back as it was
    elif sync.returncode: git("rebase", "--abort")
    else: sync = git("push", "-q")
    if clash: log("fail", "the ops repo didn't sync: local edits clash with the remote, so they were left as they were")
    elif sync.returncode: log("fail", "the ops repo didn't sync: " + next((l for l in sync.stderr.splitlines() if l.startswith(("fatal:", "error:"))), sync.stderr.strip()[-200:])[:200])
print(json.dumps({"alerts": list(alerts), "sent": [] if undelivered else list(due)}))
