// Sauti ya Elimu notes booklets by Timsauti for subjects made by the lesson writer (owner, 18 Dec 2026).
// For every finished subject without a booklet: HTML, then PDF with Chrome; uploaded to the private download store,
// and the subject's notes link set so signed in learners and parents can download it.
import fs from 'node:fs'; import path from 'node:path'; import { chromium } from 'playwright';
const VAULT = process.env.VAULT_DIR || 'vault'; const ROOT = path.join(VAULT, 'data/elimu/gen');
const A = (f) => 'data:image/png;base64,' + fs.readFileSync(path.join('agent/assets/book', f)).toString('base64');
const ELIMU = A('elimu.png'), TIMSAUTI = A('timsauti.png');
const esc = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const rt = (s) => esc(s).replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>');
const LET = 'ABCDE';
const NOTE_EN = { tip: ["Mwalimu's tip", 'tip'], mistake: ['Common mistake', 'mis'], life: ['In real life', 'life'], know: ['Did you know?', 'know'] };
const NOTE_SW = { tip: ['Kidokezo cha Mwalimu', 'tip'], mistake: ['Kosa la kawaida', 'mis'], life: ['Katika maisha', 'life'], know: ['Je, wajua?', 'know'] };
const CSS = `@page { size: A4; margin: 16mm 15mm 18mm; }
* { box-sizing: border-box; } body { font-family: Inter, 'Segoe UI', Arial, sans-serif; color: #13221F; font-size: 11pt; line-height: 1.55; margin: 0; }
.foot { position: fixed; bottom: -12mm; left: 0; right: 0; font-size: 8pt; color: #46514E; border-top: 1px solid #ccc; padding-top: 3px; display: flex; justify-content: space-between; }
.cover { height: 255mm; display: flex; flex-direction: column; justify-content: space-between; background: #0F5E5A; color: #fff; padding: 22mm 18mm; border-radius: 6mm; page-break-after: always; }
.cover .brand { display: flex; align-items: center; gap: 12px; } .cover .brand img { width: 64px; height: 64px; border-radius: 14px; background: #fff; }
.cover h1 { font-size: 40pt; line-height: 1.05; margin: 0; } .cover .gold { color: #F2C46D; font-weight: 800; letter-spacing: 3px; font-size: 11pt; }
.cover .band { background: #E0A526; color: #13221F; border-radius: 4mm; padding: 6mm 8mm; font-size: 12pt; }
h2 { font-size: 22pt; color: #0F5E5A; margin: 2mm 0 2mm; line-height: 1.15; } h3 { font-size: 13.5pt; color: #0F5E5A; margin: 5mm 0 2mm; }
.kicker { font-size: 9pt; font-weight: 800; letter-spacing: 1.5px; color: #B7811A; } .goal { background: #F6F4EE; border-radius: 3mm; padding: 2.5mm 4mm; margin: 2mm 0 4mm; }
.lesson { page-break-before: always; } p { margin: 0 0 2.5mm; } ul, ol { margin: 1mm 0 3mm; padding-left: 6mm; }
table { border-collapse: collapse; width: 100%; margin: 3mm 0; font-size: 10pt; page-break-inside: avoid; } th { background: #0F5E5A; color: #fff; text-align: left; padding: 2mm 3mm; } td { padding: 1.6mm 3mm; border-bottom: 1px solid #E6E1D6; } tr:nth-child(odd) td { background: #F6F4EE; }
.ex { border-left: 2mm solid #E0A526; background: #FFFBF1; border-radius: 2mm; padding: 3mm 4mm; margin: 3mm 0; page-break-inside: avoid; } .ex .lab { font-size: 8pt; font-weight: 800; letter-spacing: 1px; color: #B7811A; } .ex .q { font-weight: 700; margin: 1mm 0; }
.ex .ans { background: #E3F4EC; color: #0F4D33; font-weight: 700; border-radius: 2mm; padding: 1.5mm 3mm; margin-top: 1mm; }
figure { margin: 3mm 0; text-align: center; page-break-inside: avoid; } figure img { width: 100%; } figcaption { font-size: 9pt; color: #46514E; }
.note { border-radius: 2mm; padding: 2.5mm 4mm; margin: 3mm 0; page-break-inside: avoid; } .tip { background: #FFF4DC; color: #5C410C; border-left: 2mm solid #E0A526; } .mis { background: #FCE8E6; color: #7A1A14; border-left: 2mm solid #B3261E; } .life { background: #E8F2F1; color: #0A4441; border-left: 2mm solid #0F5E5A; } .know { background: #EEF0FA; color: #27306B; border-left: 2mm solid #4A56A8; }6; }
.words { border: 1px solid #E6E1D6; border-radius: 2mm; padding: 2.5mm 4mm; margin: 3mm 0; page-break-inside: avoid; } .words b:first-child { color: #0F5E5A; }
.practice { border: 0.6mm solid #0F5E5A; border-radius: 3mm; padding: 1mm 4mm 2mm; margin: 4mm 0; } .practice li { margin-bottom: 1.5mm; }
.sum { background: #0F5E5A; color: #fff; border-radius: 3mm; padding: 3mm 5mm; margin: 4mm 0; page-break-inside: avoid; } .sum b { color: #F2C46D; }
.quiz { border: 1px dashed #B7811A; border-radius: 3mm; padding: 1mm 4mm 2mm; margin: 4mm 0; } .quiz h3 { color: #B7811A; } .opts { display: flex; flex-wrap: wrap; gap: 1mm 7mm; font-size: 10pt; color: #2F3B38; } .quiz li { margin-bottom: 2mm; page-break-inside: avoid; }
.src { font-size: 8.5pt; color: #46514E; margin-top: 3mm; } .toc { page-break-after: always; } .toc li { padding: 1.5mm 0; border-bottom: 1px dotted #ccc; font-size: 12pt; }
.answers { page-break-before: always; } .ansblock { page-break-inside: avoid; font-size: 10pt; margin-bottom: 3mm; } .ansblock h3 { font-size: 11.5pt; }

.tbrand { display:flex; align-items:center; justify-content:space-between; gap:10mm; background:#fff; border-radius:4mm; padding:4mm 6mm; color:#13221F; }
.tbrand img { height: 22mm; } .tbrand .t { font-size: 10pt; line-height: 1.4; }
.foot img { height: 4mm; vertical-align: middle; margin-right: 2mm; }`;

