// Phone screenshots of Sauti ya Elimu pages (served at technapesa.co.ke/elimu, the same app the live check uses) for marketing posters (owner, 25 Dec 2026).
// SHOTS="name=path[|text to wait for][|scroll px]; ..."  ->  shots/<name>.png at 390x844, 3x.
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch(); const pg = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 3 });   // one page, opened at the home first, as the live check does
  pg.on('pageerror', (e) => console.log('PAGE ERROR ' + String(e.message).slice(0, 300))); pg.on('console', (m) => { if (m.type() === 'error') console.log('CONSOLE ' + m.text().slice(0, 300)); });
  await pg.goto('https://technapesa.co.ke/elimu/', { waitUntil: 'networkidle', timeout: 45000 }).catch(() => {}); await pg.waitForTimeout(3000);
  for (const spec of (process.env.SHOTS || '').split(';').map((s) => s.trim()).filter(Boolean)) {
    const i = spec.indexOf('='); const name = spec.slice(0, i).trim(), rest = spec.slice(i + 1);
    const [p, click, scroll] = rest.split('|');   // split at the first = only: page addresses contain = too
    try {
      await pg.goto('https://technapesa.co.ke' + p, { waitUntil: 'networkidle', timeout: 45000 }); await pg.waitForTimeout(7000);
      if (click) { const el = pg.locator(`text=${click}`).first(); await el.waitFor({ state: 'visible', timeout: 40000 }); await el.evaluate((n) => { const y = n.getBoundingClientRect().top + window.scrollY - 140; window.scrollTo(0, Math.max(0, y)); }); await pg.waitForTimeout(1500); }
      if (scroll) { await pg.evaluate((y) => window.scrollTo(0, y), Number(scroll)); await pg.waitForTimeout(800); }
      await pg.screenshot({ path: `shots/${name}.png` }); console.log('ok', name);
    } catch (e) { console.log('fail', name, e.message.slice(0, 120)); }
  }
  await b.close();
})();
