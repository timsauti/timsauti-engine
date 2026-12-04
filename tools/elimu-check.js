// Opens the live Sauti ya Elimu pages in a real phone sized browser and saves screenshots (checks only, changes nothing).
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  const errs = []; p.on('pageerror', (e) => errs.push(e.message)); p.on('console', (m) => { if (m.type() === 'error') errs.push(m.text()); });
  const B = 'https://technapesa.co.ke/elimu/';
  const shot = async (n) => { await p.waitForTimeout(1500); await p.screenshot({ path: `shots/${n}.png`, fullPage: true }); console.log('shot ' + n); };
  await p.goto(B); await p.waitForSelector('text=Choose your level'); await p.waitForSelector('text=Junior School', { timeout: 20000 }); await shot('1-home');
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
  console.log(JSON.stringify({ offline_banner: off, lesson_opens_offline: lessonOffline, errors: errs.slice(0, 5) }));
  await b.close();
})().catch((e) => { console.log('CHECK FAILED: ' + e.message); process.exit(1); });
