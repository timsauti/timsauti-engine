// Sauti ya Elimu paid reports: asks Paystack if the latest M-PESA payment for a report went through, and unlocks it if so.
import { cors, env, json, paystack, service } from '../_shared/paystack.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (!env('PAYSTACK_SECRET_KEY')) return json({ result: 'unpaid' });
  const { ref } = await req.json().catch(() => ({}));
  const db = service();
  const { data: r } = await db.from('elimu_guidance_reports').select('ref,status,paystack_ref').eq('ref', String(ref ?? '').toUpperCase()).maybeSingle();
  if (!r) return json({ error: 'Report not found.' }, 404);
  if (r.status !== 'unpaid' || !r.paystack_ref) return json({ result: r.status });
  const v = await paystack(`/transaction/verify/${encodeURIComponent(r.paystack_ref)}`);
  if (!v.status || !v.data) return json({ result: 'unpaid' });
  const st = String(v.data.status);
  if (st !== 'success') return json({ result: ['failed', 'abandoned', 'reversed'].includes(st) ? 'failed' : 'unpaid' });
  const { data } = await db.rpc('elimu_report_paid', { p_ref: r.ref, p_status: st, p_amount_minor: Number(v.data.amount ?? 0), p_currency: String(v.data.currency ?? ''), p_paystack_ref: r.paystack_ref });
  return json({ result: String(data ?? 'unpaid') });
});
