// Offline check (owner, 28 Dec 2026): saves a subject and a paper on a phone sized browser, cuts the internet, then opens them again.
// It changes nothing on the site. Prints PASS or FAIL lines and saves screenshots.
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }); const p = await ctx.newPage();
  const B = 'https://sautiyaelimu.co.ke/elimu/'; const res = [];
  const shot = async (n) => { await p.waitForTimeout(1500); await p.screenshot({ path: `shots/${n}.png`, fullPage: true }); };
  const ok = (name, pass, note = '') => { res.push(`${pass ? 'PASS' : 'FAIL'} ${name}${note ? ' (' + note + ')' : ''}`); };
  await p.goto(B); await p.waitForTimeout(4000);   // let the service worker install
  await p.goto(B + '?v=learn'); await p.waitForSelector('text=Mathematics', { timeout: 30000 });
  await p.locator('button', { hasText: 'Grade 7 · ' }).filter({ hasText: 'Mathematics' }).first().click();
  await p.waitForSelector('button:has-text("Save for offline")', { timeout: 30000 }); const subjUrl = p.url();
  await p.click('button:has-text("Save for offline")'); await p.waitForSelector('text=Saved for offline', { timeout: 60000 }); ok('save subject', true);
  await p.locator('button.el-card, a.el-card, button', { hasText: 'Place value' }).first().click(); await p.waitForSelector('h1', { timeout: 20000 });
  const lessonUrl = p.url(); const lessonTitle = (await p.locator('h1').first().textContent()).trim();
  await p.goto(B + '?v=exams'); await p.waitForTimeout(3000);
  await p.locator('a, button', { hasText: 'Grade 7 Mathematics' }).first().click().catch(() => {}); await p.waitForTimeout(3000);
  const paperUrl = p.url(); const paperSave = p.locator('button:has-text("Save for offline")');
  if (await paperSave.count()) { await paperSave.click(); ok('save paper', true); } else ok('save paper', false, 'no paper button at ' + paperUrl);
  await p.goto(B + '?v=lesson&id=1'); await p.waitForTimeout(2500);   // visit the lesson page itself once online
  await ctx.setOffline(true);
  for (const [name, url, want] of [['home offline', B, 'Start Learning'], ['saved list offline', B + '?v=saved', 'Place value'], ['saved lesson offline', lessonUrl, lessonTitle], ['subject offline', subjUrl, 'Place value'], ['saved paper offline', paperUrl, 'SECTION A']]) {
    let err = ''; await p.goto(url, { timeout: 20000 }).catch((e) => { err = e.message.slice(0, 60); }); await p.waitForTimeout(2500);
    const n = await p.locator(`text=${want}`).count(); ok(name, n > 0, err || (n ? '' : 'did not show: ' + want)); await shot(name.replace(/ /g, '-'));
  }
  console.log(res.join('\n')); await b.close();
})().catch((e) => { console.log('FAIL run', e.message.slice(0, 200)); process.exit(0); });
