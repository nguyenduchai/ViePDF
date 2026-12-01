#!/usr/bin/env python3
"""Audit/migrate Vietnamese Swift UI literals without changing stored identifiers.

The lexer skips comments and handles nested interpolation expressions. Existing
L calls are retained. Review the inventory and translations before --apply.
"""
from pathlib import Path
import argparse,json,re
root=Path(__file__).resolve().parents[1]
VI=re.compile(r'[À-ỹĐđ]')
EXTRA={'Trang','In','In…','Zoom','Undo','Redo','Cao','Xem trang','Xoay 90°','File PDF','Font','Watermark','Watermark…'}
inventory={}

def decode(text):
    text=re.sub(r'\\u\{([0-9a-fA-F]+)\}',lambda m:chr(int(m[1],16)),text)
    return re.sub(r'\\([\\"nrt0])',lambda m:{'\\':'\\','"':'"','n':'\n','r':'\r','t':'\t','0':'\0'}[m[1]],text)
def quote(text): return json.dumps(text,ensure_ascii=False)
def string(s,i):
    start=i;i+=1;parts=[];a=i
    while i<len(s):
        if s.startswith('\\(',i):
            parts.append(('text',s[a:i]));i+=2;b=i;depth=1
            while depth and i<len(s):
                if s[i]=='"':i=string(s,i)[0];continue
                if s[i]=='(':depth+=1
                elif s[i]==')':depth-=1
                i+=1
            parts.append(('expr',s[b:i-1]));a=i
        elif s[i]=='\\':i+=2
        elif s[i]=='"':
            parts.append(('text',s[a:i]));return i+1,parts
        else:i+=1
    raise ValueError('Unterminated string near '+s[start:start+80])
def transform(s,path):
    out=[];i=0
    while i<len(s):
        if s.startswith('//',i):
            end=s.find('\n',i);end=len(s) if end<0 else end;out.append(s[i:end]);i=end;continue
        if s.startswith('/*',i):
            end=i+2;depth=1
            while depth:
                if s.startswith('/*',end):depth+=1;end+=2
                elif s.startswith('*/',end):depth-=1;end+=2
                else:end+=1
            out.append(s[i:end]);i=end;continue
        if s[i]!='"':out.append(s[i]);i+=1;continue
        end,parts=string(s,i);raw=s[i:end];before=s[max(0,i-120):i]
        line=s[s.rfind('\n',0,i)+1:i]
        existing=re.search(r'\bL\(\s*$',before) is not None
        textual=''.join(decode(v) for k,v in parts if k=='text')
        is_ui=VI.search(textual) is not None or textual in EXTRA or re.search(r"\b[Tt]rang\b",textual) is not None
        if textual.startswith(('%PDF','<p:sp>','<sheet ')) or textual.startswith(('trang-','trich-trang-')) or 'MoLog.' in line or any('privacy:' in v for k,v in parts if k=='expr') or (i>0 and s[i-1]=='#'):
            out.append(raw);i=end;continue
        if existing:
            key=decode(raw[1:-1]);inventory.setdefault(key,set()).add(path);out.append(raw)
        elif is_ui:
            args=[];key=''
            dynamic=any(k=='expr' for k,v in parts)
            for kind,value in parts:
                if kind=='text':key+=decode(value).replace('%','%%') if dynamic else decode(value)
                else:
                    key+='%@';expression=transform(value,path)
                    spec=re.fullmatch(r'(.*),\s*specifier:\s*"([^"\n]+)"',expression,re.S)
                    if spec: expression='String(format: '+quote(spec[2])+', '+spec[1]+')'
                    args.append('String(describing: '+expression+')')
            inventory.setdefault(key,set()).add(path)
            out.append('L('+quote(key)+(' , '+', '.join(args) if args else '')+')')
        else:
            # Nested literals inside an otherwise language-neutral interpolation.
            rebuilt='"'
            for kind,value in parts:
                rebuilt+=value if kind=='text' else '\\('+transform(value,path)+')'
            out.append(rebuilt+'"')
        i=end
    return ''.join(out)

if __name__=='__main__':
    ap=argparse.ArgumentParser();ap.add_argument('--apply',action='store_true');args=ap.parse_args()
    changed=[]
    for p in sorted((root/'ViePDF/Sources').rglob('*.swift')):
        if p.name=='AppLocalization.swift':continue
        old=p.read_text();new=transform(old,str(p.relative_to(root)))
        if new!=old:
            changed.append(str(p.relative_to(root)))
            if args.apply:p.write_text(new)
    target=root/'docs/evidence/native/localization-inventory.json'
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_text(json.dumps({k:sorted(v) for k,v in sorted(inventory.items())},ensure_ascii=False,indent=2)+'\n')
    print(json.dumps({'keys':len(inventory),'files':len(changed),'applied':args.apply,'inventory':str(target)},indent=2))
