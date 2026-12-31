// Sauti ya Elimu teacher planning documents (owner, 25 Dec 2026: free CBC schemes of work and lesson plans for teachers).
// For each subject: an editable Word scheme of work for the year (three terms) and a lesson plan for every sub-strand,
// built only from the subject's own lessons on the site. Output: data/elimu/plans/<slug>/{scheme.docx,lesson-plans.docx,plan.json}.
import fs from 'node:fs'; import path from 'node:path';

const VAULT = process.env.VAULT_DIR || 'vault';
const ROOT = path.join(VAULT, 'data/elimu/plans');
const KEYS = [process.env.KEY_A, process.env.KEY_B, process.env.KEY_C, process.env.KEY_D, process.env.KEY_E].filter(Boolean);
const WRITE_MODELS = ['gemini-flash-latest', 'gemini-3.5-flash', 'gemini-3-flash-preview', 'gemini-flash-lite-latest'];   // a Gemma model (own free allowance) is added at start, found from the model list (31 Dec 2026), so schemes keep going when the lesson writer has used the rest (31 Dec 2026)
const CHECK_MODELS = ['gemini-flash-lite-latest', 'gemini-flash-latest'];
const BUDGET_MS = Number(process.env.BUDGET_MIN || 50) * 60000; const T0 = Date.now();
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
const rd = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } };
const wr = (f, x) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, typeof x === 'string' ? x : JSON.stringify(x, null, 1)); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let keyAt = 0; const dead = new Set(); const hits = {};

function firstJson(t) {
  const a = t.search(/[[{]/); if (a < 0) throw new Error('no json');
  let d = 0, q = false, e = false;
  for (let i = a; i < t.length; i++) { const c = t[i];
    if (q) { if (e) e = false; else if (c === '\\') e = true; else if (c === '"') q = false; continue; }
    if (c === '"') q = true; else if (c === '{' || c === '[') d++; else if (c === '}' || c === ']') { if (--d === 0) return JSON.parse(t.slice(a, i + 1)); }
  }
  throw new Error('unfinished json');
}
// find the largest Gemma model this key can use; it has its own free daily allowance, separate from the Gemini models the lesson writer uses up
try { const lm = await (await fetch('https://generativelanguage.googleapis.com/v1beta/models?pageSize=200', { headers: { 'x-goog-api-key': KEYS[0] } })).json();
  const g = (lm.models || []).map((m) => m.name.replace('models/', '')).filter((n) => /^gemma-\d/.test(n) && /-it$/.test(n) && !/-e\d+b/.test(n))
    .sort((a, b) => (parseFloat((b.match(/(\d+)b-it$/) || [])[1]) || 0) - (parseFloat((a.match(/(\d+)b-it$/) || [])[1]) || 0));
  console.log('gemma models:', g.slice(0, 4).join(', ')); if (g[0]) { WRITE_MODELS.push(g[0]); CHECK_MODELS.push(g[0]); } } catch (e) { console.log('model list failed'); }
async function gemini(prompt, { models = WRITE_MODELS, json = true, search = false, temp = 0.4 } = {}) {
  for (let round = 0; round < 3; round++) {
    for (const m of models) for (let k = 0; k < KEYS.length; k++) {
      const key = KEYS[(keyAt + k) % KEYS.length]; if (dead.has(m + key)) continue;
      try {
        const body = { contents: [{ role: 'user', parts: [{ text: prompt }] }], generationConfig: { temperature: temp, ...(json && !search && !m.startsWith('gemma') ? { responseMimeType: 'application/json' } : {}) } };
        if (search) body.tools = [{ google_search: {} }];
        const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, { method: 'POST', signal: AbortSignal.timeout(180000),
          headers: { 'content-type': 'application/json', 'x-goog-api-key': key }, body: JSON.stringify(body) });
        if (!r.ok) log("model", m, "key", (keyAt + k) % KEYS.length, "status", r.status, ((await r.clone().text()).match(/quotaId[^,]*|PerDay|PerMinute/g) || []).join(" ").replace(/\s+/g, ' '));
        if (r.status === 429) {   // a per minute limit clears in a minute; a daily one does not
          const t = await r.clone().text(); if (search || /PerDay/i.test(t) || (hits[m + key] = (hits[m + key] || 0) + 1) > 1) { dead.add(m + key); continue; }
          await sleep(65000); k--; continue;
        }
        if (r.status === 404 || r.status === 400) { dead.add(m + key); continue; }
        if (!r.ok) continue;
        const j = await r.json(); const t = (j.candidates?.[0]?.content?.parts ?? []).map((p) => p.text ?? '').join('');
        if (!t) continue;
        keyAt = (keyAt + 1) % KEYS.length;
        if (!json) return t;
        return firstJson(t);   // 18 Dec: the lite model adds text after its JSON; read only the first complete JSON value
      } catch (e) { log('model error', m, String(e.message).slice(0, 80)); }
    }
    if (dead.size >= models.length * KEYS.length) throw new Error('QUOTA');
    await sleep(20000);
  }
  throw new Error('no answer');
}

// ---------- writing rules ----------
const clean = (s) => String(s ?? '').replace(/\s[\u2014\u2013]\s/g, ", ").replace(/[\u2014\u2013]/g, ' to ').replace(/\bwhether or not\b/gi, 'even if').replace(/\bwhether\b/gi, 'if')
  .replace(/\btestaments?\b/gi, (w, o, str) => (/(Old|New)\s$/i.test(str.slice(0, o)) ? w : 'proof')).replace(/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/gu, '').replace(/\s{2,}/g, ' ').trim();
const deep = (x) => (typeof x === 'string' ? clean(x) : Array.isArray(x) ? x.map(deep) : x && typeof x === 'object' ? Object.fromEntries(Object.entries(x).map(([k, v]) => [k, k === 'svg' ? v : deep(v)])) : x);


import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);
const D = require('docx');
const TERMS = [['Term 1', 12], ['Term 2', 12], ['Term 3', 8]];
const perWeek = (s) => (/mathematics|english/i.test(s.name) ? 5 : /science|kiswahili|social|technical|technology/i.test(s.name) ? 4 : 3);

