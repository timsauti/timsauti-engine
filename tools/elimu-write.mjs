// Sauti ya Elimu lesson writer (owner, 17 Dec 2026: finish Grades 4 to 6, then 10 to 12, with the free Gemini keys).
// Resumable: every plan, lesson and diagram is saved in the vault under data/elimu/gen/<slug>/ as soon as it is written,
// so each run continues where the last one stopped. A second model checks every quiz and practice answer.
// When a subject is complete, it writes migration.sql for the coordinator to test and deploy.
import fs from 'node:fs'; import path from 'node:path';

const VAULT = process.env.VAULT_DIR || 'vault';
const ROOT = path.join(VAULT, 'data/elimu/gen');
const KEYS = [process.env.KEY_A, process.env.KEY_B, process.env.KEY_C, process.env.KEY_D, process.env.KEY_E].filter(Boolean);
const WRITE_MODELS = ['gemini-flash-latest', 'gemini-3.5-flash', 'gemini-3-flash-preview', 'gemini-flash-lite-latest'];
const CHECK_MODELS = ['gemini-flash-lite-latest', 'gemini-flash-latest'];
const BUDGET_MS = Number(process.env.BUDGET_MIN || 50) * 60000; const T0 = Date.now();
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
const rd = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } };
const wr = (f, x) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, typeof x === 'string' ? x : JSON.stringify(x, null, 1)); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// owner, 30 Dec 2026 ("fasten the entire speed"): parallel jobs, each starting on its own key and taking every SHARDS-th subject
const SHARD = Number(process.env.SHARD || 0), SHARDS = Number(process.env.SHARDS || 1);
let keyAt = SHARD; const dead = new Set(); const hits = {};

