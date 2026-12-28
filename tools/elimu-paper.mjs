// Sauti ya Elimu revision paper writer (owner, 22 Dec 2026: "revision papers for each subject").
// One paper per subject that has lessons and no paper yet (list exported to data/elimu/papers/subjects.json).
// Section A: 20 multiple choice (1 mark each). Section B: 5 structured questions (4 marks each). 40 marks, with a marking scheme.
// A second model answers every multiple choice question on its own; any disagreement is rewritten, and a paper that still
// disagrees waits for the next run. When a paper passes, migration.sql is written for the coordinator to test and deploy.
import fs from 'node:fs'; import path from 'node:path';

const VAULT = process.env.VAULT_DIR || 'vault';
const ROOT = path.join(VAULT, 'data/elimu/papers');
// owner, 28 Dec 2026: Term 1 2027 papers. PAPER_SET=t1-2027 writes a second paper per subject from the Term 1 share of the lessons
// (12 of the 32 school weeks, the same split as the teacher schemes), kept in its own folder and status file.
const SET = process.env.PAPER_SET || ''; const OUT = SET ? path.join(ROOT, SET) : ROOT; const T1 = SET === 't1-2027';
const SUF = T1 ? 'T127' : '01'; const term = (s) => (T1 ? { ...s, lessons: s.lessons.slice(0, Math.max(4, Math.ceil(s.lessons.length * 12 / 32))) } : s);
const KEYS = [process.env.KEY_A, process.env.KEY_B, process.env.KEY_C, process.env.KEY_D, process.env.KEY_E].filter(Boolean);
const WRITE_MODELS = ['gemini-flash-latest', 'gemini-3.5-flash', 'gemini-3-flash-preview', 'gemini-flash-lite-latest'];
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


// ---------- SQL ----------
const tag = (s, b) => { let t = '$' + b + '$', k = 0; while (s.includes(t)) t = '$' + b + (++k) + '$'; return t; };
const q = (s) => { if (s == null) return 'null'; s = String(s); const t = tag(s, 't'); return `${t}${s}${t}`; };

const ORDER = ['Grade 9', 'Grade 10', 'Grade 8', 'Grade 7', 'Grade 6', 'Grade 5', 'Grade 4', 'Form 4'];
function codeFor(s, used) {
  const g = s.slug.match(/^(grade|form)-(\d+)-(.*)$/); const pre = (g[1] === 'form' ? 'F' : 'G') + g[2];
  const words = g[3].split('-').filter((w) => !['and', 'of', 'the'].includes(w));
  let ab = (words.length > 1 ? words.map((w) => w[0]).join('') : words[0].slice(0, 3)).toUpperCase();
  let c = `SYE-${pre}-${ab}-${SUF}`, k = 2; while (used.has(c)) c = `SYE-${pre}-${ab}${k++}-${SUF}`; used.add(c); return c;
}
const minutesFor = (g) => (/Grade [4-6]/.test(g) ? 60 : /Grade [7-9]/.test(g) ? 75 : 90);

function valid(p) {
  const A = p.sectionA || [], B = p.sectionB || [];
  if (A.length !== 20 || B.length !== 5) return 'needs 20 in A and 5 in B';
  for (const x of A) if (!x.prompt || !Array.isArray(x.options) || x.options.length !== 4 || !(x.answer >= 0 && x.answer <= 3) || !x.why) return 'bad multiple choice item';
  for (const x of B) if (!x.prompt || !(x.marks >= 2 && x.marks <= 6) || !x.scheme) return 'bad structured item';
  if (B.reduce((a, x) => a + x.marks, 0) !== 20) return 'section B must total 20 marks';
  return '';
}

