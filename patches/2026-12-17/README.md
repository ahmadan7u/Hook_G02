# Hook UI patch (17 Dec 2026), based on the live site hook-v5

Base: https://hook-souq.pages.dev/ (index.html md5 3b077ad90e7da24a6c83d4de0d620341, inline module CSP hash CMRV5KoV9gboaw6/2RRsshuqZqS7TS5PS0wC1h83D5g=).
The live deployment has things that are not in this repo (Pages Functions for /sitemap.xml, /s/<slug>, /api/*, and a strict CSP header), so deploy with the same tool that deployed hook-v5, never with a static-only upload.

## A-css-only (safe, deploy first)
Only `index.html` changes, CSS and one inline style. The inline module script is byte-identical, so the CSP hash does not change.
- The visually-unstyled SEO block (`#ssr`) is now visually hidden (still in the HTML for crawlers and screen readers), and `#app:empty` shows the Hook mark on navy until the app starts. Layout shift on a slow connection: 0.608 -> 0.001. Nothing changes after the app has started.
- 44px touch area for market/c/cat chips, the language pill and the "remember me" label (look unchanged).

## B-gifts (needs the CSP hash changed)
Everything in A, plus gift packages. A store section whose name contains باقة / باقات / بوكس renders as wide package cards first (contents = one line per item in the product description), then the rest of the goods as before. Product page shows "تحتوي الباقة على". Presets for gift and perfume stores add "باقات الهدايا". Photo-less packages use the box illustration. English strings added. No database, RPC or payment change: a package is an ordinary product.
The inline module script changed, so the CSP header must be updated everywhere it is set:

    old: sha256-CMRV5KoV9gboaw6/2RRsshuqZqS7TS5PS0wC1h83D5g=
    new: sha256-0llWoRv8ZdThJg63kPXo/rj50CLHaWnv52uIM888pCk=

Verify after deploy: `curl -sI <site>/ | grep -i content-security` shows the new hash, and the login screen renders.

## Rebuild on a newer live file
    python3 apply.py <live index.html> <out dir> [--gifts]
It fails loudly if the base file changed, and prints the hash to put in the CSP.

## Rollback
Cloudflare Pages keeps previous deployments: Deployments -> previous one -> Rollback.