async function planChunk(s, ls) {
  const kis = /kiswahili/i.test(s.slug);
  const r = await gemini(`You are an experienced Kenyan CBC teacher preparing official planning documents for ${s.grade} ${s.name}.
${kis ? 'Write everything in standard Kiswahili.' : 'Write in clear British English.'} Use ONLY the content of these lessons from the learners' notes:
${ls.map((l) => `Lesson ${l.n}: ${l.t}. Objective: ${l.o}. Notes: ${l.b}`).join('\n')}
For EACH lesson above return one entry, in the same order. Use the CBC strand and sub-strand names that match the lesson (the lesson title is normally the sub-strand). No dashes, never the words "whether" or "testament".
Return JSON {"items":[{"n":1,"strand":"...","substrand":"...","lessons":3,"focus":["what the learner should be able to do by the end of lesson 1, starting with a verb", "lesson 2 ...", "lesson 3 ..."],"outcomes":["identify ...", "...", "..."],"kiq":"one key inquiry question","experiences":["learner centred activity", "...", "..."],"resources":["...","..."],"assessment":["oral questions","written exercise", "..."],"competencies":"core competencies developed","values":"values","pcis":"pertinent and contemporary issues","links":"links to other learning areas","plan":{"outcomes":["a) ...","b) ...","c) ..."],"organisation":"whole class, groups or pairs, and how","intro":"5 minutes: ...","steps":["Step 1 (10 minutes): ...","Step 2 (10 minutes): ...","Step 3 (10 minutes): ..."],"conclusion":"5 minutes: ...","extended":"extended activity at home or in the community"}}]}
"lessons" is how many lessons this sub-strand needs (2 to 8, with ${perWeek(s)} lessons a week); "focus" has exactly that many items, one per lesson, each different. "outcomes" are the sub-strand outcomes, each starting with a verb (no "By the end of" wording).`, { temp: 0.4 });
  return deep(r).items || [];
}

const B = (t, o = {}) => new D.TextRun({ text: String(t || ''), font: 'Calibri', size: o.size || 18, bold: !!o.bold, color: o.color });
const P = (t, o = {}) => new D.Paragraph({ children: [B(t, o)], spacing: { after: o.after ?? 40 }, alignment: o.center ? D.AlignmentType.CENTER : undefined });
const cell = (content, o = {}) => new D.TableCell({ children: (Array.isArray(content) ? content : [content]).map((c) => (typeof c === 'string' ? P(c, o) : c)), shading: o.fill ? { fill: o.fill } : undefined, width: o.w ? { size: o.w, type: D.WidthType.PERCENTAGE } : undefined, columnSpan: o.span });
const TEAL = '0B5E55', GOLD = 'E0B23A';
const brand = (s, what) => ({ headers: { default: new D.Header({ children: [new D.Paragraph({ alignment: D.AlignmentType.RIGHT, children: [B('Sauti ya Elimu  |  sautiyaelimu.co.ke', { color: TEAL, bold: true, size: 16 })] })] }) },
  footers: { default: new D.Footer({ children: [new D.Paragraph({ alignment: D.AlignmentType.CENTER, children: [B(`${s.grade} ${s.name}  |  ${what}  |  Free for teachers from Sauti ya Elimu, powered by Timsauti. Written to the KICD curriculum designs; adapt to your class.`, { size: 14, color: '666666' })] })] }) } });

