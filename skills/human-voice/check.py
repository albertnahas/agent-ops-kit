"""Flag the machine tells in outward-facing copy.

  python3 check.py caption.txt [more.txt ...]
  cat caption.txt | python3 check.py -

Exits 1 if anything is found. Regexes only catch the mechanical tells; rhythm,
padding and a too-neat closing line still need reading aloud.
"""
import re, sys

TELLS = [
    (r'—', 'em dash: break the sentence in two'),
    (r'–', 'en dash: write "to", or use a comma'),
    (r"\bit'?s not just\b.{0,40}?,\s*it'?s\b", '"not just X, it\'s Y": just say Y'),
    (r'\b(?:let\'?s dive in|here\'?s the thing|the truth is|at the end of the day)\b', 'filler opener: cut it'),
    (r'\bin (?:a world|today\'?s (?:fast[- ]paced|digital))\b', 'stock opener: start at the fact'),
    (r'\b(?:delve|leverage|seamless(?:ly)?|robust|elevate|unlock|utilise|utilize|myriad|tapestry|landscape of)\b', 'model vocabulary: use an ordinary word'),
    (r'\b(?:may|might|could) potentially\b', 'hedge stack: say it plainly'),
    (r'^\s*(?:ever wonder|have you ever|what if i told you)', 'rhetorical opener: open on the claim'),
    (r'[\U0001F300-\U0001FAFF✀-➿]', 'emoji: none, or one, deliberately'),
]
PATTERNS = [(re.compile(p, re.I | re.M), why) for p, why in TELLS]


def check(name, text):
    hits = []
    for pat, why in PATTERNS:
        for m in pat.finditer(text):
            line = text.count('\n', 0, m.start()) + 1
            col = m.start() - (text.rfind('\n', 0, m.start()) + 1) + 1
            hits.append((line, col, m.group(0).strip()[:40], why))
    for line, col, got, why in sorted(hits):
        print(f'{name}:{line}:{col}  {got!r}  {why}')
    return len(hits)


if __name__ == '__main__':
    args = sys.argv[1:] or ['-']
    total = sum(check('<stdin>' if a == '-' else a,
                      sys.stdin.read() if a == '-' else open(a, encoding='utf-8').read())
                for a in args)
    print(f'{total} tell(s)' if total else 'clean')
    sys.exit(1 if total else 0)
