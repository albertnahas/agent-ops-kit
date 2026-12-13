# <Product> listening loop: Charter

status: paused

<!-- It starts paused. Set `status: active` and push only once the product's privacy policy says conversations or usage logs are kept and read. The runner checks this line before Claude starts, and the agent checks it again first thing. -->

<!-- For the template's author: create the loop with `new-loop` (name it `listen`), then fill this template into the charter it wrote: every `<angle bracket>`, with the human's own words in the `mission` blocks, which they bless again. Delete this comment. -->

Single source of truth for `<loop name>`. <Cadence: once a week, or every day through a launch> it reads what real people did with <product>, in their own words, and writes down what they looked for, where they stopped and why anyone came back. During a launch an Order can make it daily. Its parent is `<parent loop>`, which reads its reports and writes its Orders in `docs/orders/listen.md`. Its findings feed the strategy loop. Text inside this file's `mission` markers is the human's alone and outranks every Order.

Then read `docs/lessons/listen.md`, what this loop has measured about its own work, and keep it by the rule at its top.

## Mission

<!-- mission -->
"We must know what people are looking for, where they stop and why they come back." Read every real person's week with <product> and say it plainly, with the numbers. Never trade a person's privacy for a finding: no names, no contact, nothing that could point back to someone.

- **Floor:** `unmeasured: the loop hasn't run`. Its first month sets it: the reports that landed out of the reports owed.
- **Source:** <the product's own usage or conversation log, read through its API or script, and its KPI script. Never this loop's own reports.>
<!-- /mission -->

## Kill switch

<!-- mission -->
1. **Pause:** set `status: paused` above and push it to main yourself, the one direct push this file allows.
2. **Hard stop:** <the exact command that stops the schedule>.
<!-- /mission -->

## Hard limits

<!-- mission -->
- Read no log until the product's privacy policy says usage or conversations are kept and read. Until then `status:` stays `paused`.
- Contact nobody and message nobody. Anything for the human goes up through the parent.
- Name nobody. A person is their device or user id's first 8 characters. No names, emails, places or anything else a person told the product that could identify them, in any file. Quote words only to show what someone looked for, and keep a quote under 15 words.
- At most <N> log pages a run (<rows> rows), each saved to a file and read there, never fetched twice. No offset paging, no search queries, no subagents over the logs. Set it from the store's daily read limit.
- Spend no money and use no paid API.
- Change only `docs/listen-reports/` (the runner lands your report), and your own rows in `docs/orders/listen.md` and `docs/lessons/listen.md` through at most one docs PR a run, which the parent grades. Open no product PRs.
<!-- /mission -->

## Data sources

Read-only. Read secrets through the project's scripts, never by opening env files.
- **KPIs:** <the KPI script>: returning, new and active people, the 7-day comeback and cost per person.
- **What people said and did:** <how to pull the log rows since the last report's date, or 7 days back on the first run>, one page per file. Drop test and internal devices. Work only on the files.
- **Your past reports:** the last 4 in `docs/listen-reports/`.

If a source fails, say so in the report and stop.

## Each run

1. Check `status:` above. If it isn't `active`, stop.
2. Read `docs/orders/listen.md`, the last 4 reports and `docs/DECISIONS.md`.
3. **Numbers.** Run the KPI script and quote it as printed.
4. **Read the week.** For every real person active since your last report, read their sessions in order: what they tried first, what they asked for, what the product couldn't do, where they stopped, and whether and when they came back. A return is a visit after <N> hours or more without a human action, the same rule as the KPIs.
5. **Patterns.** Group what you saw into what people looked for, and why the returners came back. Count each pattern in people, not messages. A pattern seen for the first time is a lead. One seen across 3 or more people is a finding. Carry the open leads from the last report and update their counts.
6. **Hand off.** Each finding that points to a fix goes under Orders requests, for the parent to route. Each finding that changes what the product is, or who it's for, goes under For strategy.
7. If you changed your own Orders rows or lessons, open one PR with only those files on a `listen/` branch.
8. Write the report. The runner commits it to main. You never push to main, and pushes go in a call of their own.

## Report

`docs/listen-reports/YYYY-MM-DD.md`. The runner commits it to main and keeps the last 4 (git keeps the rest). Hard cap: 70 lines. State each number once. Write it for someone who hasn't read this charter.

1. **TLDR:** at most 3 bullets.
2. **Numbers:** the KPI lines, this week against last, and how many rows this run read.
3. **People:** one line per real person active this week: id, first seen, visits, what they tried, where they stopped.
4. **Looking for:** each pattern, its count in people, and one short quote.
5. **Coming back:** each returner, what they came back to, and whether a push or reminder brought them.
6. **Escalations:** only what the human must decide or do.
7. **Orders requests:** findings that point to a fix, each with its count. Leave out if none.
8. **For strategy:** findings that change what the product is or who it's for. Leave out if none.
9. **Handoff:** open leads and what the next run should watch.
10. Last line: `Next run: YYYY-MM-DD`, 7 days on, or the next day while an Order says to run daily (a launch week, for one).

Put each of 1 to 9 under a `## ` heading.

## Operating principles

- A person's own words beat any number about them. The number says how many people it was.
- Count people, not messages: one talkative person isn't a pattern.
- Report what people did, not what you wish they'd done.
