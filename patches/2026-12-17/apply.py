#!/usr/bin/env python3
"""Re-runnable patch for the Hook live index.html.
usage: apply.py <base index.html> <out dir>
Every edit is a (name, old, new) pair that must match exactly once, so a changed base fails loudly
instead of silently patching the wrong thing. CSS-only edits never change the CSP script hash."""
import sys, re, hashlib, base64, urllib.parse, os

args = [a for a in sys.argv[1:] if not a.startswith('--')]
GIFTS = '--gifts' in sys.argv
base, outdir = args[0], args[1]
h = open(base, encoding='utf-8').read()

def module_hash(t):
    m = re.search(r'<script type="module">(.*?)</script>', t, re.S)
    return base64.b64encode(hashlib.sha256(m.group(1).encode()).digest()).decode()

hash_before = module_hash(h)

# ---------- 1. no flash of the unstyled SEO text, no layout jump on slow networks ----------
MARK = ("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 104 124' fill='none' stroke-linecap='round' stroke-linejoin='round'>"
        "<path d='M60 13V33C60 41.5 54 47 46.5 47C39.5 47 35 42 35 35.5' stroke='#fff' stroke-width='7'/>"
        "<g transform='rotate(-4 52 70)'><path d='M28 66L39 48H63L74 66' stroke='#fff' stroke-width='5.95'/>"
        "<line x1='10' y1='66' x2='94' y2='66' stroke='#fff' stroke-width='7'/>"
        "<path d='M15 66L22 103C23 108.5 27 112 32.5 112H71.5C77 112 81 108.5 82 103L89 66' stroke='#fff' stroke-width='7'/>"
        "<line x1='40' y1='79' x2='41.5' y2='99' stroke='#fff' stroke-width='5.25'/>"
        "<line x1='64' y1='79' x2='62.5' y2='99' stroke='#fff' stroke-width='5.25'/></g>"
        "<circle cx='60' cy='8' r='6.5' fill='#F5A524'/></svg>")
MARK_URI = "data:image/svg+xml," + urllib.parse.quote(MARK, safe="/:=' ()")

SSR_OLD = '<div id="ssr" style="max-width:640px;margin:0 auto;padding:24px 16px;font-family:system-ui,sans-serif;line-height:1.8">'
# visually hidden, still in the HTML for crawlers and screen readers; takes no space so nothing shifts when the app starts
SSR_NEW = '<div id="ssr" style="position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;clip:rect(0,0,0,0);clip-path:inset(50%);white-space:nowrap;border:0">'

CSS = """
/* patch-1: first paint is the brand, not unstyled text; #app never jumps (CLS 0.61 -> 0) */
@media (max-width:899px){#app:empty{background:#1B3A8C url("%s") center 42%%/72px auto no-repeat}}
/* patch-1: chips and pills that were 36-42px tall answer to a 44px touch area (look unchanged) */
span[data-a="market"],span[data-a="c"],span[data-a="cat"],span[data-setlang][role="button"]{position:relative}
span[data-a="market"]::after,span[data-a="c"]::after,span[data-a="cat"]::after,span[data-setlang][role="button"]::after{content:'';position:absolute;inset:-4px 0}
label[data-a="rem"]{position:relative}
label[data-a="rem"]::after{content:'';position:absolute;inset:-10px -4px}
""" % MARK_URI

GIFT_CSS = """
/* patch-2: gift packages lay out as a grid on wide screens */
@media (min-width:900px){.pkgs{display:grid!important;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:16px!important}}
"""

