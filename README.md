# agent-ops-kit

The setup I use to run a live product on a night shift of Claude Code agents while I work my day job. They answer support tickets, fix the bugs behind them, open PRs, grade them and merge them. I see only what a revert can't undo.

On [OpenWhen](https://www.openwhen.cards), a product I built and run alone, 286 PRs have merged since July 2026 (as of 22 Nov). The loops opened 172 of them, 78 of which are daily reports. The rest came from Claude Code sessions I directed and a few dependency bots. No loop PR has been reverted. The one revert on main since July undid a pricing change I pushed myself.

Running more than one loop? [agent-ops-factory](https://github.com/albertnahas/agent-ops-factory) builds on this kit with a playbook, a loop planner and one dashboard for every loop.

## Your first loop in 15 minutes

One real loop, start to finish, on a Mac. The example is `readme-links`: each morning it checks the links in your repo's README and writes a report. It needs no API key or service beyond the Claude Code and `gh` logins you already have. On Linux, pass `--runtime cron`, then use the schedule command new-loop prints and the hard stop in the charter's Kill switch instead of the launchd ones. The paths below assume `AGENT_OPS_DIR` is unset, so it's `~/.agent-ops`.

1. **Prerequisites.** The tools listed under [Start a loop](#start-a-loop), plus `git` and a GitHub repo of yours with a README, and `gh auth login` done: the loop opens PRs, grades them and labels them with `gh`. Another host works for the reports, but nothing gets graded or merged there.
2. **Clone the kit** and run its tests:

   ```bash
   git clone https://github.com/albertnahas/agent-ops-kit && cd agent-ops-kit && KIT=$PWD
   tests/hooks.test.sh && tests/ops.test.sh && tests/new-loop.test.sh && tests/inbox.test.sh && tests/score.test.sh
   ```

3. **Scaffold the loop** from your repo. Set `AGENT_OPS_NOTIFY` first, any command that takes a subject and a body (`export AGENT_OPS_NOTIFY='/path/to/notify'`): new-loop writes it into the schedules, and without it alerts only reach a log. Start the caps low: this loop costs well under $1 a run, and you raise them from the hand run's cost (they default to $5 and 60 turns). The hard limits default to the ones in `skills/new-loop/questions.json`:

   ```bash
   cd /path/to/your-repo
   "$KIT/bin/new-loop" --name readme-links --runtime launchd --schedule '0 9 * * *' \
     --mission 'Keep every link in README.md working. Never change anything but README.md.' \
     --source 'the links in README.md on the default branch' \
     --floor 'unmeasured: no broken-link count yet' --budget 1 --turns 15
   ```

4. **What it wrote.** It won't overwrite any of these, and it prints its next steps:
   - `docs/loops/readme-links.md`: the charter, the agent's only instructions, with your words in its mission blocks.
   - `docs/orders/readme-links.md`: its Orders, empty for now, which change only by an Orders PR.
   - `~/.agent-ops/checks/readme-links.py`: the outcome check, plain Python with no model.
   - `~/.agent-ops/runners/readme-links.sh`: the runner. It checks the charter's `status:` line, runs Claude with the caps, then the check.
   - `~/.agent-ops/schedules/com.agent-ops.readme-links.plist`: the launchd schedule. It isn't installed yet.
   - A row in `~/.agent-ops/REGISTRY.md`, and copies of the grader, hooks, `bin/claude-run`, `bin/ops-check` (and the `bin/impact.jq` they share), `scripts/mission-guard`, `.claude/settings.json` and `docs/DECISIONS.md` if your repo lacks them.
   - The built-in heartbeat, because nothing has run from `~/.agent-ops` yet: a runner, a schedule file and a registry row. Step 8 covers it.
5. **The outcome check.** new-loop fills it from your Floor. With an unmeasured Floor it checks one thing: `docs/ops-reports/readme-links/<today>.md` is on a branch of origin with every report section. A measured Floor also takes `--measure` (see [the skill's step 2](skills/new-loop/SKILL.md#2-write-the-check-before-anything-else)). Dry run it:

   ```bash
   python3 ~/.agent-ops/checks/readme-links.py
   ```

   Before the first run it should fail with `no docs/ops-reports/readme-links/<today>.md on any branch of origin`. Anything else, like `can't fetch origin`, gets fixed now.
6. **Land and bless.** Merge the repo files it listed through a PR. If the repo has no grade labels yet, create them as in [By hand](#by-hand). Then `git pull` and run the `scripts/mission-guard bless ...` line it printed, yourself. Bless reads the charter from origin's default branch, so it fails until the merge lands.
7. **Run it once by hand**, which runs Claude through `bin/claude-run` and the check through `bin/ops-check`:

   ```bash
   ~/.agent-ops/runners/readme-links.sh
   cat ~/.agent-ops/logs/readme-links.log
   tail -2 ~/.agent-ops/runs.jsonl
   ```

   The first ledger line is the run, with its `exit`, `turns` and `cost`. The second is the ops-check line, `{"loop":"readme-links","date":"...","check":"pass","detail":"..."}`. That `check` is the verdict, not Claude's exit code. On a `fail`, `detail` says why.
8. **The heartbeat.** It's the one built-in that comes by default, and it has no model. It reads the ledger, alerts you through `AGENT_OPS_NOTIFY` on a failed check, a silent loop or a run over 3x its usual cost, and writes `~/.agent-ops/ALERTS.md`. With `AGENT_OPS_NOTIFY` unset it prints the alerts into `~/.agent-ops/logs/heartbeat.log` and counts them as sent. Run it by hand with `~/.agent-ops/runners/heartbeat.sh`. To remove it: `"$KIT/bin/new-loop" --retire heartbeat`, after any chief, since a chief runs it. Only an ops folder where nothing has run yet gets it, or one with no heartbeat that gets a chief, so an older setup keeps its own.

   **The chief of staff is opt-in.** `"$KIT/bin/new-loop" --chief`, run in a repo, installs one. It keeps one queue of the work no loop owns (`~/.agent-ops/QUEUE.md`), works through this morning's alerts, and sends you one message a day with only what needs you. Its queue cap, `queue_cap` in `~/.agent-ops/chief.json` (50 lines by default), is yours: over it, the chief closes the oldest lines agents filed, never one you wrote or own. The heartbeat still alerts you directly, so a broken chief can't hide a failure. Its runner runs the heartbeat before it starts, so it always works fresh alerts, whatever time either is scheduled. A loop of yours given `--role chief` gets the same heartbeat-first runner instead, and new-loop refuses a second chief either way. `"$KIT/bin/new-loop" --retire chief` removes it.
9. **Install the schedules** with the commands new-loop printed: the loop's, then the heartbeat's. With the default paths the loop's is:

   ```bash
   cp ~/.agent-ops/schedules/com.agent-ops.readme-links.plist ~/Library/LaunchAgents/ && launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.agent-ops.readme-links.plist
   ```

10. **Stop it.** To pause, set `status: paused` on the charter's status line and push to main, as its Kill switch says. The runner reads that line in your checkout before Claude starts. To stop it for good, run the hard stop from the charter's Kill switch:

    ```bash
    launchctl bootout gui/$(id -u)/com.agent-ops.readme-links; rm ~/Library/LaunchAgents/com.agent-ops.readme-links.plist
    ```

    `"$KIT/bin/new-loop" --retire readme-links` does that and also removes its files and registry row.

Then read every report and grade until you trust them, as [Start a loop](#start-a-loop) says.

## What's inside

**The night shift**

- **Front desk:** a support agent answers each ticket within minutes through one API that checks every reply on the server, or escalates it to you with a decision you make in one tap. `examples/support-agent/`
- **Mechanic:** "Fix it now" on an escalation wakes a fix agent. It opens a PR, and the person hears back only once the fix is live. `examples/support-agent/SUPPORT_FIX.md`
- **Inspector:** a fresh-context grader grades every PR A, B, C or X. It never saw the author's reasoning, only the merge policy, the PR body and the diff. `.claude/agents/pr-grader.md`
- **Chief of staff (opt-in):** one queue for the work no loop owns, and one message a day with only what needs you. Its runner runs the heartbeat first, so it works fresh alerts. `new-loop --chief`, `templates/builtins/`
- **Taster:** a check says a run did its job; a rubric says the work is good. `bin/score` grades what each run produced against binary criteria, code first and a calibrated judge second, and logs a Quality next to the Good. `bin/score`
- **Watchman:** every run is logged with its cost and judged by a free outcome check, not by Claude's exit code. A heartbeat alerts you on a failed, silent or costly loop, and a second watchman in the cloud alerts you if the heartbeat stops. `bin/`, `checks/`

**The rules they work by** (`docs/AGENT_LOOP.md`)

- **Blast radius:** A merges itself, B gets fixed then merged, C gets closed, X waits for you. X means a revert won't fully undo it: money, data-destroying migrations, auth, secrets, new dependencies, paid API spend, deleting user data, the policy itself. The charter also lists what isn't X. Without that list a careful grader escalates everything and the real escalations drown.
- **Proof videos:** every PR a user would see ships a phone-width Playwright video of the journey. Tests pass while artwork is hidden. A video doesn't.

## Start a loop

You need Claude Code v2.1.295 or later, `gh`, `jq` and `python3`. Install the plugin:

```
/plugin install agent-ops-kit --marketplace albertnahas/agent-ops-kit
```

Then, in the repo you want a loop on, run `/agent-ops-kit:new-loop`, or just ask Claude Code for a new loop. It asks what the loop should achieve, how you'll know it worked, the least it may deliver and where that number lives, when and where it runs, and which project it's for. Everything else starts from a default it tells you once, and you can change any of it in the charter later. [docs/RUNTIMES.md](docs/RUNTIMES.md) settles where: a cloud routine, launchd, cron or a desktop app task. Then `bin/new-loop` writes the loop the same way every time:

- the charter in `docs/loops/<name>.md`, with your words in its Mission (and the Floor and Source inside it), hard limits and kill switch, and its Orders in `docs/orders/<name>.md`;
- the outcome check in `$AGENT_OPS_DIR/checks/<name>.py`, written before the loop's first prompt: today's report landed, and the number in your Floor holds;
- a runner that exports `OPS_LOOP` with a budget and turn cap, and a schedule file it doesn't install;
- a row in `$AGENT_OPS_DIR/REGISTRY.md`, or wherever `AGENT_OPS_REGISTRY` points;
- whatever the charter relies on that the repo lacks: the grader, the hooks, `claude-run`, `ops-check` and `scripts/mission-guard`;
- on a fresh setup, the heartbeat. `new-loop --chief` adds the chief of staff.

To change a loop later, run `/agent-ops-kit:new-loop edit <loop>`. Each change goes the way it should: an Orders PR, a founder PR for anything in a mission block, the status line for a pause, `new-loop --reschedule` for a move, or `new-loop --retire` for retirement.

The skill dry runs the check, then leaves three steps to you: merge the PR, bless the charter at your own terminal, and say yes to the schedule. Read every report and every grade until you trust it, and put the day you'll decide that on your queue when you start.

Protect main if your plan allows it. The guard hook is a speed bump. Branch protection is the wall.

### By hand

The same thing without the plugin:

```bash
git clone https://github.com/albertnahas/agent-ops-kit && cd agent-ops-kit
```

```bash
tests/hooks.test.sh && tests/ops.test.sh && tests/new-loop.test.sh && tests/inbox.test.sh && tests/score.test.sh
```

Every line should say `ok`, or `skip` for the factory check when you don't have the factory. Then run `bin/new-loop --help` and follow what it prints, or copy the pieces yourself:

```bash
cp -R .claude bin checks docs scripts tests /path/to/your-repo/ && mv /path/to/your-repo/bin/mission-guard /path/to/your-repo/scripts/
```

```bash
cd /path/to/your-repo && for l in founder grade:A grade:B grade:C grade:X; do gh label create "$l"; done; gh repo edit --delete-branch-on-merge
```

1. Fill in every `<placeholder>` in `docs/AGENT_LOOP.md` and add your own X surfaces.
2. Run one loop by hand with `scripts/run.sh`, then `bin/heartbeat.py`. Read `logs/agent.log` and `~/.agent-ops/COSTS.md`.
3. Schedule both (`examples/crontab`), or make the loop a cloud scheduled task with `examples/cloud-task-prompt.md`. Add the cloud watcher from `examples/heartbeat-watch-prompt.md`.

The plugin's scripts are on your path, but the charter, the grader, the hooks and the checks belong in your repo. The grader stays a copy rather than a plugin agent because its Bash limit is a frontmatter hook, and Claude Code ignores frontmatter hooks on agents loaded from a plugin.

The support agent comes later. It needs a product with a ticket table and a deploy you trust.

## Files

| File | What it does |
|---|---|
| `docs/AGENT_LOOP.md` | The charter: mission, kill switch, data sources, KPIs, the graded merge policy, what each run does and the report format. The agent's only instruction set. |
| `.claude/agents/pr-grader.md` | The grader. A frontmatter hook limits its Bash to `gh pr view` and `gh pr diff`. |
| `.claude/hooks/guard-bash.sh` | Blocks force pushes and pushes to main, so the agent works through PRs. |
| `.claude/settings.json` | Wires the guard with `onFailure: block`, so a broken hook stops the call instead of letting it through. Adds deny rules. |
| `skills/human-voice/` | The style check every report and message a person reads goes through, with `check.py` for the loud tells. |
| `skills/new-loop/`, `bin/new-loop` | The `/new-loop` skill and the script it calls. `questions.json` holds the questions, which the skill, the script's flags and the fleet dashboard's form all read. The script fills the charter from `docs/AGENT_LOOP.md` and the check, runner and registry from `templates/new-loop/`, and exits if the charter template gains a placeholder it can't fill. |
| `skills/new-project/` | The `/new-project` skill: the ordered launch checklist for a new product, from the vision gate to the first bets memo. Each line says who does it and links to where it was done before. |
| `templates/builtins/` | The built-in loops: the heartbeat's runner, which new-loop writes on a fresh setup, and the chief of staff's charter, runner, outcome check, queue and done log, which `new-loop --chief` writes. Their default times are the `builtins` in `questions.json`. |
| `templates/listening-loop/` | The charter every new product's listening loop starts from: it reads each person's usage, counts patterns in people, and writes a weekly report (daily during a launch) of what they looked for, where they stopped and why anyone came back. It starts paused until the privacy policy says logs are read. |
| `docs/RUNTIMES.md` | Where a loop runs (cloud, Mac, app task or a plain script), what each runtime costs, and the rule that every one leaves a ledger line. |
| `scripts/run.sh` | Runs one loop with turn and budget caps, after checking the charter's pause line, and ends with the outcome check. |
| `bin/claude-run` | Drop-in for `claude -p`. Logs each run's exit, turns and cost to `$AGENT_OPS_DIR/runs.jsonl` (default `~/.agent-ops`). Asks every run for a `1%:` line in its final reply (never in a file it writes): the one thing that slowed it down and what would fix it, and logs it as `friction`. The loop only reports it; it never edits itself. It also asks for an `Impact:` line, `Impact: <users|money|shipped|internal|none> - <what changed outside the fleet>`, logged as `impact_tier` and `impact`; a missing line means unknown, not none. A failed run also logs its `reason`: `quota` (with `resets_at` when the limit message names a time), `overloaded`, `network` or `crash`, so a retry knows when to try again (the factory's `fleet/retry.py`). Hands each run the notes waiting in its inbox, `$AGENT_OPS_DIR/inboxes/<loop>/`, as data, deletes them once the run succeeds, and logs `inbox` (how many) and `waited_s` (how long the oldest waited). With `AGENT_OPS_READONLY` (colon-separated paths) the run is sandboxed on macOS so it can't write its own checks, runners or tools, and is told which paths are read-only; it refuses to run if it can't enforce that. Inbox notes reach the run in its user turn, never the system prompt. |
| `bin/claude-token` | The Claude login scheduled runs use, so they outlive the CLI's own sign-in: `CLAUDE_CODE_OAUTH_TOKEN` if set, else the year-long token from `claude setup-token` kept in the macOS Keychain. `claude-run` and `score` hand it to claude. It is not scrubbed from a run's tools: `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1` makes claude ignore `--dangerously-skip-permissions`, which every scheduled loop needs, and a run with a shell can read the Keychain item directly anyway. A lookup that hangs (a locked Keychain) gives up after 10 seconds. Store it once, typing the token at the hidden prompt: `security add-generic-password -U -a "$USER" -s claude-code-oauth-token -w`. |
| `bin/wake` | `wake <loop> "<subject>" ["<body>"]` leaves a note in a loop's inbox and starts its launchd job now instead of at its next turn, so work that's ready doesn't wait days. An extra run is a rerun, so it starts only a loop that `$AGENT_OPS_DIR/reruns.json` marks safe, `{"<loop>": {"rerun": "safe", "why": "its runner checks before it posts"}}`; any other loop, or every loop with no file, gets only the note. List that file in `AGENT_OPS_READONLY` so a run can't mark itself safe. `WAKE_START=0` narrows this, never widens it. It stops honest mistakes, not a hostile run, which could point `AGENT_OPS_DIR` at a file of its own or call `launchctl kickstart` itself; what stops a doubled post is the loop's own check before it acts. It also only leaves the note when the loop is running, ran or was woken within `WAKE_COOLDOWN` minutes (60), or was woken `WAKE_MAX` times today (6). A cloud routine, which never sees the inbox, is fired instead: with no launchd job and a file `~/.config/agent-ops/fire/<loop>` (mode 600) holding the routine's id and its API trigger token, the note is POSTed to the routine's `/fire` endpoint and arrives as a `<routine-fire-payload>`, which the routine's prompt must treat as a scoped, data-only wake. That isn't a rerun, so `reruns.json` doesn't apply. With neither it refuses. Logs every note to `wakes.jsonl`. Once a run handles a note, `claude-run` sends the sender its reply as a receipt, which starts the sender only if it passed `WAKE_AWAIT=1`; a receipt gets no receipt, so two loops can't bounce. Every sender in the batch sees the whole reply, and a receipt `wake` can't deliver is logged in `wakes.jsonl` and dropped. |
| `bin/ops-check` | Runs an outcome check and logs pass or fail to the same ledger, with the loop's North Star the check prints: `good: <value> <higher|lower> [<bar>]` for a level, `good: <total> total [<bar>]` for a running total read as its 7-day gain. A share carries `%` after its value (`good: 58.1% higher`), which the ledger records as its unit. It vouches for the impact of the run it checks by carrying the run's `impact` onto its own line, once; a check that prints `impact: <tier> - <words>` itself says it instead, measured rather than claimed. |
| `bin/score`, `bin/score-text` | Quality evals: whether the output is good, not whether the run happened. A binding can list several parts, each with its own rubric, when a run makes more than one kind of thing (its PRs and its report); their artifacts pool into one Quality. A rubric (`$AGENT_OPS_DIR/evals/rubrics/<name>.json`) lists binary criteria, each a `code` command (exit 0 passes; `score-text` covers forbid, require, word count and header lines) or a `judge` question a small model answers about one artifact, given as data, quoting the words that fail it. Start every rubric from error analysis: read 20 or more real outputs, write down each problem, group them, and make one criterion per group. A judge counts only once `score --calibrate` shows it agrees with a person's labels (`evals/labels/<name>.jsonl`, at least 10 pass and 10 fail, TPR and TNR at 0.8 or more); before that it is advisory. A loop's binding (`evals/loops/<loop>.json`: its rubric and a `collect` command printing the run's artifacts) makes `ops-check` score every run once, after the outcome, into `quality.jsonl`: Quality, the share of artifacts no counted criterion fails, against the rubric's `bar`. Verdicts are cached by artifact and criterion hash, so a rerun is free. A Haiku judge costs about $0.0025 a question; a run spends at most `SCORE_MAX_COST` ($0.50) and grades for at most `SCORE_MAX_SECS` (600), or the `max_cost` and `max_secs` in `evals/limits.json` (`{"max_cost": 0}` turns judges off fleet-wide), and past either a judge verdict is left unknown for the next run. A code criterion that can't run fails the artifact; a judge's unknown is left out and logged. List `evals/` in `AGENT_OPS_READONLY` so no loop can soften its own rubric. |
| `checks/report-landed.sh` | Example check: today's report landed, on main or its PR branch, with every section. Write one per loop; it's the only definition of "done" that doesn't trust the agent. |
| `bin/heartbeat.py` | Alerts through `$AGENT_OPS_NOTIFY` on a failed check, a silent loop, a run whose own work (its advisor's share left out) cost over 3x its usual or a charter's mission blocks changing, at most every 3 days per alert. Writes `COSTS.md`, and `ALERTS.md` with every alert raised now for the chief of staff. With a registry, a loop that has no row is retired and never alerts, unless it runs again. One runs at a time, so a chief's runner can run it beside the scheduled one. Your own checks go in `$AGENT_OPS_DIR/heartbeat.d/` as executables that read the alerts as JSON and print them back, adding, replacing or dropping; the notifier gets the due alerts by key on stdin, so it can route each one. |
| `bin/mission-guard` | Guards the text inside each charter's `mission` markers. `bless` records it from the default branch; `check` (run by the heartbeat) alerts with a diff when it changes; `pr` makes a PR that changes it, the guard, the grader, hooks or CI workflows X; `orders` checks an Orders-only PR. `author <n>` exits 1 unless the PR's author can push to the repo, so the sweep makes a stranger's PR X before anything reads it. Product repos keep a copy at `scripts/mission-guard`, and `examples/mission-guard.yml` runs it as a required check. |
| `scripts/night-summary.sh` | What merged, closed and escalated overnight, plus any reverts. |
| `scripts/loop-stats.sh` | Your track record as JSON: commits and merged PRs per month, reverts, escalations. Publish it. |
| `tests/` | Feeds known commands to both hooks, and fixture ledgers to `ops-check` and the heartbeat. `inbox.test.sh` covers inbox delivery, receipts and `wake`. `new-loop.test.sh` scaffolds loops in a sandbox and fails unless they bless, pass their own check and pass the factory's `fleet.py --check`. |
| `examples/` | A crontab, cloud task prompts for the loop and the cloud watcher, a GitHub Actions workflow that grades in CI, one that runs the mission guard as a required check, and the support agent, plus `experiments.json`, the fleet's default experiment settings, which a product copies to `docs/` when it gets a strategy loop (keys in the factory playbook, Bets). |

## Limits, honestly

- The grader is the same model as the author. Its only independence is that it never saw the author's context. That's worth a lot, and it isn't a second opinion from a different mind.
- "Verified" for UI means the author rendered the page and attached a screenshot and console output. That evidence still comes from the author, and it's the weakest link.
- This has run on one product with one human. If you run it on a team, I'd like to hear what breaks.

MIT licensed. By [Albert Nahas](https://github.com/albertnahas).
