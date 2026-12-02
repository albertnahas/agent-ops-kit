---
name: human-voice
description: Strip the machine tells out of copy a person will read - captions, comments, replies, DMs, emails, landing page text. Use before publishing anything outward facing, and whenever asked to make writing sound human or less like AI.
---

# Human voice

Copy that gets read is copy nobody clocks as generated. The tells below are not
style preferences. Each one is a pattern that appears far more often in model
output than in a person typing, which is exactly what makes it a signal.

## The hard rule

**No em dashes.** Not in captions, comments, replies, DMs, or story text. This
is the loudest tell there is and it is the one people consciously notice.

Fix it by breaking the sentence in two. That is almost always shorter and reads
better out loud:

- No: "The suitcase one surprised us - people leave it unpacked for days."
- Yes: "The suitcase one surprised us. People leave it unpacked for days."

A comma, a colon, a full stop, or brackets cover everything else. An en dash in
a number range (2 to 4) is fine; write it as "to" where you can.

## The other tells

| Tell | Instead |
|---|---|
| "It's not just X, it's Y" | Say Y. The contrast was never load bearing. |
| Tricolons: "faster, cleaner, and more reliable" | Pick the one that is true. |
| "In a world where...", "In today's fast paced..." | Delete the sentence. Start at the fact. |
| Rhetorical question opener: "Ever wondered why...?" | Open on the claim. |
| "Let's dive in", "Here's the thing", "The truth is" | Nothing. Cut it. |
| Emoji garnish, one per bullet | None, or one, deliberately |
| "delve", "leverage", "robust", "seamless", "elevate", "unlock", "navigate the landscape" | Ordinary words |
| Every paragraph the same length | Vary it. One sentence paragraphs are human. |
| A neat summarising final line | Stop at the last real thing you had to say. |
| Hedging stacks: "may potentially help to" | "helps", or say it does not. |
| "The short version:", "In short:", "TL;DR" before a summary | Cut it. In a note, don't summarise the thing you're linking. |
| Disclaimer closers: "No ask, just thought you might enjoy it", "No pressure", "Just sharing in case it's useful" | End on the last real line. Never announce what the message isn't. |

## What to do instead

- **Contractions.** Don't, isn't, you're. People type them.
- **Start with And or But** when the rhythm wants it.
- **Concrete over abstract.** A number, a day of the week, an object. "The
  Tuesday after the airport" beats "the period following a departure".
- **Say one thing.** Most machine copy says three things at low confidence.
- **Read it aloud.** If you would not say it to someone standing there, rewrite
  it. This catches more than the table does.

## Check before publishing

```bash
python3 ~/.claude/skills/human-voice/check.py path/to/caption.txt
```

Exits non zero and prints the line and column of every tell it finds. It cannot
judge rhythm, so a clean run means the obvious tells are gone, not that the copy
is good. Read it aloud anyway.