JS_EDITS = [
 ('gift-presets',
  "if(/عطور|تجميل/.test(c))return ['عطور رجالية','عطور نسائية','مكياج','عناية']",
  "if(/هدايا|ورود/.test(c))return ['باقات الهدايا','ورود','هدايا جاهزة','تغليف']\n if(/عطور|تجميل/.test(c))return ['باقات الهدايا','عطور رجالية','عطور نسائية','مكياج','عناية']"),
 ('gift-helpers',
  "function menuRow(p,store,off){",
  r"""/* gift packages: a store section named «باقات…» shows wide package cards with what is inside (contents = one per line in the description) */
const isPkg=(n)=>/باقة|باقات|بوكس/.test(n||'')
const descLines=(d)=>String(d||'').split(/\r?\n/).map(x=>x.replace(/^[\s\-–—•·*✓✔]+/,'').trim()).filter(Boolean)
function packCard(p,store,off){const price=priceOf(p,off),gone=p.stock===0,it=descLines(p.description),tag=(t)=>`<span style="font-size:calc(12px*var(--fs,1));line-height:1.4;padding:4px 12px;border-radius:999px;background:var(--fld);color:var(--ink)">${t}</span>`
 return `<div data-a="prod" data-v="${p.id}" style="border:1.5px solid var(--fb);border-radius:16px;overflow:hidden;opacity:${gone?.6:1}">
  <div style="height:168px;background:var(--fld);display:flex;align-items:center;justify-content:center;overflow:hidden">${Array.isArray(p.images)&&p.images[0]?pic(p,146,store&&store.category):art('a_pack',120)}</div>
  <div style="padding:16px;display:flex;flex-direction:column;gap:12px">
   <div style="font-size:calc(16px*var(--fs,1));font-weight:700;line-height:1.4"><bdi data-notr>${esc(p.title)}</bdi></div>
   ${it.length?`<div style="display:flex;flex-wrap:wrap;gap:8px">${it.slice(0,3).map(x=>tag(`<bdi data-notr>${esc(x.slice(0,26))}</bdi>`)).join('')}${it.length>3?tag('+'+(it.length-3)):''}</div>`:''}
   <div class="row"><div><span style="font-size:calc(18px*var(--fs,1));font-weight:700">${num(price)} ₪</span> <span style="font-size:calc(12px*var(--fs,1));color:var(--mut);text-decoration:line-through">${off?num(p.price):''}</span></div>${store&&!store.is_verified?`<span style="font-size:calc(12px*var(--fs,1));font-weight:700;color:#7A4B00">غير متاح</span>`:gone?`<span style="font-size:calc(12px*var(--fs,1));font-weight:700;color:var(--mut)">نفد</span>`:plusBtn('add',p.id)}</div></div></div>`}
function menuRow(p,store,off){"""),
 ('gift-wrap',
  " const wrap=(l)=>TP.menu?",
  r""" const wrap=(l,n)=>isPkg(n)?`<div class="pkgs" style="display:flex;flex-direction:column;gap:12px">${l.map(x=>packCard(x,st,offerFor(x.id,offers))).join('')}</div>`:TP.menu?"""),
 ('gift-order',
  "grid.style.display='block';groups=secGroups(st,prods)",
  "grid.style.display='block';groups=secGroups(st,prods).sort((a,b)=>isPkg(b[0])-isPkg(a[0]))"),
 ('gift-single',
  "if(groups.length<2){grid.innerHTML=wrap(prods);return}",
  "if(groups.length<2){grid.innerHTML=wrap(prods,groups[0]&&groups[0][0]);return}"),
 ('gift-sections',
  "${l.length}</span></div>${wrap(l)}</section>",
  "${l.length}</span></div>${wrap(l,n)}</section>"),
 ('gift-product',
  "  ${pr.description?`<p class=\"sub\" style=\"margin:0;line-height:1.7\"><bdi data-notr>${esc(pr.description)}</bdi></p>`:''}",
  r"""  ${isPkg(pr.category)&&descLines(pr.description).length>1?`<div style="border:1.5px solid var(--fb);border-radius:16px;padding:16px;display:flex;flex-direction:column;gap:8px"><b style="font-size:calc(14px*var(--fs,1))">تحتوي الباقة على</b>${descLines(pr.description).map(x=>`<div style="display:flex;gap:8px;align-items:flex-start;font-size:calc(14px*var(--fs,1));line-height:1.6"><span style="flex:none;margin-top:3px">${ic('check',16,'#18A26A',2.2)}</span><bdi data-notr>${esc(x)}</bdi></div>`).join('')}</div>`:pr.description?`<p class="sub" style="margin:0;line-height:1.7"><bdi data-notr>${esc(pr.description)}</bdi></p>`:''}"""),
 ('gift-form-hint',
  "${esc(pr&&pr.description||'')}</textarea></div></div>",
  r"""${esc(pr&&pr.description||'')}</textarea><span class="sub" style="font-size:calc(12px*var(--fs,1))">للباقات: اكتب كل محتوى في سطر.</span></div></div>"""),
 ('gift-art',
  "function artFor(...txt){for(const t of txt.filter(Boolean)){",
  "function artFor(...txt){if(isPkg(txt[1]))return 'a_pack'\n for(const t of txt.filter(Boolean)){"),
 ('gift-english',
  "const EN=EN_DATA.d,EN_X=new Set(EN_DATA.x)",
  "const EN=EN_DATA.d,EN_X=new Set(EN_DATA.x)\nObject.assign(EN,{'باقات الهدايا':'Gift packages','تحتوي الباقة على':'This package includes','هدايا جاهزة':'Ready-made gifts','تغليف':'Gift wrapping','للباقات: اكتب كل محتوى في سطر.':'For packages: write each item on its own line.'})"),
]

EDITS = [
    ('ssr-hidden', SSR_OLD, SSR_NEW),
    ('css-patch-1', '}\n</style>\n</head>', '}\n' + CSS + '</style>\n</head>'),
]

for name, old, new in EDITS:
    n = h.count(old)
    if n != 1:
        sys.exit(f'PATCH FAILED: "{name}" matched {n} times (expected 1) - the base file changed, rebase the patch')
    h = h.replace(old, new)

if GIFTS:
    h = h.replace('}\n</style>\n</head>', '}\n' + GIFT_CSS + '</style>\n</head>', 1)
    ms = h.index('<script type="module">'); me = h.index('</script>', ms)
    js = h[ms:me]
    for name, old, new in JS_EDITS:
        n = js.count(old)
        if n != 1:
            sys.exit(f'PATCH FAILED: "{name}" matched {n} times (expected 1) - the base file changed, rebase the patch')
        js = js.replace(old, new)
    h = h[:ms] + js + h[me:]
    EDITS += [(n, '', '') for n, _, _ in JS_EDITS]

hash_after = module_hash(h)
os.makedirs(outdir, exist_ok=True)
open(os.path.join(outdir, 'index.html'), 'w', encoding='utf-8').write(h)
print('edits applied:', [e[0] for e in EDITS])
print('module script sha256 before:', hash_before)
print('module script sha256 after :', hash_after)
print('CSP unchanged' if hash_before == hash_after else 'CSP MUST BE UPDATED to sha256-' + hash_after)
print('bytes:', len(h.encode()))
