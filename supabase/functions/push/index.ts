// Hook — Web Push sender. Called only by the database (pg_net) with a shared secret.
import postgres from 'npm:postgres@3.4.5';
import { sendPush } from './webpush.js';

const sql = postgres(Deno.env.get('SUPABASE_DB_URL')!, { max: 2, prepare: false, idle_timeout: 20 });
type Cfg = { secret: string; vapid: { publicKey: string; privateJwk: JsonWebKey; subject: string } };
let cfg: Cfg | null = null;

async function config(): Promise<Cfg> {
  if (cfg) return cfg;
  const rows = await sql`select name, decrypted_secret from vault.decrypted_secrets
    where name in ('push_secret','vapid_public','vapid_private_jwk','vapid_subject')`;
  const m: Record<string, string> = {};
  for (const r of rows) m[r.name] = r.decrypted_secret;
  cfg = { secret: m.push_secret, vapid: { publicKey: m.vapid_public, privateJwk: JSON.parse(m.vapid_private_jwk), subject: m.vapid_subject || 'https://hook-souq.netlify.app' } };
  return cfg;
}

function same(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('method not allowed', { status: 405 });
  let c: Cfg;
  try { c = await config(); } catch (e) { return new Response('config error: ' + String(e).slice(0, 120), { status: 500 }); }
  if (!same(req.headers.get('x-push-secret') || '', c.secret)) return new Response('forbidden', { status: 403 });
  let input: { n: Record<string, unknown>; subs: { endpoint: string; p256dh: string; auth: string }[] };
  try { input = await req.json(); } catch { return new Response('bad json', { status: 400 }); }
  const n = input.n || {};
  const payload = JSON.stringify({ id: n.id, kind: n.kind, title: n.title, body: n.body, route: n.route, params: n.params || {}, tag: n.tag });
  const results = await Promise.all((input.subs || []).map(async (s) => {
    try {
      const r = await sendPush(s, payload, c.vapid, { ttl: 86400, urgency: 'high' });
      if (r.status === 404 || r.status === 410) { await sql`delete from public.push_subscriptions where endpoint = ${s.endpoint}`; return 'gone'; }
      if (r.ok) { await sql`update public.push_subscriptions set last_ok_at = now() where endpoint = ${s.endpoint}`; return 'ok'; }
      return 'error ' + r.status + ' ' + (await r.text()).slice(0, 160);
    } catch (e) { return 'fail ' + String(e).slice(0, 160); }
  }));
  return Response.json({ results });
});
