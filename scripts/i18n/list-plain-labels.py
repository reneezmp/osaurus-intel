#!/usr/bin/env python3
"""List English literals handed to views as plain strings (title: "Notifications").

A plain String shown with Text(title) is never translated, and check.sh can't
see it. Not every hit is a fault: the view may look it up (LCached), or the
text is a name. Run from the repository root.
"""
import glob
import re

LABEL = (r'(?:title|subtitle|description|label|message|placeholder|help|hint|text|detail|caption|header|footer|'
         r'note|summary|name|buttonTitle|emptyTitle|emptyMessage|actionTitle|tooltip|heading|body|prompt)')
hit = re.compile(r'\b(' + LABEL + r'): (?:[^"\n(]*\? )?"((?:[^"\\]|\\.)*[A-Za-z]{3}(?:[^"\\]|\\.)*)"')
n = 0
for f in sorted(glob.glob('Packages/OsaurusCore/Views/**/*.swift', recursive=True)):
    for i, line in enumerate(open(f), 1):
        code = line.split('//')[0] if '://' not in line else line
        for m in hit.finditer(code):
            t = m[2]
            if not re.match(r'[A-Z0-9\\]', t) or re.fullmatch(r'[\w.\-]+\.[\w.\-]+', t): continue
            n += 1
            print(f"{f.split('Views/')[1]}:{i} {m[1]}: {t}")
print(n)
