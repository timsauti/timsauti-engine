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
  await p.click('button:has-text("Changing fractions")'); await p.waitForSelector('text=Take the quiz'); await shot('4-lesson');
  await p.click('button:has-text("Take the quiz")'); await p.waitForSelector('text=Question 1 of');
  await p.click('button:has-text("0.5")'); await p.waitForSelector('text=Correct!'); await shot('5-quiz');
  await p.context().setOffline(true);
  await p.goto(B + '?v=saved').catch(() => {}); await p.waitForTimeout(2000); await shot('6-offline-saved');
  const off = await p.locator('text=You are offline').count();
  await p.goto(B + '?v=lesson&id=1').catch(() => {}); await p.waitForTimeout(2000); await shot('7-offline-lesson');
  const lessonOffline = await p.locator('text=Take the quiz').count();
  await p.context().setOffline(false);
  await p.goto(B + '?v=parent'); await p.waitForSelector('text=For parents'); await shot('8-parent');
  console.log(JSON.stringify({ offline_banner: off, lesson_opens_offline: lessonOffline, errors: errs.slice(0, 5) }));
  await b.close();
})().catch((e) => { console.log('CHECK FAILED: ' + e.message); process.exit(1); });
