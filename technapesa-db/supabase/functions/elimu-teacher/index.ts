// Sauti ya Elimu teacher documents (owner, 26 Dec 2026): paid editable Word through an M-PESA prompt (Paystack). No account needed.
// action 'prices' | 'order' {product, subject, school, phone} | 'check' {ref, subject}. Amounts always come from the database.
import { cors, env, json, paystack, service } from '../_shared/paystack.ts';

const kenyan = (raw: string) => { const m = String(raw ?? '').replace(/\D/g, '').match(/^(?:254|0)?([17]\d{8})$/); return m ? `+254${m[1]}` : null; };

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const b = await req.json().catch(() => ({}));
  const db = service();
  if (b.action === 'prices') {
    const { data } = await db.from('elimu_prices').select('product,amount_kes,active').like('product', 'teacher_%');
    return json({ prices: Object.fromEntries((data ?? []).filter((p) => p.active).map((p) => [p.product, p.amount_kes])), live: !!env('PAYSTACK_SECRET_KEY') });
  }
  if (b.action === 'order') {
    if (!env('PAYSTACK_SECRET_KEY')) return json({ error: 'M-PESA payment opens very soon.' }, 503);
    const msisdn = kenyan(b.phone); if (!msisdn) return json({ error: 'Enter your M-PESA number, for example 0712 345 678.' }, 400);
    const { data: o, error } = await db.rpc('elimu_teacher_order', { p_product: String(b.product ?? ''), p_subject: String(b.subject ?? ''), p_school: String(b.school ?? '') });
    if (error || !o) return json({ error: error?.message?.includes('school') ? 'Enter the school name.' : 'Could not start the order. Please try again.' }, 400);
    const pref = `${o.ref}-${Date.now().toString(36)}`;
    const p = await paystack('/charge', { method: 'POST', body: JSON.stringify({ email: `${o.ref.toLowerCase()}@elimu.technapesa.co.ke`, amount: Number(o.amount) * 100, currency: 'KES', reference: pref,
      mobile_money: { phone: msisdn, provider: 'mpesa' }, metadata: { kind: 'elimu_teacher', order: o.ref, product: b.product } }) });
    if (!p.status) return json({ error: `M-PESA could not send the prompt: ${p.message}` }, 502);
    await db.from('elimu_teacher_orders').update({ paystack_ref: pref }).eq('ref', o.ref).eq('status', 'unpaid');
    return json({ ok: true, ref: o.ref, amount: o.amount, message: 'Check your phone and enter your M-PESA PIN.' });
  }
  if (b.action === 'check') {
    const ref = String(b.ref ?? '').toUpperCase().trim();
    const { data: r } = await db.from('elimu_teacher_orders').select('ref,status,paystack_ref').eq('ref', ref).maybeSingle();
    if (!r) return json({ ok: false, why: 'Code not found.' });
    if (r.status === 'unpaid' && r.paystack_ref && env('PAYSTACK_SECRET_KEY')) {
      const v = await paystack(`/transaction/verify/${encodeURIComponent(r.paystack_ref)}`);
      if (v.status && v.data) {
        const st = String(v.data.status);
        if (st === 'success') await db.rpc('elimu_teacher_paid', { p_ref: ref, p_status: st, p_amount_minor: Number(v.data.amount ?? 0), p_currency: String(v.data.currency ?? ''), p_paystack_ref: r.paystack_ref });
        else if (['failed', 'abandoned', 'reversed'].includes(st)) return json({ ok: false, why: 'failed' });
      }
    }
    const { data } = await db.rpc('elimu_teacher_access', { p_ref: ref, p_subject: String(b.subject ?? '') });
    return json(data ?? { ok: false, why: 'unpaid' });
  }
  return json({ error: 'unknown action' }, 400);
});