function schemeDoc(s, items) {
  const per = perWeek(s); const sections = []; let i = 0, left = items.length ? items[0].lessons : 0, done = 0;
  for (const [term, weeks] of TERMS) {
    const head = ['Week', 'Lesson', 'Strand', 'Sub-strand', 'Specific learning outcomes', 'Key inquiry question', 'Learning experiences', 'Learning resources', 'Assessment', 'Reflection']; const W = [5, 5, 9, 11, 19, 11, 15, 10, 10, 5];
    const rows = [new D.TableRow({ tableHeader: true, children: head.map((h, x) => cell(h, { bold: true, color: 'FFFFFF', fill: TEAL, size: 16, w: W[x] })) })];
    for (let w = 1; w <= weeks && i < items.length; w++) for (let l = 1; l <= per && i < items.length; l++) {
      const it = items[i]; const k = it.lessons - left; const first = k === 0; const f = (it.focus || [])[k] || (it.outcomes || [])[k % Math.max(1, (it.outcomes || []).length)] || it.substrand;
      const c = (v, x) => cell(v, { w: W[x] });
      rows.push(new D.TableRow({ children: [c(String(w), 0), c(String(l), 1), c(it.strand, 2), c(it.substrand + (it.lessons > 1 ? ` (${k + 1} of ${it.lessons})` : ''), 3),
        c(['By the end of the lesson, the learner should be able to ' + f.replace(/^[A-Z]/, (m) => m.toLowerCase()).replace(/\.$/, '') + '.'], 4), c(first ? it.kiq : '', 5), c(first ? it.experiences : [(it.experiences || [])[k % Math.max(1, (it.experiences || []).length)] || 'Guided practice'], 6),
        c(first ? (it.resources || []).join(', ') : '', 7), c(k === it.lessons - 1 ? (it.assessment || []).join(', ') : 'Oral questions, observation', 8), c('', 9)] }));
      if (--left === 0) { i++; left = i < items.length ? items[i].lessons : 0; }
    }
    if (rows.length > 1) sections.push({ properties: { page: { size: { orientation: D.PageOrientation.LANDSCAPE } } }, ...brand(s, 'Scheme of work'), children: [
      P(`${s.grade.toUpperCase()} ${s.name.toUpperCase()} SCHEME OF WORK: ${term.toUpperCase()}`, { bold: true, size: 26, color: TEAL, center: true, after: 80 }),
      P('School: ____________________   Teacher: ____________________   Year: ________   Lessons per week: ' + per, { size: 18, center: true, after: 160 }),
      new D.Table({ width: { size: 100, type: D.WidthType.PERCENTAGE }, rows })] });
  }
  return new D.Document({ creator: 'Sauti ya Elimu', title: `${s.grade} ${s.name} Scheme of Work`, sections });
}
function plansDoc(s, items) {
  const kids = [];
  items.forEach((it, k) => {
    const p = it.plan || {}; const row = (a, b) => new D.TableRow({ children: [cell(a, { bold: true, fill: 'EAF3F1', w: 28 }), cell(b, { w: 72 })] });
    kids.push(P(`LESSON PLAN ${k + 1}: ${it.substrand}`, { bold: true, size: 26, color: TEAL, after: 80 }),
      new D.Table({ width: { size: 100, type: D.WidthType.PERCENTAGE }, rows: [
        row('School', ''), row('Grade and learning area', `${s.grade} ${s.name}`), row('Date and time', ''), row('Roll', 'Boys: ____   Girls: ____   Total: ____'),
        row('Strand', it.strand), row('Sub-strand', it.substrand),
        row('Specific learning outcomes', ['By the end of the lesson, the learner should be able to:', ...(p.outcomes || []).map((o) => String(o).replace(/^By the end of the (sub strand|sub-strand|lesson),? the learner should be able to:?\s*/i, ''))]),
        row('Key inquiry question', it.kiq), row('Learning resources', (it.resources || []).join(', ')), row('Organisation of learning', p.organisation || ''),
        row('Core competencies', it.competencies || ''), row('Values', it.values || ''), row('Pertinent and contemporary issues', it.pcis || ''), row('Link to other learning areas', it.links || ''),
        row('Introduction', p.intro || ''), row('Lesson development', p.steps || []), row('Conclusion', p.conclusion || ''), row('Extended activity', p.extended || ''),
        row('Reflection on the lesson', ['', '', '']) ] }),
      new D.Paragraph({ children: [], pageBreakBefore: k < items.length - 1 }));
  });
  return new D.Document({ creator: 'Sauti ya Elimu', title: `${s.grade} ${s.name} Lesson Plans`, sections: [{ ...brand(s, 'Lesson plans'), children: [
    P(`${s.grade.toUpperCase()} ${s.name.toUpperCase()} LESSON PLANS`, { bold: true, size: 30, color: TEAL, center: true, after: 60 }),
    P('One plan for every sub-strand, ready to adapt for your class. Learner notes, quizzes and revision papers for each lesson are free on sautiyaelimu.co.ke.', { size: 18, center: true, after: 200 }), ...kids] }] });
}

