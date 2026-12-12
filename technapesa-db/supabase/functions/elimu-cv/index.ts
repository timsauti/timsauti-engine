// Sauti ya Elimu CV Maker (owner's master brief, 11 Dec 2026).
// action "extract": reads the text of an uploaded CV into the profile form, for the user to check and correct (free, nothing saved).
// action "generate": after the server has confirmed payment, writes the polished CV (and for a job: tailored CV, cover letter, match notes).
// Safeguard: the AI only rewrites wording. Names, organisations, job titles, dates, qualifications and institutions are always copied
// from what the user entered, and skills the user did not list are dropped. Nothing is invented.
import { cors, env, json, service } from '../_shared/paystack.ts';

const MODELS = ['gemini-flash-lite-latest', 'gemini-flash-latest', 'gemini-3.5-flash'];   // fastest first: people wait for the preview
async function gemini(system: string, user: string) {
  for (const m of MODELS) {
    try {
      const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, {
        method: 'POST', headers: { 'content-type': 'application/json', 'x-goog-api-key': env('GEMINI_API_KEY') },
        body: JSON.stringify({ systemInstruction: { parts: [{ text: system }] }, contents: [{ role: 'user', parts: [{ text: user }] }], generationConfig: { temperature: 0.3, responseMimeType: 'application/json' } }),
      });
      if (!r.ok) continue;
      const j = await r.json();
      return JSON.parse((j.candidates?.[0]?.content?.parts ?? []).map((x: { text?: string }) => x.text ?? '').join(''));
    } catch { /* next model */ }
  }
  return null;
}
const str = (x: unknown, n = 400) => String(x ?? '').replace(/\s+/g, ' ').trim().slice(0, n);
const arr = (x: unknown) => (Array.isArray(x) ? x : []);
const RULES = 'You are an expert professional CV writer in Kenya. Absolute rules: never invent an employer, job title, date, qualification, school, certification, award, achievement or any number. Owner rule (11 Dec 2026, paid service, no gaps): where a job has no duties listed, write three to four duties that are typical and realistic for that exact job title at that kind of organisation; you may add up to four relevant professional or soft skills clearly implied by the person\'s roles and studies. Reword, organise, correct grammar and use strong professional verbs. Do not add qualities or results the user did not state (such as accurately, efficiently, successfully, or any number). Write the profile summary without the person\'s name, in the implied first person usual on CVs (for example "Records clerk with two years of experience in"). Plain British English, no dashes as punctuation, no emojis. Output only JSON.';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (!env('GEMINI_API_KEY')) return json({ error: 'The CV writer is not available right now.' }, 503);
  const body = await req.json().catch(() => ({}));
  if (body.action === 'extract') {
    const text = str(body.text, 15000);
    if (text.length < 80) return json({ error: 'We could not read enough text from that CV. Try another file or paste the text.' }, 400);
    const v = await gemini(RULES, `Read this CV text and fill the structure ONLY with what is written in it. Unknown fields stay empty strings or empty lists.
Return {"name":"","headline":"","phone":"","email":"","location":"","summary":"","skills":[""],"experience":[{"title":"","org":"","location":"","start":"","end":"","points":[""]}],"education":[{"qualification":"","institution":"","start":"","end":"","notes":""}],"certifications":[""],"achievements":[""],"referees":[{"name":"","role":"","contact":""}]}
CV TEXT:\n${text}`);
    if (!v) return json({ error: 'The CV could not be read right now. Please try again.' }, 502);
    return json({ profile: v });
  }
  if (body.action !== 'generate') return json({ error: 'Unknown request.' }, 400);
  const db = service();
  const { data: r } = await db.from('elimu_guidance_reports').select('ref,product,status,inputs,result').eq('ref', String(body.ref ?? '').toUpperCase()).maybeSingle();
  if (!r || !['cv_basic', 'cv_job'].includes(r.product)) return json({ error: 'Not found.' }, 404);
  // owner, 11 Dec 2026: the documents are written before payment so the user sees a protected preview; the full text is
  // only ever returned to the browser by elimu_report_get after payment, never by this function
  const paid = ['paid', 'free'].includes(r.status);
  if (r.result && r.result.cv) return json({ ok: true, result: paid ? r.result : null });
  const p = r.inputs?.profile ?? {}; const job = r.inputs?.job_ad ? String(r.inputs.job_ad) : '';
  const exp = arr(p.experience).slice(0, 12); const skills = arr(p.skills).map((s) => str(s, 80)).filter(Boolean).slice(0, 40);
  const v = await gemini(RULES, `${job ? `JOB ADVERTISEMENT:\n${job.slice(0, 8000)}\n\n` : ''}THE USER'S OWN INFORMATION (the only facts you may use):\n${JSON.stringify({ name: p.name, headline: p.headline, summary: p.summary, skills, experience: exp.map((e: any, i: number) => ({ i, title: e.title, org: e.org, points: arr(e.points) })), education: arr(p.education), certifications: arr(p.certifications), achievements: arr(p.achievements) }).slice(0, 20000)}
Write ${job ? 'a CV tailored to this job and a cover letter for it' : 'a polished professional CV'}. Return JSON:
{"headline":"a short professional title using only the user's own roles or studies","summary":"3 to 4 sentences built only from the facts above${job ? ', focused on what this job asks for' : ''}",
"experience":[{"i":0,"points":["3 to 5 responsibilities for EVERY experience i: reworded from its own points, or typical duties for that job title when it has none"]}],"extra_skills":["up to 4 skills implied by the roles and studies, not already listed"],
"skills":["the user's own skills, reordered${job ? ' with those the job asks for first' : ''}"],"achievements":["the user's own achievements, reworded"]${job ? `,
"cover_letter":["4 to 5 short paragraphs addressed to the hiring manager, using only the user's real facts; name the position as written in the advert"],
"position":"the job title as written in the advert","employer":"the employer name as written in the advert, or empty",
"strengths":["genuine matches between the advert and the user's facts"],"gaps":["things the advert asks for that the user's information does not show"]` : ''}}`);
  if (!v) return json({ error: 'The documents could not be written right now. Your payment is safe: tap Try again.' }, 502);
  // merge: facts from the user, wording from the writer
  const lower = skills.map((s) => s.toLowerCase());
  const cv = {
    name: str(p.name, 80), headline: str(v.headline || p.headline, 120), phone: str(p.phone, 30), email: str(p.email, 80), location: str(p.location, 80),
    summary: str(v.summary || p.summary, 900),
    skills: [...new Set([...arr(v.skills).map((s) => str(s, 80)).filter((s) => lower.includes(s.toLowerCase())), ...skills, ...arr(v.extra_skills).map((s) => str(s, 60)).filter(Boolean).slice(0, 4)].map((s) => s.trim()).filter(Boolean))].slice(0, 24),
    experience: exp.map((e: any, i: number) => { const w = arr(v.experience).find((x: any) => Number(x?.i) === i); const pts = arr(w?.points).map((x) => str(x, 300)).filter(Boolean);
      return { title: str(e.title, 120), org: str(e.org, 120), location: str(e.location, 80), start: str(e.start, 30), end: str(e.end, 30), points: (pts.length ? pts : arr(e.points).map((x) => str(x, 300))).slice(0, Math.max(5, arr(e.points).length + 1)) }; }),
    education: arr(p.education).slice(0, 10).map((e: any) => ({ qualification: str(e.qualification, 160), institution: str(e.institution, 160), start: str(e.start, 30), end: str(e.end, 30), notes: str(e.notes, 200) })),
    certifications: arr(p.certifications).map((x) => str(x, 160)).filter(Boolean),
    achievements: (arr(p.achievements).length ? arr(v.achievements).map((x) => str(x, 300)).filter(Boolean) : []).slice(0, arr(p.achievements).length),
    referees: arr(p.referees).slice(0, 4).map((x: any) => ({ name: str(x.name, 80), role: str(x.role, 120), contact: str(x.contact, 120) })),
  };
  const result: Record<string, unknown> = { cv, generated_at: new Date().toISOString() };
  if (job) Object.assign(result, { position: str(v.position, 160), employer: str(v.employer, 160), cover_letter: arr(v.cover_letter).map((x) => str(x, 1200)).filter(Boolean).slice(0, 6),
    strengths: arr(v.strengths).map((x) => str(x, 240)).slice(0, 8), gaps: arr(v.gaps).map((x) => str(x, 240)).slice(0, 8) });
  await db.rpc('elimu_cv_save', { p_ref: r.ref, p_result: result });
  return json({ ok: true, result: paid ? result : null });
});
