#!/usr/bin/env python3
"""List texts the app uses whose German, Korean or Russian value is the English
text although Japanese or Chinese has a translation, plus texts with no value.

check.sh accepts both (a name like "Brave Search" is right in every language),
so read the list: names and words that are the same may stay.
Run from the repository root. --json FILE also writes the list.
"""
import json,re,importlib.util,pathlib
def load(n,p):
    s=importlib.util.spec_from_file_location(n,p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
import sys; sys.path.insert(0,'scripts/i18n')
c=load('c','scripts/i18n/check-swift-catalog-keys.py'); r=load('r','scripts/i18n/report-untranslated-referenced.py')
d=json.load(open('Packages/OsaurusCore/Resources/Localizable.xcstrings'))['strings']
keys=list(d); used=set()
for k in c.referenced_keys(pathlib.Path('Packages/OsaurusCore')):
    x=k if k in d else r.resolve_catalog_key(k,keys,c.canonical_pattern)
    if x: used.add(x)
val=lambda l:(l or {}).get('stringUnit',{}).get('value')
out={}
for k in sorted(used):
    v=d[k]
    if v.get('shouldTranslate') is False: continue
    L=v.get('localizations',{}); en=val(L.get('en')) or k
    if not re.search('[A-Za-z]{2}',en): continue
    ja,zh=val(L.get('ja')),val(L.get('zh-Hans'))
    need=[]
    for g in ('de','ko','ru','zh-Hans','ja'):
        if g in L and 'variations' in L[g]: continue
        x=val(L.get(g))
        if not x: need.append(g)
        elif x==en and g in('de','ko','ru') and ((ja and ja!=en) or (zh and zh!=en)): need.append(g)
    if need: out[k]={'en':en,'need':need,'ja':ja if ja!=en else None,'site':None}
for k,v in out.items(): print(','.join(v['need']), '|', v['en'][:100].replace('\n',' '))
if '--json' in sys.argv: json.dump(out,open(sys.argv[sys.argv.index('--json')+1],'w'),ensure_ascii=False,indent=0)
from collections import Counter
C=Counter(g for v in out.values() for g in v['need']); print(len(used),len(out),C,'chars',{g:sum(len(v['en']) for v in out.values() if g in v['need']) for g in C})