const want = (process.env.SUBJECTS || '').split(',').map((x) => x.trim()).filter(Boolean);
const SHARD = Number(process.env.SHARD || 0), SHARDS = Number(process.env.SHARDS || 1);   // parallel jobs split the subjects (owner wants them done fast, 26 Dec)
// owner, 30 Dec 2026: schemes first. A subject the lesson writer has planned but not yet published is schemed from its plan.
const GEN = path.join(VAULT, 'data/elimu/gen'); const known = new Set(rd(path.join(ROOT, 'subjects.json'), []).map((x) => x.slug));
const fromPlans = rd(path.join(GEN, 'queue.json'), []).filter((q) => !known.has(q.slug) && fs.existsSync(path.join(GEN, q.slug, 'plan.json'))).map((q) => ({ slug: q.slug, name: q.subject, grade: q.grade, stage: q.stage,
  lessons: rd(path.join(GEN, q.slug, 'plan.json'), { lessons: [] }).lessons.map((l) => ({ n: l.n, t: l.title, o: `By the end of this lesson, the learner should be able to: ${l.outline}`, b: `Sub strand ${l.substrand}. ${l.outline}` })) }));
const subjects = [...rd(path.join(ROOT, 'subjects.json'), []), ...fromPlans].filter((s) => (!want.length && /^(Grade |Form 4)/.test(s.grade)) || want.includes(s.slug))   // CBC grades and the last 8-4-4 Form 4 class (owner, 26 Dec)
  .filter((s) => want.length || !fs.existsSync(path.join(ROOT, s.slug, 'plan.json'))).filter((s, i) => i % SHARDS === SHARD);
keyAt = SHARD;
const STATUS = path.join(ROOT, SHARDS > 1 ? `status-${SHARD}.json` : 'status.json'); const status = rd(STATUS, { done: {} });
for (const s of subjects) {
  if (Date.now() - T0 > BUDGET_MS) { log('budget used'); break; }
  if (status.done[s.slug] && !want.length) continue;
  try {
    log('planning', s.slug); const items = [];
    for (let k = 0; k < s.lessons.length; k += 6) { const got = await planChunk(s, s.lessons.slice(k, k + 6)); if (got.length !== Math.min(6, s.lessons.length - k)) throw new Error('chunk returned ' + got.length); got.forEach((g, q) => { g.n = s.lessons[k + q].n; }); items.push(...got); }
    items.forEach((it) => { it.lessons = Math.max(2, Math.min(8, Number(it.lessons) || 3)); });
    const dir = path.join(ROOT, s.slug); fs.mkdirSync(dir, { recursive: true }); wr(path.join(dir, 'plan.json'), items);
    fs.writeFileSync(path.join(dir, 'scheme.docx'), await D.Packer.toBuffer(schemeDoc(s, items)));
    fs.writeFileSync(path.join(dir, 'lesson-plans.docx'), await D.Packer.toBuffer(plansDoc(s, items)));
    status.done[s.slug] = new Date().toISOString(); log('PLANS DONE', s.slug);
  } catch (e) { log('stopped:', s.slug, String(e.message).slice(0, 160)); if (e.message === 'QUOTA') break; }
  wr(STATUS, status);
}
