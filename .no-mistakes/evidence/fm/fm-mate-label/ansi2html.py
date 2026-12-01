import html, re, sys
BASE=['#000000','#cd3131','#0dbc79','#e5e510','#2472c8','#bc3fbc','#11a8cd','#e5e5e5','#666666','#f14c4c','#23d18b','#f5f543','#3b8eea','#d670d6','#29b8db','#ffffff']
def c256(n):
    if n<16: return BASE[n]
    if n<232:
        n-=16; v=[0,95,135,175,215,255]; return '#%02x%02x%02x'%(v[n//36],v[(n//6)%6],v[n%6])
    g=8+(n-232)*10; return '#%02x%02x%02x'%(g,g,g)
def conv(text):
    st={}; out=[]
    def style():
        fg,bg=st.get('fg'),st.get('bg')
        if st.get('rev'): fg,bg=(bg or '#1e1e1e'),(fg or '#d4d4d4')
        s=[]
        if fg: s.append('color:'+fg)
        if bg: s.append('background:'+bg)
        if st.get('b'): s.append('font-weight:bold')
        if st.get('dim'): s.append('opacity:.6')
        if st.get('i'): s.append('font-style:italic')
        if st.get('u'): s.append('text-decoration:underline')
        return ';'.join(s)
    pos=0
    for m in re.finditer(r'\x1b\[([0-9;]*)m',text):
        seg=text[pos:m.start()]; pos=m.end()
        if seg: out.append('<span style="%s">%s</span>'%(style(),html.escape(seg)))
        ps=[int(x) if x else 0 for x in m.group(1).split(';')] if m.group(1) else [0]
        i=0
        while i<len(ps):
            p=ps[i]
            if p==0: st={}
            elif p==1: st['b']=1
            elif p==2: st['dim']=1
            elif p==3: st['i']=1
            elif p==4: st['u']=1
            elif p==7: st['rev']=1
            elif p==22: st.pop('b',None); st.pop('dim',None)
            elif p==23: st.pop('i',None)
            elif p==24: st.pop('u',None)
            elif p==27: st.pop('rev',None)
            elif 30<=p<=37: st['fg']=BASE[p-30]
            elif 90<=p<=97: st['fg']=BASE[p-90+8]
            elif 40<=p<=47: st['bg']=BASE[p-40]
            elif 100<=p<=107: st['bg']=BASE[p-100+8]
            elif p==39: st.pop('fg',None)
            elif p==49: st.pop('bg',None)
            elif p in (38,48):
                k='fg' if p==38 else 'bg'
                if i+1<len(ps) and ps[i+1]==5 and i+2<len(ps): st[k]=c256(ps[i+2]); i+=2
                elif i+1<len(ps) and ps[i+1]==2 and i+4<len(ps): st[k]='#%02x%02x%02x'%tuple(ps[i+2:i+5]); i+=4
            i+=1
    seg=text[pos:]
    if seg: out.append('<span style="%s">%s</span>'%(style(),html.escape(seg)))
    return ''.join(out)
src,title,dst=sys.argv[1],sys.argv[2],sys.argv[3]
body=conv(re.sub(r'\x1b\[[0-9;?]*[A-Za-ln-z]','',open(src,encoding='utf-8',errors='replace').read()))
open(dst,'w').write('<!doctype html><meta charset="utf-8"><title>%s</title><body style="margin:0;background:#1e1e1e"><div style="font:13px/1.25 \'DejaVu Sans Mono\',monospace;color:#d4d4d4;padding:8px;background:#333;border-bottom:1px solid #555">%s</div><pre style="margin:0;padding:8px;font:14px/1.2 \'DejaVu Sans Mono\',\'Noto Sans Mono\',monospace;color:#d4d4d4;background:#1e1e1e">%s</pre>'%(html.escape(title),html.escape(title),body))
