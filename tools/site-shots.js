// Phone screenshots of Sauti ya Elimu pages (served at technapesa.co.ke/elimu, the same app the live check uses) for marketing posters (owner, 25 Dec 2026).
// SHOTS="name=path[|text to wait for][|scroll px]; ..."  ->  shots/<name>.png at 390x844, 3x.
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch(); const pg = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 3 });   // one page, opened at the home first, as the live check does
  await pg.goto('https://technapesa.co.ke/elimu/', { waitUntil: 'networkidle', timeout: 45000 }).catch(() => {}); await pg.waitForTimeout(3000);
  for (const spec of (process.env.SHOTS || '').split(';').map((s) => s.trim()).filter(Boolean)) {
    const [name, rest] = spec.split('='); const [p, click, scroll] = rest.split('|');
    try {
      await pg.goto('https://technapesa.co.ke' + p, { waitUntil: 'networkidle', timeout: 45000 }); await pg.waitForTimeout(7000);
      if (click) { const el = pg.locator(`text=${click}`).first(); await el.waitFor({ state: 'visible', timeout: 40000 }); const y = await el.evaluate((n) => Math.round(n.getBoundingClientRect().top + window.scrollY)); console.log('y', name, y); await pg.waitForTimeout(1500); }
      if (scroll) { await pg.evaluate((y) => window.scrollTo(0, y), Number(scroll)); await pg.waitForTimeout(800); }
      await pg.screenshot({ path: `shots/${name}.png`, fullPage: true }); console.log('ok', name);
    } catch (e) { console.log('fail', name, e.message.slice(0, 120)); }
  }
  await b.close();
})();