function firstJson(t) {
  const a = t.search(/[[{]/); if (a < 0) throw new Error('no json');
  let d = 0, q = false, e = false;
  for (let i = a; i < t.length; i++) { const c = t[i];
    if (q) { if (e) e = false; else if (c === '\\') e = true; else if (c === '"') q = false; continue; }
    if (c === '"') q = true; else if (c === '{' || c === '[') d++; else if (c === '}' || c === ']') { if (--d === 0) return JSON.parse(t.slice(a, i + 1)); }
  }
  throw new Error('unfinished json');
}
async function gemini(prompt, { models = WRITE_MODELS, json = true, search = false, temp = 0.4 } = {}) {
  for (let round = 0; round < 3; round++) {
    for (const m of models) for (let k = 0; k < KEYS.length; k++) {
      const key = KEYS[(keyAt + k) % KEYS.length]; if (dead.has(m + key)) continue;
      try {
        const body = { contents: [{ role: 'user', parts: [{ text: prompt }] }], generationConfig: { temperature: temp, ...(json && !search ? { responseMimeType: 'application/json' } : {}) } };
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

// 2 Jan 2027: 32 diagrams had broken code and showed as blank pictures, so the drawing must be well formed
function svgFault(svg) {
  const s = svg.trim(); const st = []; let at = 0;
  if (/&(?!(amp|lt|gt|quot|apos|#\d+|#x[\da-f]+);)/i.test(s)) return 'use &amp; for the and sign, and plain characters instead of named entities';
  for (const m of s.matchAll(/<!--[\s\S]*?-->|<(\/?)([a-zA-Z][\w:-]*)((?:\s+[\w:-]+\s*=\s*(?:"[^"<]*"|'[^'<]*'))*)\s*(\/?)>/g)) {
    if (s.slice(at, m.index).includes('<')) return 'broken tag near ' + s.slice(at, at + 60);
    at = m.index + m[0].length; if (!m[2]) continue;
    if (m[1]) { if (st.pop() !== m[2]) return 'wrong closing tag ' + m[2]; continue; }
    const names = [...m[3].matchAll(/([\w:-]+)\s*=\s*(?:"[^"]*"|'[^']*')/g)].map((x) => x[1]); if (new Set(names).size !== names.length) return 'the same attribute twice in ' + m[2];
    if (!m[4]) st.push(m[2]);
  }
  if (s.slice(at).includes('<')) return 'broken tag near the end'; if (st.length) return 'unclosed ' + st.pop();
  return /^<svg[^>]*xmlns\s*=\s*["']http:\/\/www\.w3\.org\/2000\/svg["']/.test(s) ? '' : 'svg needs xmlns="http://www.w3.org/2000/svg"';
}

// 2 Jan 2027: some tables and lists came back as {"table": {...}} with no "t", so they went missing on the page. Put them in the right shape.
const TYPES = ['p', 'h', 'ul', 'table', 'ex', 'fig', 'note', 'words', 'practice', 'sum', 'lang'];
function fixBlock(b) {
  if (!b || typeof b !== 'object') return b;
  let t = b.t, v;
  if (!TYPES.includes(t)) { const k = Object.keys(b).filter((x) => TYPES.includes(x)); if (k.length !== 1) return b; t = k[0]; }
  v = b[t] ?? (b.data && typeof b.data === 'object' ? b.data : undefined);
  let o = { ...b, t }; delete o[t]; delete o.data;
  if (t === 'table' && Array.isArray(v)) o = { t, head: v[0], rows: v.slice(1) };
  else if (Array.isArray(v)) o.items = v;
  else if (v && typeof v === 'object') o = { ...o, ...v, t };
  else if (typeof v === 'string' && o.x == null) o.x = v;
  if (['ul', 'words', 'practice', 'sum'].includes(t) && !Array.isArray(o.items) && Array.isArray(o.x)) { o.items = o.x; delete o.x; }
  if (['p', 'h'].includes(t) && typeof o.x !== 'string') { const y = o.p ?? o.h; if (typeof y === 'string') o = { t, x: y }; }
  if (t === 'ex' && typeof o.steps === 'string') o.steps = [o.steps];
  if (t === 'note' && !o.k) o.k = 'tip';
  return o;
}
const blockFault = (x) => (!TYPES.includes(x?.t) ? 'every block needs a valid "t"'
  : ['ul', 'words', 'practice', 'sum'].includes(x.t) && !Array.isArray(x.items) ? x.t + ' needs items'
  : ['words', 'practice'].includes(x.t) && !x.items.every((i) => Array.isArray(i) && i.length === 2) ? x.t + ' items must be pairs'
  : ['p', 'h', 'note', 'lang'].includes(x.t) && typeof x.x !== 'string' ? x.t + ' needs x'
  : x.t === 'table' && (!Array.isArray(x.head) || !Array.isArray(x.rows)) ? 'table needs head and rows'
  : x.t === 'ex' && (!Array.isArray(x.steps) || !x.title || x.ans == null) ? 'ex needs title, steps and ans' : '');

function validate(L, sw) {
  const e = []; const b = L.blocks ?? [];
  const n = (t) => b.filter((x) => x.t === t).length;
  if (!L.title || L.title.length > 120) e.push('title');
  if (!L.obj || L.obj.length > 300) e.push('objective');
  if (sw && b[0]?.t !== 'lang') e.push('first block must be {t:lang,x:sw}');
  const first = b.find((x) => x.t !== 'lang'); if (first?.t !== 'p') e.push('first teaching block must be p');
  if (n('h') < 3) e.push('at least 3 h sections'); if (n('ex') < 2) e.push('at least 2 ex');
  if (n('note') < 1) e.push('a note'); if (n('fig') !== 1) e.push('exactly one fig');
  const w = b.find((x) => x.t === 'words'); if (!w || w.items?.length < 4) e.push('words 4+');
  const pr = b.find((x) => x.t === 'practice'); if (!pr || pr.items?.length !== 8) e.push('practice exactly 8');
  const sm = b.find((x) => x.t === 'sum'); if (!sm || sm.items?.length !== 4) e.push('sum exactly 4');
  if (!Array.isArray(L.quiz) || L.quiz.length !== 5) e.push('quiz exactly 5');
  for (const q of L.quiz ?? []) if (!Array.isArray(q) || q.length !== 4 || q[1]?.length !== 4 || new Set(q[1]).size !== 4 || !(q[2] >= 0 && q[2] <= 3)) { e.push('quiz item shape'); break; }
  for (const x of b) if (x.t === 'note' && !['tip', 'mistake', 'life', 'know'].includes(x.k)) { e.push('note k'); break; }
  for (const x of b) if (x.t === 'table' && (!Array.isArray(x.head) || !x.rows?.every((r) => r.length === x.head.length))) { e.push('table shape'); break; }
  for (const x of b) { const f = blockFault(x); if (f) { e.push(f); break; } }
  const svg = String(L.svg ?? '');
  if (!/^<svg[\s\S]*<\/svg>\s*$/.test(svg.trim()) || /<script|href\s*=\s*["']http|<image|<foreignObject/i.test(svg) || svg.length > 40000) e.push('svg');
  const bad = svgFault(svg); if (bad) e.push('svg is not valid XML: ' + bad);
  if (/[\u2014\u2013]|\swhether\s/i.test(JSON.stringify(b))) e.push('dashes or whether');
  return e;
}

const FORMAT = `Return ONE JSON object:
{"title": "...", "obj": "one sentence objective", "quiz": [["question", ["A","B","C","D"], correctIndex0to3, "short explanation"] x5],
 "svg": "<svg ...>...</svg>", "fig_alt": "what the diagram shows", "fig_cap": "one line caption",
 "blocks": [ ... ] }
Block types (use these exact shapes):
{"t":"p","x":"paragraph, **bold** allowed"} {"t":"h","x":"section heading"} {"t":"ul","items":["..."]}
{"t":"table","head":["..",".."],"rows":[["..",".."]]} {"t":"ex","title":"Example 1: ...","steps":["step","step"],"ans":"final answer"}
{"t":"fig"} (put exactly one, where the diagram belongs; it is filled from svg, fig_alt and fig_cap)
{"t":"note","k":"tip|mistake|life|know","x":"..."} {"t":"words","items":[["word","meaning"]]} {"t":"practice","items":[["question","answer"]]} {"t":"sum","items":["point"]}
Every lesson MUST have: an intro p first; 3 or more h sections with real teaching; tables where useful; 2 or more ex worked examples with clear steps
(Mathematics and Science: 3 or more with full working); at least one note; words with 4 or more items; practice with exactly 8 pairs; sum with exactly 4 points;
quiz of exactly 5 questions, 4 distinct options each. The svg: a clear, simple teaching diagram for this lesson, viewBox="0 0 640 400", white background,
flat colours (teal #086057, gold #E3AD27, grey #6B7A77, light #E9F4F2), labelled with <text> in font-family Arial, font-size 16 or more, nothing outside the viewBox,
no images, no scripts, no links. Correct labels only.
Writing rules: no dashes or hyphens joining clauses (write "to" for ranges); never use the words "whether" or "testament"; no emojis; original wording;
Kenyan contexts (shillings, counties, local crops, names like Wanjiru, Otieno, Mutua, Achieng, Kiprono, Amina); every fact correct; if unsure leave it out.`;

const level = (g) => (/Grade [456]$/.test(g) ? `Learners are about ${Number(g.slice(6)) + 5} years old: short sentences, simple everyday words, friendly tone, very concrete examples.`
  : /Grade 1[012]/.test(g) ? 'Learners are in Senior School (about 15 to 18): precise subject vocabulary and exam style questions, KNEC standard.'
  : /^Form 4$/.test(g) ? 'Learners are the final 8-4-4 KCSE candidates of 2027 (about 17 to 19). This is the old 8-4-4 syllabus, NOT CBC: never mention strands, competencies or grades. Use exact KCSE subject vocabulary, write the points the way KNEC marking schemes award them, and set practice questions in KCSE style with marks in brackets. Never claim a question is from a real past paper.' : '');
const unit = (g) => (g === 'Form 4' ? 'topic' : 'sub strand');

const PLANQ = (s) => `From your knowledge of the KICD rationalised curriculum design for ${s.grade} ${s.subject} in Kenya, plan 12 to 22 lessons, one per sub strand, in curriculum order. Reply ONLY JSON {"design": "KICD ${s.grade} ${s.subject} curriculum design", "lessons": [{"n":1,"title":"...","substrand":"1.1 ...","outline":"content and learning outcomes"}]}`;
async function plan(s) {
  const f = path.join(ROOT, s.slug, 'plan.json'); const have = rd(f, null); if (have) return have;
  log('planning', s.slug);
  const t = await gemini(`Find the official KICD rationalised curriculum design (2024 or latest) for ${s.grade} ${s.subject} in Kenya (Competency Based Curriculum).
List its strands and sub strands with the main content and specific learning outcomes of each. Then plan lessons for a free online learning platform:
one lesson per sub strand (split a very large sub strand in two, merge tiny ones), 12 to 22 lessons in curriculum order.
Reply with ONLY JSON: {"design": "exact name of the curriculum design document", "lessons": [{"n": 1, "title": "...", "substrand": "1.1 ...", "outline": "content and learning outcomes to cover"}]}`,
    { search: true, json: true, temp: 0.2 }).catch((e) => { log('search plan failed, planning without web search:', e.message); dead.clear(); return gemini(PLANQ(s), { json: true, temp: 0.2 }); });
  if (!Array.isArray(t.lessons) || t.lessons.length < 8) throw new Error('plan too short for ' + s.slug);
  t.lessons = t.lessons.slice(0, 24).map((l, i) => ({ ...l, n: i + 1 })); wr(f, t); return t;
}

async function lesson(s, P, l) {
  const f = path.join(ROOT, s.slug, 'lessons', String(l.n).padStart(2, '0') + '.json'); if (fs.existsSync(f)) return rd(f, null);
  const sw = s.subject === 'Kiswahili';
  let fb = '';
  const tries = s.grade === 'Form 4' ? 5 : 3;   // KCSE candidates: more attempts to get every answer past the checker (2 Jan 2027)
  for (let a = 0; a < tries; a++) {
    log('writing', s.slug, l.n, a ? `retry ${a}: ${fb.slice(0, 80)}` : '');
    let L = await gemini(`You are an experienced Kenyan ${s.subject} teacher writing one complete lesson for Sauti ya Elimu, a free learning site for needy learners.
${s.grade} ${s.subject}, lesson ${l.n} of ${P.lessons.length}: "${l.title}". Curriculum: ${P.design}, ${unit(s.grade)} ${l.substrand}. Cover: ${l.outline}
${level(s.grade)} A learner must be able to learn the whole ${unit(s.grade)} section from this lesson alone, with no textbook.
${sw ? 'Write EVERYTHING in Kiswahili sanifu. The first block must be {"t":"lang","x":"sw"}, then the intro p.' : ''}
${FORMAT}${fb ? '\nYour previous attempt had these problems, fix them: ' + fb : ''}`, { temp: 0.5 });
    L = deep(L); L.blocks = (Array.isArray(L.blocks) ? L.blocks : []).map(fixBlock); if (sw && L.blocks?.[0]?.t !== 'lang') L.blocks = [{ t: 'lang', x: 'sw' }, ...(L.blocks ?? [])];
    const errs = validate(L, sw); if (errs.length) { fb = errs.join('; '); continue; }
    // independent answer check
    const chk = await gemini(`You are checking a ${s.grade} ${s.subject} lesson for a Kenyan learning site. For each quiz question say if the marked answer is the single correct one,
and for each practice item if the answer is correct. Reply JSON {"quiz":[true|false x${L.quiz.length}],"practice":[true|false x8],"problems":"short note of any wrong fact in the lesson, or empty"}.
QUIZ: ${JSON.stringify(L.quiz.map((q) => ({ q: q[0], options: q[1], marked: q[1][q[2]] })))}
PRACTICE: ${JSON.stringify(L.blocks.find((x) => x.t === 'practice').items)}
LESSON TEXT: ${JSON.stringify(L.blocks.filter((x) => x.t !== 'practice')).slice(0, 12000)}`, { models: CHECK_MODELS, temp: 0 });
    const bad = (chk.quiz ?? []).map((ok, i) => (ok === false ? 'quiz ' + (i + 1) : '')).concat((chk.practice ?? []).map((ok, i) => (ok === false ? 'practice ' + (i + 1) : ''))).filter(Boolean);
    if (bad.length || (chk.problems && String(chk.problems).trim().length > 5)) { fb = `checker found wrong answers in ${bad.join(', ') || 'text'}: ${chk.problems ?? ''}`; if (a < tries - 1) continue; L.review = fb; }
    L.n = l.n; L.src = `${P.design}, ${s.subject === 'Kiswahili' && s.grade === 'Form 4' ? 'mada' : unit(s.grade)}: ${l.substrand}`; wr(f, L); return L;
  }
  throw new Error(`lesson ${s.slug} ${l.n} failed: ${fb}`);
}

// ---------- SQL for the coordinator ----------
// owner, 20 Dec: maths text can contain $j$ or $t$ (variables), so pick a quote tag the text does not contain
const tag = (s, b) => { let t = '$' + b + '$', k = 0; while (s.includes(t)) t = '$' + b + (++k) + '$'; return t; };
const q = (s) => { if (s == null) return 'null'; s = String(s); const t = tag(s, 't'); return `${t}${s}${t}`; };
const j = (x) => { const s = JSON.stringify(x); const t = tag(s, 'j'); return `${t}${s}${t}`; };
function sql(s, P, Ls) {
  const out = [`-- Sauti ya Elimu: ${s.grade} ${s.subject} (${Ls.length} lessons), written with the lesson writer from ${P.design}. Machine checked; spot checks by the owner.`,
    `insert into public.elimu_subjects (stage, grade, name, slug, sort) values ('${s.stage}', ${q(s.grade)}, ${q(s.subject)}, '${s.slug}', ${s.sort}) on conflict (slug) do nothing;`,
    `delete from public.elimu_lessons where is_sample and subject_id = (select id from public.elimu_subjects where slug = '${s.slug}');`];
  for (const L of Ls) {
    const blocks = L.blocks.map(fixBlock).map((b) => (b.t === 'fig' ? { t: 'fig', src: `/elimu/d/${s.prefix}-${String(L.n).padStart(2, '0')}.svg`, alt: L.fig_alt || L.title, cap: L.fig_cap || '' } : b));
    const intro = blocks.find((b) => b.t === 'p')?.x ?? L.obj;
    out.push(`insert into public.elimu_lessons (subject_id, number, title, objective, body, minutes, status, is_sample, author_name, source, content) values
((select id from public.elimu_subjects where slug = '${s.slug}'), ${L.n}, ${q(L.title)}, ${q(L.obj)}, ${q(intro)}, 20, 'published', false, 'Sauti ya Elimu', ${q(L.src)}, ${j(blocks)}) on conflict do nothing;`);
    L.quiz.forEach(([prompt, options, answer, expl], i) => out.push(`insert into public.elimu_questions (lesson_id, sort, prompt, options, answer, explanation) values
((select l.id from public.elimu_lessons l join public.elimu_subjects s on s.id = l.subject_id where s.slug = '${s.slug}' and l.number = ${L.n}), ${i + 1}, ${q(prompt)}, array[${options.map(q).join(', ')}]::text[], ${answer}, ${q(expl)});`));
  }
  return out.join('\n') + '\n';
}

// ---------- main ----------
log('keys', KEYS.length, 'A', !!process.env.KEY_A, 'B', !!process.env.KEY_B);
const queue = rd(path.join(ROOT, 'queue.json'), []).filter((s, i) => i % SHARDS === SHARD).filter((s) => !s.hold);   // hold: queued but not written until the official design is confirmed (Grade 12, 31 Dec 2026)
let wrote = 0;
try {
  // owner, 30 Dec 2026: "the schemes can be done first": plan every subject before writing lessons, so schemes can start at once
  for (const s of queue) { if (Date.now() - T0 > BUDGET_MS) throw new Error('TIME'); if (!fs.existsSync(path.join(ROOT, s.slug, 'migration.sql'))) await plan(s); }
  for (const s of queue) {
    if (fs.existsSync(path.join(ROOT, s.slug, 'migration.sql'))) continue;
    const P = await plan(s); const Ls = [];
    for (const l of P.lessons) {
      if (Date.now() - T0 > BUDGET_MS) throw new Error('TIME');
      const had = fs.existsSync(path.join(ROOT, s.slug, 'lessons', String(l.n).padStart(2, '0') + '.json'));
      const L = await lesson(s, P, l); Ls.push(L); if (!had) wrote++;
      wr(path.join(ROOT, s.slug, 'svg', `${s.prefix}-${String(l.n).padStart(2, '0')}.svg`), L.svg);
    }
    wr(path.join(ROOT, s.slug, 'migration.sql'), sql(s, P, Ls));
    log('SUBJECT DONE', s.slug, Ls.length, 'lessons', Ls.filter((x) => x.review).length, 'flagged for review');
  }
  log('ALL DONE');
} catch (e) { log('stopped:', String(e.message).slice(0, 200)); }
const st = queue.map((s) => { const d = path.join(ROOT, s.slug); const n = fs.existsSync(path.join(d, 'lessons')) ? fs.readdirSync(path.join(d, 'lessons')).length : 0;
  return { slug: s.slug, lessons: n, planned: rd(path.join(d, 'plan.json'), { lessons: [] }).lessons.length, done: fs.existsSync(path.join(d, 'migration.sql')) }; });
wr(path.join(ROOT, SHARDS > 1 ? `status-${SHARD}.json` : 'status.json'), { at: new Date().toISOString(), wrote_this_run: wrote, subjects: st });
log('STATUS', JSON.stringify(st.map((x) => `${x.slug}:${x.lessons}/${x.planned}${x.done ? ' done' : ''}`)));