const FOOT = `<div style="width:100%;margin:0 15mm;padding-top:2mm;border-top:1px solid #ccc;font-family:Arial,sans-serif;font-size:7.5pt;color:#46514E;display:flex;justify-content:space-between;align-items:center"><span><img src="${TIMSAUTI}" style="height:4mm;vertical-align:middle;margin-right:2mm">© Sauti ya Elimu by Timsauti · sautiyaelimu.co.ke</span><span>Page <span class="pageNumber"></span> of <span class="totalPages"></span></span></div>`;
function build(s, P, Ls, svgDir) {
  const sw = s.subject === 'Kiswahili'; const NOTE = sw ? NOTE_SW : NOTE_EN;
  const T = sw ? { ex: 'MFANO', ans: 'Jibu', words: 'Maneno muhimu', pr: 'Zoezi', sum: 'Muhtasari: kumbuka haya', quiz: 'Jaribio fupi', goal: 'Lengo', lesson: 'SOMO', answers: 'Majibu', contents: 'Yaliyomo' }
                : { ex: 'WORKED EXAMPLE', ans: 'Answer', words: 'Key words', pr: 'Practice exercise', sum: 'Summary: remember this', quiz: 'Quick quiz', goal: 'Goal', lesson: 'LESSON', answers: 'Answers', contents: 'Contents' };
  let body = '', toc = ''; const answers = [];
  for (const L of Ls) {
    let n = 0; const pr = [];
    const html = L.blocks.map((b) => {
      switch (b.t) {
        case 'h': return `<h3>${esc(b.x)}</h3>`;
        case 'p': return `<p>${rt(b.x)}</p>`;
        case 'ul': return `<ul>${[].concat(b.items || []).map((x) => `<li>${rt(x)}</li>`).join('')}</ul>`;
        case 'table': return `<table><tr>${b.head.map((c) => `<th>${esc(c)}</th>`).join('')}</tr>${b.rows.map((r) => `<tr>${r.map((c) => `<td>${esc(c)}</td>`).join('')}</tr>`).join('')}</table>`;
        case 'ex': n++; return `<div class="ex"><div class="lab">${T.ex} ${n}</div><div class="q">${rt(b.title)}</div><ol>${[].concat(b.steps || []).map((x) => `<li>${rt(x)}</li>`).join('')}</ol><div class="ans">${T.ans}: ${rt(b.ans)}</div></div>`;
        case 'fig': { const f = path.join(svgDir, `${s.prefix}-${String(L.n).padStart(2, '0')}.svg`);
          return fs.existsSync(f) ? `<figure><img src="data:image/svg+xml;base64,${fs.readFileSync(f).toString('base64')}" alt="${esc(L.fig_alt)}"><figcaption>${esc(L.fig_cap)}</figcaption></figure>` : ''; }
        case 'note': { const k = NOTE[b.k] || NOTE.tip; return `<div class="note ${k[1]}"><b>${k[0]}:</b> ${rt(b.x)}</div>`; }
        case 'words': return `<div class="words"><b>${T.words}</b>${b.items.map(([w, m]) => `<div><b>${esc(w)}:</b> ${esc(m)}</div>`).join('')}</div>`;
        case 'practice': pr.push(...b.items); return `<div class="practice"><h3>${T.pr} ${L.n}</h3><ol>${b.items.map(([q]) => `<li>${rt(q)}</li>`).join('')}</ol></div>`;
        case 'sum': return `<div class="sum"><b>${T.sum}</b><ul>${b.items.map((x) => `<li>${rt(x)}</li>`).join('')}</ul></div>`;
        default: return '';
      }
    }).join('');
    toc += `<li><span>${sw ? 'Somo' : 'Lesson'} ${L.n}: ${esc(L.title)}</span></li>`;
    const quiz = `<div class="quiz"><h3>${T.quiz} ${L.n}</h3><ol>${L.quiz.map(([q, o]) => `<li>${rt(q)}<div class="opts">${o.map((x, i) => `<span>${LET[i]}. ${esc(x)}</span>`).join('')}</div></li>`).join('')}</ol></div>`;
    answers.push({ n: L.n, title: L.title, pr, quiz: L.quiz.map(([, o, a, e]) => `${LET[a]}. ${o[a]}: ${e}`) });
    body += `<section class="lesson"><div class="kicker">${s.grade.toUpperCase()} · ${s.subject.toUpperCase()} · ${T.lesson} ${L.n}</div><h2>${esc(L.title)}</h2><div class="goal"><b>${T.goal}:</b> ${esc(L.obj)}</div>${html}${quiz}<div class="src">${sw ? 'Inafuata' : 'Follows the'} ${esc(L.src)}.</div></section>`;
  }
  const ans = answers.map((a) => `<div class="ansblock"><h3>${sw ? 'Somo' : 'Lesson'} ${a.n}: ${esc(a.title)}</h3>${a.pr.length ? `<b>${T.pr}</b><ol>${a.pr.map(([, x]) => `<li>${rt(x)}</li>`).join('')}</ol>` : ''}<b>${T.quiz}</b><ol>${a.quiz.map((x) => `<li>${esc(x)}</li>`).join('')}</ol></div>`).join('');
  return `<!doctype html><html><head><meta charset="utf-8"><title>${s.grade} ${s.subject} Notes | Sauti ya Elimu by Timsauti</title><style>${CSS}</style></head><body>

<div class="cover"><div class="brand"><img src="${ELIMU}"><div><div style="font-size:20pt;font-weight:800">Sauti ya <span style="color:#F2C46D">Elimu</span></div><div style="font-size:10pt;opacity:.85">by Timsauti</div></div></div>
<div><div class="gold">${s.grade.toUpperCase()} · ${sw ? 'NOTI KAMILI' : 'FULL NOTES'}</div><h1>${s.subject}</h1><p style="font-size:14pt;margin-top:6mm;max-width:150mm">${sw ? 'Noti zilizo wazi, mifano, michoro, mazoezi na majaribio, pamoja na majibu yote mwishoni. Zimeandikwa kufuata mtaala wa KICD.' : `Clear notes, worked examples, diagrams, practice exercises and quizzes, with all the answers at the back. Written to follow the KICD ${s.grade} curriculum design.`}</p></div>
<div><div class="band" style="margin-bottom:5mm"><b>${Ls.length} ${sw ? 'masomo' : 'lessons'}</b> · ${sw ? 'Jifunze bure zaidi' : 'Learn more free'} at <b>sautiyaelimu.co.ke</b>: online quizzes, the Daily Challenge and revision papers.</div>
<div class="tbrand"><img src="${TIMSAUTI}"><div class="t"><b>Brought to you by Timsauti Ltd</b><br>Training, communication and learning solutions, Machakos, Kenya.</div></div></div></div>
<div class="toc"><h2>${T.contents}</h2><ol style="list-style:none;padding:0">${toc}<li><span>${T.answers}</span></li></ol></div>
${body}
<section class="answers"><h2>${T.answers}</h2>${ans}</section></body></html>`;
}

