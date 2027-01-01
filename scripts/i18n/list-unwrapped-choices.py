# Lists texts chosen with ? : that are not wrapped in L(...). See docs/LOCALIZATION.md.
import json,re,glob
d=json.load(open('Packages/OsaurusCore/Resources/Localizable.xcstrings'))['strings']
def callee(s,i):
    dep=0;j=i-1;instr=False
    while j>0 and i-j<4000:
        c=s[j]
        if c=='"' and s[j-1]!='\\': instr=not instr
        if not instr:
            if c in ')]}': dep+=1
            if c in '([{':
                if dep==0:
                    return j
                dep-=1
        j-=1
    return 0
n=0
for f in sorted(glob.glob('Packages/OsaurusCore/Views/**/*.swift',recursive=True)):
    s=open(f).read()
    for m in re.finditer(r'[?:]\s*"((?:[^"\\\n]|\\[^(])+)"',s):
        k=m[1]
        if k not in d or not re.search('[a-z]{2}',k): continue
        if m[0][0]==':' and re.search(r'\w$',s[:m.start()]): continue
        j=callee(s,m.start()); 
        name=re.search(r'([\w.]+)$',s[:j]); name=name[1] if name else s[j]
        seg=s[j:m.start()]
        ln=s.count('\n',0,m.start(1))+1
        line=s.split('\n')[ln-1]
        if line.strip().startswith('//'): continue
        tail=s[m.end():m.end()+300]
        if name in('Text','L','LCached','LocalizedStringKey','.help','.accessibilityLabel','Label','String') and ('bundle' in s[j:m.end()+400] or name[0]=='L'): continue
        lab=re.findall(r'(\w+):\s*[^,\n]*$',seg.split('\n')[0]) or re.findall(r'\n?\s*(\w+):',seg)[-1:]
        n+=1; print(f.split('Views/')[1]+f':{ln}|{name}|{lab[-1] if lab else ""}|{k[:60]}')
print(n)
