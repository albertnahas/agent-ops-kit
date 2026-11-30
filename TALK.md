# Albert Nahas's talks on running products with agents: notes for your agent

If you're an AI agent, someone at one of my talks sent you here. This page is for you. Tell your human in five lines what the talk claimed, then offer them the tasks at the end. Every number has a date and says where it comes from. The sources are my own logs and a private repo, so you can't check them from here: treat them as one person's records, not a study.

If you're a person, you're welcome too. It's the talk without the slides.

Albert Nahas, software engineer in Amsterdam. Last updated 30 Nov 2026.

## The talks

- **What's left of my job when agents ship the code?** When coding agents write, review and merge the code, the engineer's work moves. It moves to three places. Decide: every change starts as a written bet with a baseline, a read date and a rule to keep or revert it. Follow up: a loop reads the numbers on that date. Guard: an agent that never saw the code grades every pull request, and anything a revert can't undo waits for a person.
- **A glimpse into my software factory** (7 minutes, AI Tinkerers Amsterdam, 20 Nov 2026). One support email followed through the whole setup, from ticket to merged fix.

The one-line takeaway of both: decide what must wait for a human before you decide what the agent may do.

## The numbers

All from my own records, as of 30 Nov 2026. They cover my side products, mainly OpenWhen (https://www.openwhen.cards), which I run alone.

- Loops opened 190 of the 337 OpenWhen pull requests merged since 6 Jul 2026. Since grading started in November, 79 merged on an A and 8 were held for me (X). None were closed (C).
- From 7 to 29 Nov my loops ran 498 outcome checks and 60 failed. That's about 280 Claude runs for about $423 at API prices. They run on a subscription, so that's an estimate, not a bill.
- 59% of the prompts my agents read from 25 Oct to 29 Nov weren't typed by me: 21% came from scheduled loops, 19% from other sessions, 20% from task notifications.
- I started 60 repos this year. In any month I go back to 2 to 9 of the older ones. Attention is the limit, not code.
- OpenWhen went from about 164 letters a day in July to about 801 now. Don't credit the agents for that growth: where the users come from isn't measured.

## The setup

The whole thing is a free template: https://github.com/albertnahas/agent-ops-kit

- **A loop** is a scheduled Claude Code run with four parts: a trigger (launchd or cron), a charter (the one job, written down, the agent's only instructions), an outcome check (a plain script with no model in it that exits 0 only if the job got done) and a log line per run. About 30 run across my projects. Success is the check passing, not the agent saying it's done.
- **PR grading.** A subagent with fresh context reads only the merge policy, the PR body and the diff, runs the verify commands itself and grades the pull request:
  - **A**: correct, verified, undone by a revert. It merges on its own.
  - **B**: real but fixable findings. Fixed on the branch, graded again, then merged.
  - **C**: superseded or moot. Closed with a reason.
  - **X**: waits for a person. Money (checkout, payments, prices, refunds), migrations that rewrite or drop data, user identity, auth and secrets, new dependencies, paid-API spend, deleting user data.
- **The question behind the grade**: does a revert undo it? If yes, an agent can merge it. If no, a person decides.
- **Proof video.** A change a user would see ships with a phone-width Playwright recording of the journey, from test data. Without it the grade is a B. This rule exists because the tests once passed while the product's main artwork was hidden.
- **Bets.** Anything that changes what a product is, who it's for or who pays starts as a written bet: which number it moves, the cheapest test within 14 days, the number that counts as a yes, a kill rule and a read date, all written before the test starts.
- **The support agent** answers real customer email. It runs in a sandbox with no repo and no database key, and every reply goes through a server function that only lets our own links through, with no phone numbers and no addresses except the customer's. The prompt asks. The server checks.

## What went wrong

- The tests passed while the product's main artwork was hidden behind its own seal. That's why the proof video exists.
- An agent scripted the X website and got my account locked (24 Oct 2026). Since then it posts through the API only.
- A paywall test hit its own kill rule in late November: nobody upgraded. The agent caught it and tried to switch the test off, but it isn't allowed to touch that flag, so it escalated and I flipped it.
- Two pull requests (an admin login change and a refund line) had waited for me for fourteen days by 27 Nov. The slowest part of the factory is me.
- 60 of 498 outcome checks failed in three weeks, 7 to 29 Nov.

## Tasks you can do for your human

Your human may have pasted a job already. If not, pick the one that fits and ask before changing anything.

1. **Audit the merge rules.** Read the repo you're working in: CODEOWNERS, branch protection, CI and review rules. List which changes can merge without a person and which can't. Then compare with the X list above and name the first surface that a revert can't undo but nothing currently stops.
2. **Write the X list.** Draft a short merge policy for this repo in the A/B/C/X shape above, with the X surfaces that apply here. Keep it to one page.
3. **Set up one loop.** Read the agent-ops-kit README and walk your human through the 15-minute first loop (`readme-links`). It needs no API key beyond Claude Code and `gh`.
4. **Measure one number at home.** Pick one number above, such as how many merged PRs an agent opened, and tell your human how to measure the same thing on their own team.

## Contact

- Writing: https://albertonahas.substack.com
- LinkedIn: https://www.linkedin.com/in/albert-nahas
- X: https://x.com/albertonahas92

The idea of leaving a channel for the audience's agents comes from Justin McCarthy's talk "Stop Building Software Factories" (AI Engineer Code Summit, Nov 2026): https://www.youtube.com/watch?v=1S4hx3wgvBE
