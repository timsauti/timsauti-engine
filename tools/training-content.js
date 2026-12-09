// Loads Timsauti Training programme content (notes, key points, quiz, slides) from the private vault into the database.
// Content never goes into this public repository. A programme is reloaded only when its files change.
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const ROOT = process.argv[2] || 'vault/training/content';
const API = `https://api.supabase.com/v1/projects/${process.env.PROJECT_REF}/database/query`;
const sql = async (query) => {
  const r = await fetch(API, { method: 'POST', headers: { Authorization: `Bearer ${process.env.SUPABASE_ACCESS_TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ query }) });
  if (!r.ok) throw new Error(`query failed ${r.status}: ${(await r.text()).slice(0, 300)}`);
  return r.json();
};
const q = (s) => { const tag = '$c' + crypto.randomBytes(4).toString('hex') + '$'; return tag + s + tag; };
(async () => {
  const tf = path.join(ROOT, '..', 'test_phones.txt');   // tester phones (owner, 9 Dec): private, never in this repository
  if (fs.existsSync(tf)) { const list = fs.readFileSync(tf, 'utf8').split(/[\s,]+/).map((x) => x.replace(/\D/g, '')).filter((x) => /^254[17]\d{8}$/.test(x)).join(','); await sql(`update public.training_settings set value = '${list}', updated_at = now() where key = 'test_phones'`); console.log('tester phones loaded: ' + list.split(',').filter(Boolean).length); }
  if (!fs.existsSync(ROOT)) { console.log('no training content in the vault'); return; }
  for (const slug of fs.readdirSync(ROOT).filter((d) => fs.statSync(path.join(ROOT, d)).isDirectory())) {
    const dir = path.join(ROOT, slug); const read = (f) => (fs.existsSync(path.join(dir, f)) ? fs.readFileSync(path.join(dir, f)) : null);
    const slides = fs.existsSync(path.join(dir, 'slides')) ? fs.readdirSync(path.join(dir, 'slides')).filter((f) => /\.(jpe?g|png)$/i.test(f)).sort() : [];
    const h = crypto.createHash('sha256'); for (const f of ['full.md', 'points.md', 'quiz.json']) h.update(read(f) ?? ''); for (const f of slides) h.update(fs.readFileSync(path.join(dir, 'slides', f)));
    const hash = h.digest('hex').slice(0, 16); const key = 'content_' + slug;
    const [prog] = await sql(`select p.id, (select value from public.training_settings where key = ${q(key)}) as hash from public.training_programmes p where p.slug = ${q(slug)}`);
    if (!prog) { console.log(`${slug}: programme not found, skipped`); continue; }
    if (prog.hash === hash) { console.log(`${slug}: unchanged`); continue; }
    const pid = prog.id;
    for (const kind of ['full', 'points']) { const b = read(kind + '.md'); if (b) await sql(`insert into public.training_programme_notes (programme_id, kind, body) values ('${pid}', '${kind}', ${q(b.toString().trim())}) on conflict (programme_id, kind) do update set body = excluded.body, updated_at = now()`); }
    const quiz = read('quiz.json');
    if (quiz) {
      const items = JSON.parse(quiz);
      await sql(`delete from public.training_quiz where programme_id = '${pid}'`);
      for (const [i, it] of items.entries()) await sql(`insert into public.training_quiz (programme_id, n, prompt, options, answer) values ('${pid}', ${i + 1}, ${q(it.prompt)}, array[${it.options.map(q).join(',')}], ${Number(it.answer)})`);
    }
    for (const [i, f] of slides.entries()) {
      const b = fs.readFileSync(path.join(dir, 'slides', f)); const mime = /png$/i.test(f) ? 'image/png' : 'image/jpeg';
      await sql(`insert into public.training_slides (programme_id, n, image) values ('${pid}', ${i + 1}, '${'data:' + mime + ';base64,' + b.toString('base64')}') on conflict (programme_id, n) do update set image = excluded.image`);
    }
    if (slides.length) await sql(`delete from public.training_slides where programme_id = '${pid}' and n > ${slides.length}`);
    await sql(`insert into public.training_settings (key, value) values (${q(key)}, '${hash}') on conflict (key) do update set value = excluded.value, updated_at = now()`);
    console.log(`${slug}: loaded notes, ${quiz ? JSON.parse(quiz).length : 0} quiz questions, ${slides.length} slides`);
  }
})().catch((e) => { console.error(e.message); process.exit(1); });
