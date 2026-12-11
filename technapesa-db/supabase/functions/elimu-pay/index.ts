// Sauti ya Elimu paid reports: sends the M-PESA prompt for one report through Paystack (no account needed).
// The amount always comes from the report row (price table), never from the browser.
import { cors, env, json, paystack, service } from '../_shared/paystack.ts';

const kenyan = (raw: string) => {
  const m = String(raw ?? '').replace(/\D/g, '').match(/^(?:254|0)?([17]\d{8})$/);
  return m ? `+254${m[1]}` : null;
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (!env('PAYSTACK_SECRET_KEY')) return json({ error: 'M-PESA payment opens very soon.' }, 503);
  const { ref, phone } = await req.json().catch(() => ({}));
  const msisdn = kenyan(phone);
  if (!msisdn) return json({ error: 'Enter your M-PESA number, for example 0712 345 678.' }, 400);
  const db = service();
  const { data: r } = await db.from('elimu_guidance_reports').select('ref,status,amount_kes,paystack_ref,product').eq('ref', String(ref ?? '').toUpperCase()).maybeSingle();
  if (!r) return json({ error: 'Report not found.' }, 404);
  if (r.status !== 'unpaid') return json({ result: r.status });
  const pref = `${r.ref}-${Date.now().toString(36)}`;
  const p = await paystack('/charge', {
    method: 'POST',
    body: JSON.stringify({ email: `${r.ref.toLowerCase()}@elimu.technapesa.co.ke`, amount: Number(r.amount_kes) * 100, currency: 'KES', reference: pref,
      mobile_money: { phone: msisdn, provider: 'mpesa' }, metadata: { kind: 'elimu_report', report: r.ref, product: r.product } }),
  });
  if (!p.status) return json({ error: `M-PESA could not send the prompt: ${p.message}` }, 502);
  await db.from('elimu_guidance_reports').update({ paystack_ref: pref }).eq('ref', r.ref).eq('status', 'unpaid');
  return json({ ok: true, message: 'Check your phone and enter your M-PESA PIN.' });
});
