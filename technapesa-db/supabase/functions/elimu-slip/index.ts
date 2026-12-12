// Sauti ya Elimu: reads a photographed or PDF KJSEA (or KCSE) results slip and returns the results for the parent to confirm.
// Nothing is saved here; the parent checks every value before the analysis runs.
import { cors, env, json } from '../_shared/paystack.ts';

const MODELS = ['gemini-flash-latest', 'gemini-flash-lite-latest', 'gemini-3.5-flash'];
const LEVELS = ['EE1', 'EE2', 'ME1', 'ME2', 'AE1', 'AE2', 'BE1', 'BE2'];
const AREAS = ['english', 'kiswahili', 'mathematics', 'integrated_science', 'agriculture', 'social_studies', 'pre_technical', 'creative_arts', 'religious'];

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (!env('GEMINI_API_KEY')) return json({ error: 'Reading slips is not available right now. Please type the results.' }, 503);
  const { data, mime } = await req.json().catch(() => ({}));
  const type = String(mime || '');
  if (!/^(image\/(jpeg|png|webp|heic|heif)|application\/pdf)$/.test(type)) return json({ error: 'Please upload a photo or a PDF of the results slip.' }, 400);
  const b64 = String(data || '');
  if (b64.length < 2000 || b64.length > 9_000_000) return json({ error: 'That file is too small or larger than 6 MB.' }, 400);
  const prompt = `This is a Kenyan KJSEA (Kenya Junior School Education Assessment) results slip. Read ONLY what is printed. Return JSON:
{"name":"learner's name as printed","year":2026,"levels":{"english":"","kiswahili":"","mathematics":"","integrated_science":"","agriculture":"","social_studies":"","pre_technical":"","creative_arts":"","religious":""},"pathways":{"stem":null,"social":null,"arts":null},"readable":true}
Levels must be one of EE1 EE2 ME1 ME2 AE1 AE2 BE1 BE2, or empty if not printed. Kiswahili includes Kenya Sign Language; religious is CRE, IRE or HRE; creative_arts is Creative Arts and Sports; pre_technical is Pre-Technical Studies. Pathway indicators are the three pathway scores from 0 to 75 (STEM, Social Sciences, Arts and Sports Science), or null if not printed. If the image is not a results slip or is unreadable, set "readable": false. Never guess a value.`;
  for (const m of MODELS) {
    try {
      const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, {
        method: 'POST', signal: AbortSignal.timeout(35000), headers: { 'content-type': 'application/json', 'x-goog-api-key': env('GEMINI_API_KEY') },
        body: JSON.stringify({ contents: [{ role: 'user', parts: [{ inline_data: { mime_type: type, data: b64 } }, { text: prompt }] }], generationConfig: { temperature: 0, responseMimeType: 'application/json' } }),
      });
      if (!r.ok) continue;
      const j = await r.json();
      const v = JSON.parse((j.candidates?.[0]?.content?.parts ?? []).map((x: { text?: string }) => x.text ?? '').join(''));
      if (!v || v.readable === false) return json({ error: 'We could not read that slip. Try a clearer photo in good light, or type the results.' }, 422);
      const levels: Record<string, string> = {};
      for (const a of AREAS) { const x = String(v.levels?.[a] ?? '').toUpperCase().replace(/\s/g, ''); if (LEVELS.includes(x)) levels[a] = x; }
      const pw = (x: unknown) => { const n = Number(x); return Number.isFinite(n) && n >= 0 && n <= 75 && x !== null && x !== '' ? n : ''; };
      return json({ name: String(v.name ?? '').slice(0, 80), year: Number(v.year) || null, levels, pathways: { stem: pw(v.pathways?.stem), social: pw(v.pathways?.social), arts: pw(v.pathways?.arts) } });
    } catch { /* next model */ }
  }
  return json({ error: 'The slip could not be read right now. Please try again or type the results.' }, 502);
});