async function writePaper(s) {
  const kis = /kiswahili/i.test(s.slug); const topics = s.lessons.map((l) => `${l.n}. ${l.t}: ${l.o} ${l.b}`.slice(0, 520)).join('\n');
  const p = await gemini(`You are an experienced Kenyan CBC examiner setting ${T1 ? 'an end of Term 1 (2027) revision paper' : 'a revision paper'} for ${s.grade} ${s.name} learners on Sauti ya Elimu.
${kis ? 'Write the WHOLE paper, options and marking scheme in standard Kiswahili.' : 'Write in clear British English suited to the learners\' age.'}
Use ONLY the content of these lessons the learners have studied (do not test anything outside them), and spread the questions across them:
${topics}

Rules: every question has exactly one correct answer; no trick questions; no questions that need a picture or diagram; no dashes; never use the words "whether" or "testament"; Kenyan names, places and shillings where useful; facts must be correct.
Section A: exactly 20 multiple choice questions, 4 options each, 1 mark each. Vary the position of the correct option.
Section B: exactly 5 structured questions worth 4 marks each (a question may have parts (a) and (b)); give a marking scheme showing what earns each mark.
Return JSON: {"title":"a short theme for the paper, e.g. Numbers, Measurement and Geometry","sectionA":[{"prompt":"...","options":["...","...","...","..."],"answer":0,"why":"one short line explaining the correct answer"}],"sectionB":[{"prompt":"...","marks":4,"scheme":"..."}]}`, { temp: 0.5 });
  return deep(p);
}
async function check(s, p) {
  const items = p.sectionA.map((x, i) => `${i + 1}. ${x.prompt}\n${x.options.map((o, j) => `   ${j}) ${o}`).join('\n')}`).join('\n');
  const r = await gemini(`You are checking a ${s.grade} ${s.name} revision paper. Answer each multiple choice question yourself, carefully. If a question has no correct option or more than one correct option, say so.
${items}
Return JSON {"answers":[{"n":1,"answer":0,"problem":""}]} with one entry per question, answer being the index of the correct option.`, { models: CHECK_MODELS, temp: 0 });
  const bad = []; for (const a of r.answers || []) { const x = p.sectionA[a.n - 1]; if (x && (a.problem || Number(a.answer) !== x.answer)) bad.push(a.n); }
  return bad;
}
async function fix(s, p, bad) {
  const r = await gemini(`These multiple choice questions in a ${s.grade} ${s.name} revision paper were found to be wrong or unclear: ${bad.map((n) => JSON.stringify(p.sectionA[n - 1])).join('\n')}
Write a fresh replacement for each, on the same topic, with exactly one correct option. ${/kiswahili/i.test(s.slug) ? 'In Kiswahili.' : ''} Return JSON {"items":[{"prompt":"...","options":["...","...","...","..."],"answer":0,"why":"..."}]} in the same order.`, { temp: 0.3 });
  (deep(r).items || []).forEach((x, i) => { if (bad[i]) p.sectionA[bad[i] - 1] = x; });
}
function sql(s, p, code) {
  const title = `${s.grade} ${s.name} ${T1 ? 'Term 1 2027 Revision Paper' : 'Revision Paper 1'}: ${p.title}`.slice(0, 160);
  const ins = `Answer all the questions. Section A: choose the correct answer. Section B: answer in the spaces provided and show your working where needed.`;
  const src = `Sauti ya Elimu ${T1 ? 'Term 1 2027 ' : ''}revision paper based on the ${s.grade} ${s.name} lessons (KICD curriculum design)`.slice(0, 200);
  const ex = `(select id from public.elimu_exams where code = ${q(code)})`;
  let o = `-- ${title}\ninsert into public.elimu_exams (subject_id, code, title, minutes, instructions, total_marks, status, source) values\n((select id from public.elimu_subjects where slug = ${q(s.slug)}), ${q(code)}, ${q(title)}, ${minutesFor(s.grade)}, ${q(ins)}, 40, 'published', ${q(src)});\n`;
  const item = (sec, n, x, opts) => `insert into public.elimu_exam_items (exam_id, section, number, prompt, options, marks) values\n(${ex}, '${sec}', ${n}, ${q(x.prompt)}, ${opts ? `array[${x.options.map(q).join(', ')}]::text[]` : 'null'}, ${opts ? 1 : x.marks});\n`
    + `insert into public.elimu_exam_keys (item_id, answer, scheme) values\n((select i.id from public.elimu_exam_items i join public.elimu_exams x on x.id = i.exam_id where x.code = ${q(code)} and i.number = ${n}), ${opts ? x.answer : 'null'}, ${q(String(opts ? x.why : x.scheme).slice(0, 2000))});\n`;
  // owner, 22 Dec: the writer put most answers in option B; shuffle each question's options (fixed by code and number) so answers spread evenly
  const rnd = (seed) => { let h = 2166136261; for (const c of seed) h = Math.imul(h ^ c.charCodeAt(0), 16777619) >>> 0; return () => ((h = Math.imul(h ^ (h >>> 15), 2246822507) >>> 0) % 1000) / 1000; };
  p.sectionA.forEach((x, i) => { const r = rnd(code + ':' + i); const ord = [0, 1, 2, 3].sort(() => r() - 0.5);
    x = { ...x, options: ord.map((k) => x.options[k]), answer: ord.indexOf(x.answer) }; o += item('A', i + 1, x, true); });
  p.sectionB.forEach((x, i) => { o += item('B', 21 + i, x, false); });
  return o;
}

const subjects = rd(path.join(ROOT, 'subjects.json'), []).map(term).sort((a, b) => ORDER.indexOf(a.grade) - ORDER.indexOf(b.grade));
const status = rd(path.join(OUT, 'status.json'), { papers: {} }); status.wrote_this_run = 0;
const used = new Set(Object.values(status.papers).map((x) => x.code).filter(Boolean));
for (const s of subjects) {
  if (Date.now() - T0 > BUDGET_MS) { log('budget used'); break; }
  const st = status.papers[s.slug] || (status.papers[s.slug] = { code: codeFor(s, used), done: false, tries: 0 });
  if (st.done) continue;
  const dir = path.join(OUT, s.slug);
  try {
    log('writing', s.slug); st.tries++;
    let p = await writePaper(s); let v = valid(p); if (v) { p = await writePaper(s); v = valid(p); } if (v) throw new Error(v);
    let bad = await check(s, p); if (bad.length) { log('fixing', bad.join(',')); await fix(s, p, bad); if (valid(p)) throw new Error(valid(p)); bad = await check(s, p); }
    if (bad.length) { wr(path.join(dir, 'draft.json'), p); throw new Error('checker still disagrees on ' + bad.join(',')); }
    wr(path.join(dir, 'paper.json'), p); wr(path.join(dir, 'migration.sql'), sql(s, p, st.code));
    st.done = true; st.at = new Date().toISOString(); status.wrote_this_run++; log('PAPER DONE', s.slug, st.code);
  } catch (e) { st.error = String(e.message).slice(0, 160); log('stopped:', s.slug, st.error); if (e.message === 'QUOTA') break; }
  wr(path.join(OUT, 'status.json'), status);
}
status.left = subjects.filter((s) => !(status.papers[s.slug] || {}).done).length;
wr(path.join(OUT, 'status.json'), status); log('papers left', status.left);