const queue = JSON.parse(fs.readFileSync(path.join(ROOT, 'queue.json'), 'utf8'));
const only = process.env.ONLY ? process.env.ONLY.split(',') : null;
fs.mkdirSync('books', { recursive: true });
const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {}); const made = [];
for (const s of queue) {
  const d = path.join(ROOT, s.slug);
  if (!fs.existsSync(path.join(d, 'migration.sql'))) continue;
  if (only ? !only.includes(s.slug) : fs.existsSync(path.join(d, 'book.done'))) continue;
  const P = JSON.parse(fs.readFileSync(path.join(d, 'plan.json'), 'utf8'));
  const Ls = P.lessons.map((l) => JSON.parse(fs.readFileSync(path.join(d, 'lessons', String(l.n).padStart(2, '0') + '.json'), 'utf8')));
  let html; try { html = build(s, P, Ls, path.join(d, 'svg')); } catch (e) { console.log('SKIP', s.slug, String(e.message).slice(0, 120)); continue; }   // one bad lesson never stops the other booklets (31 Dec 2026)
  const page = await browser.newPage(); await page.setContent(html, { waitUntil: 'load' });
  await page.pdf({ path: `books/${s.slug}.pdf`, format: 'A4', printBackground: true, displayHeaderFooter: true, headerTemplate: '<span></span>', footerTemplate: FOOT, margin: { top: '16mm', bottom: '18mm', left: '15mm', right: '15mm' } });
  await page.close(); made.push(s.slug); console.log('BOOK', s.slug, Ls.length, 'lessons', Math.round(fs.statSync(`books/${s.slug}.pdf`).size / 1024), 'KB');
}
await browser.close();
fs.writeFileSync('books/made.txt', made.join('\n'));
