// Sauti ya Elimu notes booklets (owner, 13 Dec 2026): free, but only for people with an account.
// A signed in parent or sponsor, or a learner signed in with their PIN, gets a 10 minute private download link.
import { caller, cors, json, service } from '../_shared/paystack.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const { file, token } = await req.json().catch(() => ({}));
  const name = String(file ?? '').split('/').pop() ?? '';
  if (!/^[a-z0-9-]{3,80}\.pdf$/.test(name)) return json({ error: 'Booklet not found.' }, 404);
  const db = service();
  let ok = !!(await caller(req));
  if (!ok && token) {
    const hash = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(String(token))))).map((b) => b.toString(16).padStart(2, '0')).join('');
    const { data } = await db.from('elimu_learner_tokens').select('learner_id').eq('token_hash', hash).gt('expires_at', new Date().toISOString()).maybeSingle();
    ok = !!data;
  }
  if (!ok) return json({ error: 'signin' }, 401);
  const { data, error } = await db.storage.from('elimu-notes').createSignedUrl(name, 600, { download: name });
  if (error || !data?.signedUrl) return json({ error: 'The booklet could not be opened right now. Please try again.' }, 502);
  return json({ url: data.signedUrl });
});
