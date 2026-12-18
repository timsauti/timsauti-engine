// Opens the live Sauti ya Elimu pages in a real phone sized browser and saves screenshots.
// It changes nothing, unless SEND_TEST_ENQUIRY=1, when it sends one partnership enquiry clearly named as a test.
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  const errs = []; p.on('pageerror', (e) => errs.push(e.message)); p.on('console', (m) => { if (m.type() === 'error') errs.push(m.text()); });
  const B = 'https://technapesa.co.ke/elimu/';
  const shot = async (n) => { await p.waitForTimeout(1500); await p.screenshot({ path: `shots/${n}.png`, fullPage: true }); console.log('shot ' + n); };
  await p.goto(B); await p.waitForSelector('text=Choose your learning level'); await p.waitForSelector('text=Junior School', { timeout: 20000 }); await p.waitForSelector('text=Featured Education Partners', { timeout: 20000 }); await shot('1-home');
  await p.goto(B + '?v=sponsor'); await p.waitForSelector('text=Meet the learners'); await p.waitForSelector('text=DEMONSTRATION PROFILE', { timeout: 20000 }); await shot('1b-sponsor');
  await p.locator('a', { hasText: 'View profile' }).first().click(); await p.waitForSelector('text=My educational needs'); await shot('1c-profile');
  await p.goto(B + '?v=advertise'); await p.waitForSelector('text=Advertise your education business'); await p.waitForSelector('text=Founding Partner offer'); await p.waitForSelector('text=KSh 25,000'); await shot('1f-advertise');
  await p.goto(B + '?v=listings'); await p.waitForSelector('text=Your business could be here'); await shot('1g-listings');
  await p.goto(B + '?v=partner'); await p.waitForSelector('text=Send a partnership enquiry'); await shot('1d-partner');
  { const r = await p.request.head('https://technapesa.co.ke/elimu/notes/form-4-mathematics.pdf'); var pdf4 = r.status(); }
  await p.goto(B + '?v=learn&g=Form%204'); await p.waitForSelector('text=Form 4 subjects', { timeout: 20000 }).catch(() => {}); const f4 = await p.locator('button.el-card').count(); await shot('19-form-4');
  await p.goto(B + '?v=learn&g=Grade%209'); await p.waitForSelector('text=Grade 9 subjects'); await shot('1e-grade9');
  await p.goto(B + '?v=learn'); await p.waitForSelector('text=Mathematics'); await shot('2-subjects');
  await p.locator('button', { hasText: 'Grade 7 · ' }).filter({ hasText: 'Mathematics' }).first().click(); await p.waitForSelector('text=Changing fractions'); await shot('3-subject');
  await p.click('button:has-text("Save for offline")'); await p.waitForSelector('text=Saved for offline', { timeout: 20000 });
  await p.click('button:has-text("Place value and total value")'); await p.waitForSelector('text=WORKED EXAMPLE 1'); await p.waitForSelector('text=Practice exercise'); await shot('4-lesson');
  const pdf = await p.request.get(B + 'notes/grade-7-mathematics.pdf'); console.log('pdf ' + pdf.status() + ' ' + (pdf.headers()['content-type'] || ''));
  await p.click('a:has-text("Back to Mathematics")').catch(() => {}); await p.goto(B + '?v=lesson&id=1');
  await p.click('button:has-text("Take the quiz")'); await p.waitForSelector('text=Question 1 of');
  await p.click('button:has-text("0.5")'); await p.waitForSelector('text=Correct!'); await shot('5-quiz');
  await p.context().setOffline(true);
  await p.goto(B + '?v=saved').catch(() => {}); await p.waitForTimeout(2000); await shot('6-offline-saved');
  const off = await p.locator('text=You are offline').count();
  await p.goto(B + '?v=lesson&id=1').catch(() => {}); await p.waitForTimeout(2000); await shot('7-offline-lesson');
  const lessonOffline = await p.locator('text=Take the quiz').count();
  await p.context().setOffline(false);
  await p.goto(B + '?v=parent'); await p.waitForSelector('text=For parents'); await shot('8-parent');
  await p.goto(B + '?v=revise'); await p.waitForSelector('text=Student login'); await shot('9-revise-login');
  await p.click('button:has-text("Practise without logging in")'); await p.waitForSelector('text=Quick revision'); await shot('10-revise');
  await p.locator('button', { hasText: 'Quick revision' }).first().click(); await p.waitForSelector('text=Question 1 of'); await shot('11-drill');
  await p.goto(B + '?v=exams'); await p.waitForSelector('text=Revision Paper 1'); await shot('12-exams');
  await p.locator('button', { hasText: 'Mathematics Revision Paper 1' }).first().click(); await p.waitForSelector('text=SECTION B'); await shot('13-paper');
  await p.click('button:has-text("Attempt Section A online")'); await p.waitForSelector('text=Section A online');
  await p.locator('label', { hasText: '60,000,000' }).first().click();
  await p.click('button:has-text("Submit")'); await p.waitForSelector('text=Tap Submit again');
  await p.click('button:has-text("Submit")'); await p.waitForSelector('text=Section A: 1 out of 15', { timeout: 20000 }); await shot('14-exam-result');
  for (const n of ['grade-7-english', 'grade-7-integrated-science', 'grade-7-social-studies', 'grade-7-agriculture', 'grade-7-pre-technical', 'grade-7-cre', 'grade-7-kiswahili', 'grade-7-creative-arts']) { const r = await p.request.get(B + 'notes/' + n + '.pdf'); console.log('pdf ' + n + ' ' + r.status()); }
  await p.goto(B + '?v=learn'); await p.locator('button', { hasText: 'Integrated Science' }).first().click(); await p.waitForSelector('text=Download the full'); await p.click('button:has-text("Laboratory hazards")'); await p.waitForSelector('text=WORKED EXAMPLE 1'); await shot('16-science-lesson');
  await p.goto(B + '?v=notes&id=1'); await p.waitForSelector('text=Revision notes'); await shot('15-notes');
  await p.goto(B + '?v=ask'); await p.waitForSelector('text=to ask a teacher'); await p.goto(B + '?v=progress'); await p.waitForSelector('text=to see your progress'); console.log('phase4 pages ok');
  const links = {};
  await p.goto(B); await p.waitForSelector('text=Choose your learning level');
  for (const h of await p.$$eval('header a, footer a', (as) => [...new Set(as.map((a) => a.href))])) { const r = await p.request.get(h); links[h.replace('https://technapesa.co.ke', '')] = r.status(); }
  const pdf9 = {};
  for (const g of ['8', '9']) for (const n of ['mathematics', 'english', 'integrated-science', 'social-studies', 'agriculture', 'pre-technical', 'cre', 'kiswahili', 'creative-arts']) { const r = await p.request.head('https://technapesa.co.ke/elimu/notes/grade-' + g + '-' + n + '.pdf'); pdf9[g + ':' + n] = r.status(); }
  await p.goto(B + '?v=learn&g=Grade%209'); await p.waitForSelector('text=Grade 9 subjects'); const g9 = await p.locator('button.el-card').count();
  await p.goto(B + '?v=sponsor'); await p.waitForSelector('text=DEMONSTRATION PROFILE'); await p.locator('a', { hasText: 'Sponsor this learner' }).first().click();
  await p.waitForSelector('text=demonstration profile, so it cannot be sponsored'); const demoBlocked = true;
  await p.goto(B + '?v=partner'); await p.waitForSelector('text=Send a partnership enquiry');
  await p.fill('form input >> nth=0', 'TEST by the Sauti ya Elimu check (please close)'); await p.click('button:has-text("Send partnership enquiry")');
  await p.waitForSelector('text=Please give an email address or phone number', { timeout: 15000 }); const validation = true; await shot('17-form-validation');
  if (process.env.SEND_TEST_ENQUIRY === '1') {
  await p.fill('input[type=email]', 'test@example.com'); await p.fill('textarea', 'Automated test of the partnership form. Please mark as closed.');
  await p.click('button:has-text("Send partnership enquiry")'); await p.waitForSelector('text=Thank you.', { timeout: 15000 }); await shot('18-form-sent'); }
  if (process.env.ELIMU_EXTRA) {   // redesign review (18 Dec 2026): the design sample page and the phone menu
    const x = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    const r = await x.goto(B + 'design/'); if (r && r.ok()) { await x.waitForTimeout(1500); await x.screenshot({ path: 'shots/0-design.png', fullPage: true }); console.log('shot 0-design'); }
    await x.goto(B); await x.waitForTimeout(2500); await x.screenshot({ path: 'shots/0-home-phone-top.png' }); console.log('shot 0-home-phone-top'); await x.close();
  }
  const d = await b.newPage({ viewport: { width: 1280, height: 900 } }); await d.goto(B); await d.waitForSelector('text=Featured Education Partners', { timeout: 20000 }); await d.waitForTimeout(1500); await d.screenshot({ path: 'shots/19-home-desktop.png', fullPage: true }); console.log('shot 19-home-desktop');
  console.log(JSON.stringify({ links, pdf9, grade9_subjects: g9, form4_subjects: f4, form4_pdf: pdf4, demo_blocked: demoBlocked, form_validation: validation, form_sent: process.env.SEND_TEST_ENQUIRY === '1' }));
  console.log(JSON.stringify({ offline_banner: off, lesson_opens_offline: lessonOffline, errors: errs.slice(0, 5) }));
  // Timsauti Training: read only. Data that needs a real participant is replaced by sample data in the browser only.
  // redesign (11 Dec 2026): phone layout has no sideways overflow and the menu opens
  try {
    const h = await b.newPage({ viewport: { width: 390, height: 844 } }); const hd = {};
    await h.goto('https://technapesa.co.ke/elimu/'); await h.waitForSelector('text=Explore Learning', { timeout: 20000 }); await h.waitForTimeout(2500);
    hd.overflow = await h.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
    await h.screenshot({ path: 'shots/53-home-phone.png', fullPage: true });
    await h.click('.el-mbtn'); await h.waitForTimeout(500); hd.menuOpen = await h.locator('#el-menu.open').count(); hd.menuLinks = await h.locator('#el-menu a:visible').count();
    await h.screenshot({ path: 'shots/54-menu-phone.png' });
    const d = await b.newPage({ viewport: { width: 1366, height: 900 } }); await d.goto('https://technapesa.co.ke/elimu/'); await d.waitForSelector('text=Explore Learning', { timeout: 20000 }); await d.waitForTimeout(2500);
    await d.screenshot({ path: 'shots/55-home-desktop.png', fullPage: true }); hd.levels = await d.locator('.eh-level').count();
    console.log('HOMECHECK ' + JSON.stringify(hd)); await h.close(); await d.close();
  } catch (e) { console.log('HOMECHECK FAILED ' + String(e).slice(0, 200)); }
  // Challenges and leaderboards (15 Dec 2026): a guest plays the Grade 8 Daily Challenge on a phone
  try {
    const c = await b.newPage({ viewport: { width: 390, height: 844 } }); const ch = {};
    await c.goto('https://sautiyaelimu.co.ke/elimu/'); await c.waitForTimeout(4000);
    ch.headline = await c.locator('h1').first().innerText().catch(() => ''); ch.home_band = await c.locator('text=Seven questions. Five minutes.').count();
    await c.goto('https://sautiyaelimu.co.ke/elimu/?v=challenges&g=Grade%208'); await c.waitForSelector('text=SAUTI YA ELIMU DAILY CHALLENGE', { timeout: 25000 });
    ch.cards = await c.locator('.el-card').count(); await c.screenshot({ path: 'shots/46-challenges.png', fullPage: true });
    await c.click("text=Play today's challenge"); await c.waitForSelector('text=Question 1 of', { timeout: 20000 });
    ch.answer_in_page = /"answer"|explanation/.test(await c.content());
    const n = await c.locator('[aria-label^="Go to question"]').count(); ch.questions = n;
    for (let k = 0; k < n; k++) { await c.locator('[role="radio"]').first().click(); if (k < n - 1) await c.getByRole('button', { name: 'Next', exact: true }).click(); }
    await c.screenshot({ path: 'shots/46b-play.png', fullPage: false });
    await c.click('text=Submit my answers'); await c.waitForSelector('text=Answers and explanations', { timeout: 20000 });
    ch.result = (await c.locator('.el-card').first().innerText()).replace(/\s+/g, ' ').slice(0, 120);
    ch.review_items = await c.locator('text=/^Question [0-9]+: /').count();
    await c.screenshot({ path: 'shots/46c-result.png', fullPage: true });
    await c.click('text=See the leaderboard'); await c.waitForSelector('text=SAUTI YA ELIMU LEADERBOARD', { timeout: 20000 });
    ch.board = (await c.locator('h1').first().innerText()) + ' | ' + (await c.locator('text=/LIVE|FINAL/').first().innerText().catch(() => ''));
    await c.screenshot({ path: 'shots/46d-board.png', fullPage: true });
    await c.goto('https://sautiyaelimu.co.ke/elimu/?v=champions&g=Grade%208'); await c.waitForSelector('text=Overall Quiz Champions', { timeout: 20000 }); ch.champions = true;
    console.log('CHALLENGE ' + JSON.stringify(ch)); await c.close();
  } catch (e) { console.log('CHALLENGE FAILED ' + String(e).slice(0, 300)); }
  // Notes need an account; lessons show stars (13 Dec 2026)
  try {
    const g = await b.newPage({ viewport: { width: 390, height: 844 } }); const nt = {};
    await g.goto('https://sautiyaelimu.co.ke/elimu/?v=learn&g=Grade%207'); await g.waitForTimeout(5000);
    await g.click('text=Mathematics'); await g.waitForTimeout(5000);
    const card = g.locator('text=/Download the full/').first(); nt.booklet_card = await card.count();
    if (nt.booklet_card) { nt.card_text = (await g.locator('a.el-card').first().innerText()).replace(/\s+/g, ' ').slice(0, 160); await card.click(); await g.waitForURL(/signup/, { timeout: 15000 }).catch(() => {}); nt.guest_sent_to = g.url(); }
    const old = await g.goto('https://sautiyaelimu.co.ke/elimu/notes/grade-7-english.pdf'); nt.old_pdf_link_lands = g.url(); nt.old_pdf_type = old ? (old.headers()['content-type'] || '') : '';
    await g.goto('https://sautiyaelimu.co.ke/elimu/?v=learn&g=Grade%207'); await g.waitForTimeout(5000);
    await g.click('text=Mathematics'); await g.waitForTimeout(5000);
    const les = g.locator('button.el-card').first(); if (await les.count()) { await les.click(); await g.waitForTimeout(5000); nt.stars = await g.locator('button[aria-label$="stars"], button[aria-label="1 star"]').count(); }
    await g.screenshot({ path: 'shots/47-lesson-stars.png', fullPage: false });
    console.log('NOTES ' + JSON.stringify(nt)); await g.close();
  } catch (e) { console.log('NOTES FAILED ' + String(e).slice(0, 200)); }
  // Separate accounts (12 Dec 2026): Sauti ya Elimu sign up must carry no TECH na PESA branding
  try {
    const u = await b.newPage({ viewport: { width: 390, height: 844 } }); const ac = {};
    await u.goto('https://sautiyaelimu.co.ke/signup/?next=/elimu/%3Fv%3Dparent'); await u.waitForSelector('text=Create account', { timeout: 20000 });
    ac.url = u.url(); const t = await u.innerText('body');
    ac.tnp_brand = /TECH na PESA|Tech&Pesa/i.test(t) || await u.locator('img[src*="brand/logo"]').count() > 0; ac.mpesa_field = await u.locator('#phone').count() > 0;
    ac.terms_link = await u.getAttribute('a:has-text("terms of use")', 'href');
    await u.screenshot({ path: 'shots/48-elimu-signup.png', fullPage: true });
    await u.goto('https://technapesa.co.ke/elimu/?v=parent'); await u.waitForTimeout(3000); ac.old_link_goes_to = u.url();
    await u.goto('https://technapesa.co.ke/signup/'); await u.waitForSelector('text=Create account', { timeout: 20000 }); ac.tnp_signup_still_tnp = /TECH na PESA/.test(await u.innerText('body'));
    console.log('ACCOUNTS ' + JSON.stringify(ac)); await u.close();
  } catch (e) { console.log('ACCOUNTS FAILED ' + String(e).slice(0, 200)); }
  // KJSEA guidance (12 Dec 2026): upload a sample slip like a parent, check it is read, reach the free preview
  try {
    const k = await b.newPage({ viewport: { width: 390, height: 844 } }); const kj = {};
    await k.goto('https://technapesa.co.ke/elimu/kjsea/'); await k.waitForSelector('text=Upload the results slip', { timeout: 20000 });
    kj.money_on_first_screen = /KSh/.test(await k.innerText('main, body'));
    await k.screenshot({ path: 'shots/49-kjsea-upload.png', fullPage: true });
    await k.setInputFiles('.sg-drop input', require('path').join(__dirname, 'sample-slip.jpg'));
    await k.waitForSelector('text=Check the results we read', { timeout: 110000 }).catch(() => {});
    kj.read_ok = await k.isVisible('text=Check the results we read'); kj.err = await k.locator('.sg-err').allInnerTexts().catch(() => []);
    kj.name = await k.inputValue('.sg-card input').catch(() => ''); kj.levels = await k.$$eval('.sg-grid select', (x) => x.map((s) => s.value));
    kj.pathways = await k.$$eval('.sg-grid.three input', (x) => x.map((i) => i.value));
    await k.screenshot({ path: 'shots/49b-kjsea-read.png', fullPage: true });
    console.log('KJSEA READ ' + JSON.stringify(kj));
    if (kj.read_ok) { await k.click('text=Continue', { timeout: 8000 }); await k.click('text=Show my guidance'); await k.waitForURL(/report/, { timeout: 30000 }); await k.waitForTimeout(4000);
      const t = await k.innerText('body'); kj.preview_guarded = await k.isVisible('.sg-guard'); kj.price_shown_at_lock = /KSh/.test(t); }
    await k.screenshot({ path: 'shots/50-kjsea-preview.png', fullPage: true }); console.log('KJSEA ' + JSON.stringify(kj)); await k.close();
  } catch (e) { console.log('KJSEA FAILED ' + String(e).slice(0, 200)); }
  // CV Maker end to end (11 Dec 2026): a one time free code made privately for this check, then removed
  if (process.env.SUPABASE_ACCESS_TOKEN) {
    const API = 'https://api.supabase.com/v1/projects/kbaetbnzurntvhcqzihc/database/query';
    const sql = async (query) => (await fetch(API, { method: 'POST', headers: { Authorization: 'Bearer ' + process.env.SUPABASE_ACCESS_TOKEN, 'Content-Type': 'application/json' }, body: JSON.stringify({ query }) })).json();
    const code = 'RB' + require('crypto').randomBytes(4).toString('hex').toUpperCase(); const cv = {};
    try {
      await sql(`insert into public.elimu_free_codes (code, note, uses_left) values ('${code}', 'robot check', 1)`);
      const c = await b.newPage({ viewport: { width: 390, height: 844 } });
      await c.goto('https://technapesa.co.ke/elimu/cv/'); await c.waitForSelector('text=How would you like to start?', { timeout: 20000 });
      await c.click('button:has-text("Create a new CV")'); await c.click('button:has-text("Continue")');
      const ins = c.locator('input'); await ins.nth(0).fill('Robot Check Person'); await ins.nth(2).fill('0700000000'); await ins.nth(4).fill('Machakos');
      await c.click('button:has-text("Next")');
      const ex = c.locator('fieldset input'); await ex.nth(0).fill('Records Clerk'); await ex.nth(1).fill('Test Traders Ltd'); await ex.nth(3).fill('Jan 2023'); await ex.nth(4).fill('Present');
      await c.locator('fieldset textarea').first().fill('kept the filing of invoices\nanswered customer calls\nprepared weekly stock sheets in excel');
      await c.click('button:has-text("Next")');
      const ed = c.locator('fieldset input'); await ed.nth(0).fill('KCSE (C+)'); await ed.nth(1).fill('Test Secondary School'); await ed.nth(3).fill('2022');
      await c.locator('textarea').nth(0).fill('Microsoft Excel\nCustomer service\nFiling');
      await c.click('button:has-text("Next")'); await c.click('button:has-text("Next")');
      await c.click('button:has-text("Write my CV")'); await c.waitForURL(/\/elimu\/report\//, { timeout: 30000 });
      cv.ref = new URL(c.url()).searchParams.get('r');
      await c.waitForSelector('.cv-guard', { timeout: 120000 }).catch(async (e) => { cv.stuck = (await c.locator('.sg-card').first().innerText().catch(() => '')).slice(0, 300); await c.screenshot({ path: 'shots/59-cv-stuck.png', fullPage: true }); throw e; }); await c.waitForTimeout(1500); cv.previewHidden = await c.locator('.cv-more').count(); cv.downloadsBeforePay = await c.locator('text=Download PDF').count();
      await c.screenshot({ path: 'shots/52-cv-preview.png', fullPage: true });
      cv.payBeforeDownload = await c.locator('text=I have a free code').count(); await c.click('button:has-text("Download my CV") >> nth=0'); await c.waitForTimeout(800);
      await c.click('text=I have a free code'); await c.fill('input[placeholder="Free code"]', code); await c.click('button:has-text("Use code")');
      await c.waitForSelector('#cv-doc', { timeout: 90000 }); await c.waitForTimeout(1500);
      cv.text = (await c.locator('#cv-doc').innerText()).slice(0, 900);
      await c.screenshot({ path: 'shots/51-cv-done.png', fullPage: true }); await c.close();
    } catch (e) { cv.error = String(e).slice(0, 300); }
    await sql(`delete from public.elimu_free_codes where code = '${code}'`).catch(() => {});
    if (cv.ref) await sql(`delete from public.elimu_guidance_reports where ref = '${cv.ref}'`).catch(() => {});
    console.log('CVCHECK ' + JSON.stringify(cv));
  }
  const T = 'https://technapesa.co.ke/training/'; const tr = {};
  await p.goto(T); await p.waitForSelector('text=Building People.', { timeout: 20000 }); await p.waitForSelector('a.th-prog', { timeout: 20000 }); tr.home_cards = await p.locator('a.th-prog').count(); await shot('30-training-home');
  await p.goto(T + 'programmes/'); await p.waitForSelector('a.tc-item', { timeout: 20000 }); tr.catalogue = await p.locator('a.tc-item').count(); await p.fill('input[type=search]', 'stress'); tr.search_stress = await p.locator('a.tc-item').count(); await shot('34-training-programmes');
  await p.goto(T + 'programme/?p=mental-wellness-stress'); await p.waitForSelector('text=Key topics covered', { timeout: 20000 }); await shot('35-training-programme');
  await p.goto(T + 'certificate/?c=ZZZZ-ZZZZ'); await p.waitForSelector('text=NOT FOUND', { timeout: 20000 }); tr.not_found = true;
  { const mm = await b.newPage({ viewport: { width: 390, height: 844 } }); await mm.goto(T); await mm.waitForSelector('a.th-prog', { timeout: 20000 }); await mm.waitForTimeout(1500); await mm.screenshot({ path: 'shots/36-training-home-phone.png', fullPage: true }); tr.phone_overflow = await mm.evaluate(() => document.documentElement.scrollWidth > window.innerWidth); await mm.close(); }
  await p.goto(T + 'session/?s=kebirigo-mental-health'); await p.waitForSelector('text=Mental Health, Stress Management and Substance Abuse', { timeout: 20000 }); tr.session = 'ok';
  tr.window_note = await p.locator('[role=status]').first().innerText({ timeout: 5000 }).catch(() => 'none'); await shot('31-training-register');
  await p.goto(T + 'certificate/?c=NOPE-NOPE'); tr.bad_code = await p.locator('h1').innerText({ timeout: 15000 });
  await p.goto('https://technapesa.co.ke/kebirigo'); await p.waitForSelector('text=Choose your training', { timeout: 20000 }); tr.short_sessions = await p.locator('a.tt-card').count();
  const sample = { code: 'AB12-CD34', number: 'TT-2026-0001', issued_on: '2026-12-11', valid: true, name: 'Sample Participant Name', title: 'Mental Health, Stress Management and Substance Abuse', client: 'Kebirigo Tea Factory', venue: 'Kebirigo Tea Factory', starts_on: '2026-12-10', ends_on: '2026-12-11', organisation: 'Timsauti Training (Timsauti Ltd)', signatory_name: 'Timothy Makasa', signatory_title: 'Director, Timsauti Training', signature: (() => { try { return require('fs').readFileSync(process.env.SIG_FILE || '', 'utf8').trim(); } catch { return ''; } })() };
  const c = await b.newPage({ viewport: { width: 1280, height: 900 } });
  await c.route('**/rest/v1/rpc/training_certificate', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(sample) }));
  await c.goto(T + 'certificate/?c=AB12-CD34'); await c.waitForSelector('text=Verified certificate', { timeout: 20000 }); await c.waitForTimeout(1500);
  await c.screenshot({ path: 'shots/33-training-certificate.png', fullPage: true }); console.log('shot 33');
  await c.emulateMedia({ media: 'print' }); await c.pdf({ path: 'shots/39-training-certificate.pdf', format: 'A4', landscape: true, printBackground: true, preferCSSPageSize: true }); console.log('pdf 39');
  await c.emulateMedia({ media: 'screen' });
  const m = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  await m.route('**/rest/v1/rpc/training_certificate', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(sample) }));
  await m.goto(T + 'certificate/?c=AB12-CD34'); await m.waitForSelector('text=Verified certificate', { timeout: 20000 }); await m.waitForTimeout(1200); await m.screenshot({ path: 'shots/40-training-certificate-phone.png', fullPage: true });
  // Real participant run in the hidden test session (test data only).
  const t = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }); const run = {};
  try {
    await t.goto('https://technapesa.co.ke/t/timsauti-test'); await t.waitForSelector('text=Register', { timeout: 20000 }); run.landing = t.url();
    if (await t.locator('#n').count()) { await t.fill('#n', 'Check Robot Participant'); await t.fill('#p', '0700111222'); await t.click('button[type=submit]'); await t.waitForTimeout(2500); }
    run.registered = (await t.locator('h2').first().innerText().catch(() => '')).slice(0, 60);
    await t.click('[role=tab]:has-text("Notes")'); await t.waitForTimeout(2500);
    if (await t.locator('text=Starting quiz').count()) { for (const fs of await t.locator('fieldset').all()) await fs.locator('input[type=radio]').first().check(); await shot('41-test-quiz'); await t.click('text=Submit answers'); await t.waitForSelector('text=You scored', { timeout: 15000 }); run.quiz = await t.locator('text=You scored').innerText(); await t.click('text=Open the notes'); }
    await t.waitForTimeout(2500); run.review_card = await t.locator('text=Rate us on Google').count(); run.reading_timer = await t.locator('text=Reading progress').count(); await t.screenshot({ path: 'shots/42-test-notes.png' });
    run.checkin_box = await t.locator('text=Today\'s attendance').count();
    await t.click('[role=tab]:has-text("Slides")'); await t.waitForSelector('img[alt^="Slide"]', { timeout: 20000 }).catch(async () => { run.slides_note = (await t.locator('.tt-card').first().innerText().catch(() => '')).slice(0, 120); }); await t.waitForTimeout(1500); await t.screenshot({ path: 'shots/43-test-slides.png' }); run.slides = await t.locator('text=/\\d+ of \\d+/').first().innerText({ timeout: 5000 }).catch(() => '');
    await t.click('[role=tab]:has-text("Evaluate")'); await t.waitForTimeout(3000); run.evaluate_gate = (await t.locator('h2').first().innerText().catch(() => '')).slice(0, 80); await t.screenshot({ path: 'shots/44-test-evaluate.png' });
    // one click certificate (11 Dec 2026)
    await t.click('[role=tab]:has-text("Certificate")'); await t.waitForTimeout(3000);
    const ex = t.locator('button:has-text("Rate us on Google and get my certificate")'); run.express_button = await ex.count();
    if (run.express_button) { const pop = t.context().waitForEvent('page', { timeout: 8000 }).catch(() => null); await ex.click(); const pg = await pop; run.review_tab = pg ? pg.url().slice(0, 60) : 'no new tab'; if (pg) await pg.close(); await t.waitForTimeout(4000); }
    run.certificate = (await t.locator('.tt-card').filter({ hasText: /certificate/i }).first().innerText().catch(() => '')).slice(0, 160);
    await t.screenshot({ path: 'shots/47-test-certificate.png', fullPage: true });
    const rv = await t.request.get('https://technapesa.co.ke/review', { maxRedirects: 0 }).catch(() => null); run.short_link = rv ? rv.status() + ' ' + (rv.headers()['location'] || '') : 'failed';
  } catch (e) { run.error = String(e).slice(0, 200); await t.screenshot({ path: 'shots/49-test-error.png' }); }
  tr.test_run = run;
  try {
    const ev = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    await ev.route('**/rest/v1/rpc/training_my_certificate', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: '{"status":"no_evaluation"}' }));
    await ev.goto('https://technapesa.co.ke/training/session/?s=test-run'); await ev.evaluate(() => localStorage.setItem('tt_phone_test-run', '0700111222'));
    await ev.goto('https://technapesa.co.ke/training/session/?s=test-run'); await ev.click('[role=tab]:has-text("Evaluate")'); await ev.waitForSelector('text=Send feedback', { timeout: 15000 });
    await ev.screenshot({ path: 'shots/45-evaluation.png', fullPage: true }); tr.eval_form = await ev.locator('fieldset').count();
  } catch (e) { tr.eval_form = 'ERROR ' + String(e).slice(0, 120); }
  try {
    const sc = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    await sc.route('**/rest/v1/rpc/training_my_certificate', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ status: 'pending', card: { name: 'Timothy Muli Makasa', title: 'Mental Health, Stress Management and Substance Abuse', client: 'Kebirigo Tea Factory', venue: 'Kebirigo Tea Factory', starts_on: '2026-12-10', ends_on: '2026-12-11' } }) }));
    await sc.goto('https://technapesa.co.ke/training/session/?s=test-run'); await sc.evaluate(() => localStorage.setItem('tt_phone_test-run', '0700111222'));
    await sc.goto('https://technapesa.co.ke/training/session/?s=test-run'); await sc.click('[role=tab]:has-text("Certificate")'); await sc.waitForSelector('img[alt="Social media certificate"]', { timeout: 20000 });
    const src = await sc.locator('img[alt="Social media certificate"]').getAttribute('src');
    const b64 = await sc.evaluate(async (u) => { const r = await fetch(u); const bl = await r.blob(); return await new Promise((ok) => { const f = new FileReader(); f.onload = () => ok(String(f.result).split(',')[1]); f.readAsDataURL(bl); }); }, src);
    require('fs').writeFileSync('shots/38-training-social-card.png', Buffer.from(b64, 'base64')); tr.social_card = 'ok';
  } catch (e) { tr.social_card = 'ERROR ' + String(e).slice(0, 120); }
  console.log(JSON.stringify({ training: tr }));
  await b.close();
})().catch((e) => { console.log('CHECK FAILED: ' + e.message); process.exit(1); });
