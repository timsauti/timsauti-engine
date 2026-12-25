// TECH na PESA link for the agent (runs hourly from .github/workflows/tnp-agent.yml).
// 1) Digital Growth: collects queued jobs from the platform, writes draft posts with designed graphics for staff to check,
//    and records every result or error back on the job. It never publishes to a client's Page.
// 2) Site sharing: when the owner has switched it on (Admin, Settings, social.share_mode = auto), shares new listings that
//    their owners allowed, and short promotions of the site's services, to the owner's Pages as link posts.
// Secrets come from the environment only and never reach the log. SELFTEST=1 writes sample drafts to data/tnp/selftest without touching anything.
'use strict';
const fs = require('fs'), path = require('path');
const { Resvg } = require('@resvg/resvg-js');

const ROOT = path.join(__dirname, '..');
const REF = process.env.SUPABASE_PROJECT_REF || 'kbaetbnzurntvhcqzihc';
const SB = `https://${REF}.supabase.co`;
const SITE = (process.env.TNP_SITE_URL || 'https://technapesa.co.ke').replace(/\/$/, '');
const SELFTEST = process.env.SELFTEST === '1';
const PAUSED = fs.existsSync(path.join(ROOT, 'PAUSE'));
const GV = 'v26.0';
const FB_PAGES = { techpulse: { id: '570910356269659', mustBeNamed: /tech\s*na\s*pesa/i }, makasa: { id: '351919135654247' }, timsauti: { id: '394580017413619' }, sauti: { id: '1859768287449730' } };
const nowEAT = () => new Date(Date.now() + 3 * 3600000);
const mask = (s) => String(s || '').replace(/access_token=[^&"\s]+/g, 'access_token=***').replace(/EAA[A-Za-z0-9]{20,}/g, 'EAA***').replace(/eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, 'jwt***').replace(/sb_secret_[A-Za-z0-9_-]+/g, 'sb_secret_***');

// ---------- text rules (the same rules the agent follows on every Page) ----------
const BANNED = /\b(testament|whether|game[- ]?changer|unlock the power|delve|dive in|buckle up|revolutionise|supercharge|are you ready|in today's fast[- ]paced world)\b/i;
const BAIT = /\b(comment below|drop a comment|in the comments|tag (a|your)|share (this|with)|like (this|and share)|type (yes|amen))\b/i;
function clean(s) {
  return String(s || '').replace(/[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]/gu, '').replace(/\s*[–—]\s*/g, ', ').replace(/(\w)\s+-\s+(\w)/g, '$1, $2')
    .replace(/[ \t]+([.,!?])/g, '$1').replace(/[ \t]{2,}/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
}
const ok = (s) => !BANNED.test(s) && !BAIT.test(s);

// ---------- Gemini (same free models as the agent) ----------
const MODELS = [process.env.GEMINI_MODEL || 'gemini-flash-latest', 'gemini-flash-lite-latest', 'gemini-3.5-flash', 'gemini-3-flash-preview'];
async function gemini(system, user) {
  let last;
  for (let round = 0; round < 3; round++) {   // the free models allow a few calls a minute: wait and try again when all are busy
  if (round) await new Promise((res) => setTimeout(res, 35000 * round));
  for (const m of MODELS) {
    try {
      const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, { method: 'POST', signal: AbortSignal.timeout(90000),
        headers: { 'content-type': 'application/json', 'x-goog-api-key': process.env.GEMINI_API_KEY || '' },
        body: JSON.stringify({ systemInstruction: { parts: [{ text: system }] }, contents: [{ role: 'user', parts: [{ text: user }] }], generationConfig: { temperature: 0.8, responseMimeType: 'application/json' } }) });
      const j = await r.json();
      if (!r.ok) { last = new Error('gemini ' + r.status); continue; }
      return JSON.parse(((j.candidates || [])[0].content.parts || []).map((x) => x.text || '').join('').replace(/^```json\s*|```\s*$/g, ''));
    } catch (e) { last = e; }
  }
  }
  throw last || new Error('gemini unavailable');
}

// ---------- poster for client drafts (1080x1350, the agent's own fonts) ----------
const FONTS = path.join(ROOT, 'assets', 'fonts');
const FONT_OPTS = { fontFiles: fs.readdirSync(FONTS).filter((f) => /\.ttf$/i.test(f)).map((f) => path.join(FONTS, f)), loadSystemFonts: false, defaultFontFamily: 'Poppins' };
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const COLOURS = { teal: '#0d5c56', gold: '#d4a64a', navy: '#0b1d3a', blue: '#1565c0', green: '#1b7a43', red: '#b3261e', maroon: '#6d1b2a', purple: '#5a1f6f', pink: '#c2185b', orange: '#e0661b', yellow: '#f2c230', black: '#141414', brown: '#6b3e1f', grey: '#4a4f57', gray: '#4a4f57', white: '#ffffff' };
function palette(text) {
  const found = String(text || '').toLowerCase().match(/#[0-9a-f]{6}|[a-z]+/g) || [];
  const cols = found.map((w) => (w.startsWith('#') ? w : COLOURS[w])).filter((c) => c && c !== '#ffffff');
  return { bg: cols[0] || '#0b1d3a', accent: cols[1] || '#d4a64a' };
}
function measure(str, size, family, weight) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="4000" height="300"><text x="0" y="200" font-family="${family}" font-size="${size}" font-weight="${weight}">${esc(str)}</text></svg>`;
  const bb = new Resvg(svg, { font: FONT_OPTS }).getBBox(); return bb ? bb.width : str.length * size * 0.55;
}
function wrap(text, size, maxW, family, weight) {
  const lines = []; let cur = '';
  for (const w of String(text).replace(/\s+/g, ' ').trim().split(' ')) { const t = cur ? cur + ' ' + w : w; if (!cur || measure(t, size, family, weight) <= maxW) cur = t; else { lines.push(cur); cur = w; } }
  if (cur) lines.push(cur); return lines;
}
function fit(text, maxW, maxH, family, weight, max = 104, min = 44) {
  for (let s = max; s >= min; s -= 4) { const l = wrap(text, s, maxW, family, weight); if (l.length * s * 1.15 <= maxH) return { s, l }; }
  const l = wrap(text, min, maxW, family, weight); return { s: min, l: l.slice(0, Math.floor(maxH / (min * 1.15))) };
}
function poster({ business, headline, sub, colours, photo, site }) {
  const W = 1080, H = 1350, p = palette(colours);
  // the client's own photo (owner rule: photos on posters where possible), darkened so the words stay readable
  const img = photo ? `<image href="data:${photo.type};base64,${photo.buf.toString('base64')}" x="0" y="0" width="${W}" height="${H}" preserveAspectRatio="xMidYMid slice"/><rect width="${W}" height="${H}" fill="${p.bg}" opacity="0.52"/><rect width="${W}" height="${H}" fill="#000000" opacity="0.2"/>` : '';
  const h = fit(String(headline || business).toUpperCase(), 850, 560, 'Montserrat', 900);
  const s = sub ? fit(sub, 880, 220, 'Poppins', 500, 44, 30) : null;
  const top = 380 + (560 - h.l.length * h.s * 1.15) / 2 + h.s;
  const hl = h.l.map((t, i) => `<text x="90" y="${top + i * h.s * 1.15}" font-family="Montserrat" font-weight="900" font-size="${h.s}" fill="#ffffff">${esc(t)}</text>`).join('');
  const sy = top + h.l.length * h.s * 1.15 + 40;
  const sl = s ? s.l.map((t, i) => `<text x="90" y="${sy + i * s.s * 1.3}" font-family="Poppins" font-weight="500" font-size="${s.s}" fill="#ffffff" opacity="0.9">${esc(t)}</text>`).join('') : '';
  const name = fit(business, 900, 70, 'Montserrat', 800, 46, 28);
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}">
    <defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="${p.bg}"/><stop offset="1" stop-color="#000000" stop-opacity="0.85"/></linearGradient></defs>
    <rect width="${W}" height="${H}" fill="${p.bg}"/>${img || `<rect width="${W}" height="${H}" fill="url(#g)" opacity="0.55"/>`}
    <rect x="90" y="300" width="140" height="12" rx="6" fill="${p.accent}"/>
    ${hl}${sl}
    <rect x="0" y="${H - 170}" width="${W}" height="170" fill="#000000" opacity="0.28"/>
    <text x="90" y="${H - 72}" font-family="Montserrat" font-weight="800" font-size="${name.s}" fill="${p.accent}">${esc(name.l[0] || business)}</text>
    ${site ? `<text x="${W - 90}" y="${H - 74}" text-anchor="end" font-family="Poppins" font-weight="500" font-size="34" fill="#ffffff" opacity="0.85">${esc(site)}</text>` : ''}
  </svg>`;
  return new Resvg(svg, { font: FONT_OPTS, fitTo: { mode: 'width', value: W } }).render().asPng();
}

// ---------- platform access with the service key (fetched from Supabase at run time, never printed) ----------
let KEY = null;
async function serviceKey() {
  if (KEY) return KEY;
  const r = await fetch(`https://api.supabase.com/v1/projects/${REF}/api-keys?reveal=true`, { headers: { Authorization: 'Bearer ' + process.env.SUPABASE_ACCESS_TOKEN }, signal: AbortSignal.timeout(30000) });
  const j = await r.json().catch(() => []);
  const k = (Array.isArray(j) ? j : []).find((x) => x.name === 'service_role' || x.type === 'secret');
  if (!r.ok || !k || !k.api_key) throw new Error('could not get the platform key (' + r.status + ')');
  KEY = k.api_key; return KEY;
}
async function rest(p, opts = {}) {
  const k = await serviceKey();
  const r = await fetch(`${SB}/rest/v1/${p}`, Object.assign({}, opts, { signal: AbortSignal.timeout(60000),
    headers: Object.assign({ apikey: k, Authorization: 'Bearer ' + k, 'content-type': 'application/json', Prefer: 'return=representation' }, opts.headers || {}) }));
  const t = await r.text(); let j; try { j = t ? JSON.parse(t) : null; } catch (e) { j = t; }
  if (!r.ok) throw new Error('platform ' + r.status + ' ' + mask(typeof j === 'string' ? j : JSON.stringify(j)).slice(0, 200));
  return j;
}
async function upload(objectPath, png) {
  const k = await serviceKey();
  const r = await fetch(`${SB}/storage/v1/object/growth-assets/${objectPath}`, { method: 'POST', signal: AbortSignal.timeout(60000), headers: { apikey: k, Authorization: 'Bearer ' + k, 'content-type': 'image/png', 'x-upsert': 'false' }, body: png });
  if (!r.ok) throw new Error('upload ' + r.status);
}
async function brandPhotos(clientId) {
  const k = await serviceKey();
  const r = await fetch(`${SB}/storage/v1/object/list/growth-assets`, { method: 'POST', signal: AbortSignal.timeout(30000), headers: { apikey: k, Authorization: 'Bearer ' + k, 'content-type': 'application/json' }, body: JSON.stringify({ prefix: `${clientId}/brand/`, limit: 50 }) });
  const list = (await r.json().catch(() => [])).filter((f) => /\.(jpe?g|png)$/i.test(f.name || '') && !/logo/i.test(f.name) && (f.metadata || {}).size < 8e6);
  const out = [];
  for (const f of list.slice(0, 6)) {
    const g = await fetch(`${SB}/storage/v1/object/growth-assets/${clientId}/brand/${f.name}`, { headers: { apikey: k, Authorization: 'Bearer ' + k }, signal: AbortSignal.timeout(60000) });
    if (g.ok) out.push({ buf: Buffer.from(await g.arrayBuffer()), type: /png$/i.test(f.name) ? 'image/png' : 'image/jpeg' });
  }
  return out;
}
const setting = async (key, dflt) => { const r = await rest(`site_settings?key=eq.${encodeURIComponent(key)}&select=value`); return r && r[0] ? r[0].value : dflt; };
const audit = (action, entity, id, after, note) => rest('audit_log', { method: 'POST', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ actor_kind: 'service', action, entity, entity_id: String(id), after: after || null, note: note || null }) });

async function telegram(text) {
  const t = process.env.TELEGRAM_BOT_TOKEN, o = process.env.TELEGRAM_OWNER_ID; if (!t || !o) return;
  try { await fetch(`https://api.telegram.org/bot${t}/sendMessage`, { method: 'POST', signal: AbortSignal.timeout(30000), headers: { 'content-type': 'application/json' }, body: JSON.stringify({ chat_id: o, text: String(text).slice(0, 3900) }) }); } catch (e) {}
}

// ---------- 1) Digital Growth drafts ----------
const DRAFT_SYSTEM = `You write social media posts for a Kenyan small business, as its social media manager at TECH na PESA.
Rules:
- British English only. Warm, clear, specific to this business. No hype and no exaggerated claims.
- Use only facts in the brief. Never invent prices, offers, awards, customer names, testimonials, statistics, opening hours or results.
- Never ask people to comment, like, share, tag or type anything. End each caption with one natural, specific question, or with a simple way to reach the business (WhatsApp or call) if the brief gives a number.
- Plain text: no emojis, no hashtags except at most two at the very end, no bullet symbols, no dashes of any kind, no decorative punctuation.
- Never use these words: testament, whether, game changer, unlock, delve, dive in, buckle up, revolutionise, supercharge, are you ready.
- Each post covers a different angle: a product or service, a helpful tip for customers, behind the scenes, why choose the business, an upcoming offer only if the brief names one.
Return JSON: {"posts":[{"platform":"facebook","title":"calendar title, max 6 words","headline":"poster headline, max 7 words","sub":"poster sub line, max 14 words","caption":"the caption, 40 to 120 words"}]}`;

async function drafts(brief, count, instructions) {
  const plats = (brief.platforms && brief.platforms.length ? brief.platforms : ['facebook']);
  const user = `Business brief (JSON): ${JSON.stringify({ name: brief.business_name, category: brief.category, town: brief.town, county: brief.county, about: brief.description, products: brief.products, customers: brief.audience, goals: brief.objectives, offers_coming_up: brief.promotions })}
Write ${count} posts. Spread them across these platforms in turn: ${plats.join(', ')}.${instructions ? ' Staff instructions: ' + instructions : ''}`;
  let posts = [];
  for (let attempt = 0; attempt < 3 && posts.length < count; attempt++) {
    const out = await gemini(DRAFT_SYSTEM, user);
    for (const p of (out.posts || [])) {
      const caption = clean(p.caption), headline = clean(p.headline).replace(/[.!]+$/, ''), sub = clean(p.sub || '');
      if (caption.length < 40 || !ok(caption + ' ' + headline + ' ' + sub)) continue;
      posts.push({ platform: plats.includes(p.platform) ? p.platform : plats[posts.length % plats.length], title: clean(p.title).slice(0, 120) || headline.slice(0, 120), headline, sub, caption });
      if (posts.length >= count) break;
    }
  }
  return posts;
}

async function runJobs() {
  const jobs = await rest('agent_jobs?status=eq.queued&order=created_at.asc&limit=5&select=id,client_id,kind,payload,attempts');
  for (const j of jobs || []) {
    await rest(`agent_jobs?id=eq.${j.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'sent', attempts: (j.attempts || 0) + 1, updated_at: new Date().toISOString() }) });
    try {
      let response;
      if (j.kind === 'content_request') {
        const c = (await rest(`growth_clients?id=eq.${j.client_id}&select=id,status,business_name,brand_colours`))[0];
        if (!c || !['approved', 'trial_active', 'subscribed'].includes(c.status)) response = { note: 'client not active; nothing written' };
        else {
          const count = Math.max(1, Math.min(10, Number(j.payload.count) || 3));
          const posts = await drafts(j.payload, count, j.payload.instructions || '');
          const ids = []; const start = nowEAT(); start.setUTCHours(12 - 3, 30, 0, 0);
          const photos = await brandPhotos(c.id).catch(() => []);
          for (let i = 0; i < posts.length; i++) {
            const p = posts[i];
            const png = poster({ business: c.business_name, headline: p.headline, sub: p.sub, colours: c.brand_colours, photo: photos.length ? photos[i % photos.length] : null });
            const file = `${c.id}/content/agent-${j.id}-${i + 1}.png`;
            await upload(file, png);
            const when = new Date(start.getTime() + (i + 1) * 2 * 86400000).toISOString();   // a suggestion: every second day at 12:30, staff can change it
            const row = (await rest('content_items', { method: 'POST', body: JSON.stringify({ client_id: c.id, platform: p.platform, title: p.title, caption: p.caption, media_paths: [file], scheduled_for: when, status: 'draft', source: 'agent' }) }))[0];
            ids.push(row.id);
          }
          response = { drafts: ids.length, content_items: ids };
          if (ids.length) await telegram(`TECH na PESA: the agent wrote ${ids.length} draft post${ids.length > 1 ? 's' : ''} for ${c.business_name}. Check them in Admin, Digital Growth, then send them to the client.`);
        }
      } else {
        response = { note: 'recorded by the agent; no automatic action for ' + j.kind };   // pause, resume, end and set up need no automatic step today
      }
      await rest(`agent_jobs?id=eq.${j.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'acknowledged', response, error: null, updated_at: new Date().toISOString() }) });
      if (j.client_id) await rest(`growth_clients?id=eq.${j.client_id}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ agent_status: 'acknowledged' }) });
      console.log(`job ${j.id} ${j.kind}: done`);
    } catch (e) {
      const failed = (j.attempts || 0) + 1 >= 3;
      await rest(`agent_jobs?id=eq.${j.id}`, { method: 'PATCH', body: JSON.stringify({ status: failed ? 'failed' : 'queued', error: mask(e.message).slice(0, 300), updated_at: new Date().toISOString() }) });
      if (failed && j.client_id) await rest(`growth_clients?id=eq.${j.client_id}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ agent_status: 'failed' }) });
      console.log(`job ${j.id} ${j.kind}: ${failed ? 'failed' : 'will retry'}`);
      if (failed) await telegram(`TECH na PESA: an agent job failed three times (${j.kind}). Work it by hand in Admin, Digital Growth, Agent jobs.`);
    }
  }
}

// ---------- 2) site content to the owner's Pages ----------
const PROMOS = [
  { key: 'directory', path: '/businesses/', brief: 'The TECH na PESA business directory: find businesses across all 47 counties by category and county, then call, WhatsApp or send an enquiry in one tap.' },
  { key: 'list-free', path: '/account/businesses/', brief: 'Business owners can list their business free on TECH na PESA, with photos, products, prices, opening hours, a WhatsApp button and enquiries from customers. Every listing is checked before it goes live.' },
  { key: 'digital-growth', path: '/digital-growth/', brief: 'TECH na PESA Digital Growth: professional social media management for Kenyan businesses with a 14 day free trial. The business approves every post before it goes out. Nothing is charged when the trial ends.' },
  { key: 'business-connect', path: '/business-connect/', brief: 'TECH na PESA Business Connect: practical help to get a business found online, including Google Business Profile, WhatsApp Business set up and product catalogues.' },
];
const SHARE_SYSTEM = `You write Facebook posts for the TECH na PESA Page (technology, money and business growth for Kenyans).
Rules: British English only. Friendly, plain and specific. Use only the facts given; never invent prices, offers, reviews, numbers or claims.
Never ask people to comment, like, share, tag or type anything. A closing question is optional (owner, 25 Dec 2026: not every post must end with a question): use one only when it fits naturally, in about one post in three; otherwise end on a strong, clear final line. No emojis, no dashes of any kind, no bullet symbols, at most two hashtags at the end.
Never use: testament, whether, game changer, unlock, delve, dive in, buckle up, revolutionise, supercharge, are you ready.
The link is added under your text automatically; do not write a web address.
Return JSON: {"caption":"40 to 90 words"}`;

async function pageToken(pageId) {
  const r = await fetch(`https://graph.facebook.com/${GV}/me/accounts?limit=100&fields=id,name,access_token`, { headers: { Authorization: 'Bearer ' + (process.env.FB_USER_TOKEN || '') }, signal: AbortSignal.timeout(30000) });
  const j = await r.json().catch(() => ({})); const m = (j.data || []).find((x) => x.id === pageId);
  return m ? { token: m.access_token, name: m.name } : null;
}

async function runShares() {
  if (PAUSED) { console.log('shares: agent paused'); return; }
  const mode = await setting('social.share_mode', 'off');
  if (mode !== 'auto') { console.log('shares: switched off'); return; }
  const h = nowEAT().getUTCHours(); if (h < 8 || h > 20) { console.log('shares: outside posting hours'); return; }
  const pages = await setting('social.share_pages', ['techpulse']); const perDay = Number(await setting('social.shares_per_day', 2)) || 2;
  for (const key of pages) {
    const fbp = FB_PAGES[key]; if (!fbp) continue;
    const since = new Date(Date.now() - 24 * 3600000).toISOString();
    const recent = await rest(`social_shares?page_key=eq.${key}&status=eq.posted&posted_at=gte.${since}&select=posted_at&order=posted_at.desc`);
    if (recent.length >= perDay) { console.log(`shares ${key}: daily limit reached`); continue; }
    if (recent[0] && Date.now() - Date.parse(recent[0].posted_at) < 4 * 3600000) { console.log(`shares ${key}: too soon after the last one`); continue; }
    // pick: a new listing whose owner allowed sharing, otherwise a promotion not used on this Page for 7 days
    const done = new Set((await rest(`social_shares?page_key=eq.${key}&kind=eq.listing&status=in.(planned,posted)&select=ref`)).map((x) => x.ref));
    const listings = (await rest('businesses?status=eq.published&share_ok=is.true&select=id,slug,name,tagline,description,town,category_id&order=published_at.asc&limit=50')).filter((b) => !done.has(b.id));
    let item;
    if (listings.length) {
      const b = listings[0]; const cat = b.category_id ? ((await rest(`categories?id=eq.${b.category_id}&select=name`))[0] || {}).name : '';
      item = { kind: 'listing', ref: b.id, link: `${SITE}/b/${b.slug}`, brief: `Introduce a business just listed on TECH na PESA, so people nearby know about it. Name: ${b.name}. Category: ${cat || 'business'}. Town: ${b.town || 'Kenya'}. In their words: ${b.tagline || ''} ${String(b.description || '').slice(0, 500)}` };
    } else {
      const week = new Date(Date.now() - 7 * 86400000).toISOString();
      const used = new Set((await rest(`social_shares?page_key=eq.${key}&kind=eq.promo&status=eq.posted&posted_at=gte.${week}&select=ref`)).map((x) => x.ref));
      const promoGap = await rest(`social_shares?page_key=eq.${key}&kind=eq.promo&status=eq.posted&posted_at=gte.${new Date(Date.now() - 3 * 86400000).toISOString()}&select=id`);
      const pr = PROMOS.find((p) => !used.has(p.key));
      if (!pr || promoGap.length) { console.log(`shares ${key}: nothing new to share`); continue; }
      item = { kind: 'promo', ref: pr.key, link: SITE + pr.path, brief: pr.brief };
    }
    const pg = await pageToken(fbp.id);
    if (!pg) { console.log(`shares ${key}: no posting key for the Page`); continue; }
    if (fbp.mustBeNamed && !fbp.mustBeNamed.test(pg.name)) {
      console.log(`shares ${key}: the Page is not renamed yet, nothing posted`);
      if (h === 9) await telegram('TECH na PESA: site sharing is on, but the Rentnyumba.com Page has not been renamed to TECH na PESA yet, so nothing is posted there. Rename it on Facebook and sharing starts on the next hourly run.');
      continue;
    }
    let caption = '';
    for (let i = 0; i < 3 && !caption; i++) { const c = clean((await gemini(SHARE_SYSTEM, item.brief)).caption || ''); if (c.length >= 40 && ok(c) && !/https?:\/\//.test(c)) caption = c; }
    if (!caption) { console.log(`shares ${key}: no caption passed the checks`); continue; }
    const row = (await rest('social_shares', { method: 'POST', body: JSON.stringify({ kind: item.kind, ref: item.ref, page_key: key, link: item.link, caption }) }))[0];
    try {
      const r = await fetch(`https://graph.facebook.com/${GV}/${fbp.id}/feed`, { method: 'POST', signal: AbortSignal.timeout(60000), headers: { Authorization: 'Bearer ' + pg.token }, body: new URLSearchParams({ message: caption, link: item.link }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.id) throw new Error('facebook ' + r.status + ' ' + mask(JSON.stringify(j)).slice(0, 200));
      await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'posted', fb_post_id: j.id, posted_at: new Date().toISOString() }) });
      await audit('social.shared', 'social_share', row.id, { page: key, kind: item.kind, ref: item.ref, fb_post_id: j.id });
      console.log(`shares ${key}: posted a ${item.kind}`);
    } catch (e) {
      await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'failed', error: mask(e.message).slice(0, 300) }) });
      console.log(`shares ${key}: failed`);
      await telegram('TECH na PESA: a site share to Facebook failed. Details are in Admin, Social sharing.');
    }
  }
}

// ---------- 3) the TECH na PESA Page, run by the agent (owner, 17 Nov 2026) ----------
// Three designed posts a day: 7:30am a question, 12:30pm a tip or site content, 6:30pm Kenyan tech and money news.
// Every post is a poster with a caption; the website link always goes in the first comment, never in the post.
// News comes only from real reports by Kenyan tech and business outlets, rewritten in our words, checked against the
// report, and credited. Switch off with Admin, Settings, social.page_plan = off (or the PAUSE file).
const crypto = require('crypto');
const PAGE_KEY = 'techpulse';
const SLOTS = [{ name: 'morning', hour: 7, kind: 'question' }, { name: 'midday', hour: 12, kind: 'midday' }, { name: 'evening', hour: 18, kind: 'news' }];
const MIDDAY = { 0: 'tip', 1: 'challenge', 2: 'tip', 3: 'site', 4: 'tip', 5: 'challenge', 6: 'site' };   // by weekday, Sunday = 0
const NEWS_FEEDS = [
  { name: 'Techweez', url: 'https://techweez.com/feed/' },
  { name: 'TechTrendsKE', url: 'https://www.techtrendske.co.ke/feed/' },
  { name: 'Kenyan Wall Street', url: 'https://kenyanwallstreet.com/feed/' },
  { name: 'TechCabal', url: 'https://techcabal.com/feed/', kenyaOnly: true },
  { name: 'Techish Kenya', url: 'https://techish.co.ke/feed/' },
  { name: 'HapaKenya', url: 'https://hapakenya.com/feed/' },
  { name: 'Capital FM Business', url: 'https://www.capitalfm.co.ke/business/feed/' },
  { name: 'Kenyans.co.ke', url: 'https://www.kenyans.co.ke/feeds/news', kenyaOnly: false, money: true },
];
const TIP_TOPICS = ['keeping your M-PESA PIN safe', 'spotting fake M-PESA messages', 'saving with M-Shwari, KCB M-PESA or a chama', 'making your phone battery last longer',
  'freeing up storage on an Android phone', 'two step verification on WhatsApp', 'spotting online job scams', 'buying a second hand phone safely', 'using Google Maps to get customers to your shop',
  'setting up a free Google Business Profile', 'using WhatsApp Business labels and catalogues', 'budgeting a monthly salary', 'tracking small business sales on your phone',
  'avoiding loan app traps', 'protecting your ID number online', 'backing up photos and contacts', 'saving mobile data', 'making better product photos with a phone',
  'writing a strong CV on your phone', 'using free online courses to learn a skill', 'separating business money from personal money', 'pricing your products or services',
  'recognising SIM swap fraud', 'safe online shopping in Kenya', 'using Fuliza wisely', 'keeping a simple emergency fund', 'getting more from Facebook Marketplace',
  'creating strong passwords you can remember', 'checking a business is real before paying', 'turning a hobby into side income'];
const QUESTION_TOPICS = ['the first phone you ever owned', 'the best money lesson you learnt the hard way', 'an app you cannot live without', 'how you save money each month',
  'a side hustle that worked for you', 'what you would do with KSh 10,000 to start a business', 'the most useful thing you learnt on YouTube', 'how M-PESA changed your family',
  'a scam message you once received', 'the skill every young Kenyan should learn', 'buying online versus buying in the shop', 'chamas: are they still worth it',
  'working from home in Kenya', 'the one tech gadget you would buy next', 'how much data you use in a week', 'money habits you learnt from your parents',
  'a local business you love and why', 'what makes you trust an online seller', 'cash or M-PESA in your daily life', 'the job that will matter most in ten years'];
const PAGE_RULES = `Rules: British English only. Friendly, plain and specific, written for ordinary Kenyans. No emojis, no dashes of any kind, no bullet symbols, no hashtags.
Never ask people to comment, like, share, tag, type or vote. A closing question is optional (owner, 25 Dec 2026: not every post must end with a question): use one only when it fits naturally, in about one post in three; otherwise end on a strong, clear final line.
Never use: testament, whether, game changer, unlock, delve, dive in, buckle up, revolutionise, supercharge, are you ready.
Never write a web address; the link is added in the first comment automatically.`;
const sha = (s) => crypto.createHash('sha1').update(String(s)).digest('hex').slice(0, 16);
const strip = (h) => String(h || '').replace(/<!\[CDATA\[|\]\]>/g, '').replace(/<(script|style)[\s\S]*?<\/\1>/gi, ' ').replace(/<[^>]+>/g, ' ')
  .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&#8217;|&rsquo;/g, "'").replace(/&#8216;|&lsquo;/g, "'").replace(/&#8220;|&#8221;|&ldquo;|&rdquo;/g, '"').replace(/&#8211;|&#8212;/g, ', ')
  .replace(/&#(\d+);/g, (m, n) => String.fromCharCode(+n)).replace(/&[a-z]+;/g, ' ').replace(/\s+/g, ' ').trim();
const tag = (x, t) => { const m = x.match(new RegExp(`<${t}[^>]*>([\\s\\S]*?)</${t}>`, 'i')); return m ? m[1] : ''; };

async function feedItems() {
  const out = [];
  for (const f of NEWS_FEEDS) {
    try {
      const r = await fetch(f.url, { headers: { 'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36', accept: 'application/rss+xml, application/xml, text/xml, */*' }, signal: AbortSignal.timeout(30000) });
      if (!r.ok) { console.log(`news: ${f.name} ${r.status}`); continue; }
      const xml = await r.text();
      for (const it of xml.split(/<item[\s>]/i).slice(1, 25)) {
        const title = strip(tag(it, 'title')), link = strip(tag(it, 'link')), when = Date.parse(strip(tag(it, 'pubDate')));
        const text = strip(tag(it, 'content:encoded') || tag(it, 'description'));
        if (!title || !/^https:\/\//.test(link) || !when || Date.now() - when > 36 * 3600000 || text.length < 250) continue;
        if (f.kenyaOnly && !/kenya|nairobi|safaricom|m-pesa/i.test(title + ' ' + text)) continue;
        if (f.money && !/m-pesa|mpesa|safaricom|airtel|bank|loan|cbk|kra|tax|fuliza|phone|internet|data|digital|app|online|startup|fintech|business|shilling|price/i.test(title)) continue;
        out.push({ source: f.name, title, link, when, text: text.slice(0, 5000) });
      }
    } catch (e) { console.log(`news: ${f.name} unreachable`); }
  }
  return out.sort((a, b) => b.when - a.when);
}

async function planNews() {
  const used = new Set((await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=eq.news&select=ref`)).map((x) => x.ref));
  const items = (await feedItems()).filter((i) => !used.has('news:' + sha(i.link)) && !used.has('news:' + sha(i.title.toLowerCase())));
  if (!items.length) return null;
  const list = items.slice(0, 15).map((i, n) => `${n}. [${i.source}] ${i.title}: ${i.text.slice(0, 300)}`).join('\n');
  const pick = await gemini(`You choose one news story for the TECH na PESA Facebook Page (technology, money and business for ordinary Kenyans).
Choose the story most useful or interesting to ordinary Kenyans: mobile money, phones, internet, banks and saving, jobs and skills, small business, prices of digital services, Kenyan startups.
Never choose politics, crime, court cases, deaths, accidents, health claims, adverts or press releases that only promote one product. If none fit, return -1.
Return JSON: {"index": number}`, list);
  const first = items[Number(pick.index)];
  if (!first) return null;
  const order = [first].concat(items.filter((x) => x !== first).slice(0, 2));   // if a story keeps failing the check, try the next one
  for (const it of order) {
    let feedback = '';
    for (let t = 0; t < 3; t++) {
      const w = await gemini(`You write news posts for the TECH na PESA Facebook Page. Rewrite the report below fully in your own words.
Use ONLY facts in the report. Never add numbers, names, dates, prices, quotes or claims that are not in it. Keep figures exactly as given. Do not add background knowledge of your own.
${PAGE_RULES}
Return JSON: {"caption":"80 to 150 words: what happened, why it matters to ordinary Kenyans, and, only if it fits naturally, a closing question","headline":"poster headline, at most 8 words","sub":"poster line, at most 14 words"}`,
        `Source: ${it.source}\nTitle: ${it.title}\nReport: ${it.text}${feedback}`);
      const caption = clean(w.caption), headline = clean(w.headline).replace(/[.!]+$/, ''), sub = clean(w.sub || '');
      if (caption.length < 200 || !ok(caption + ' ' + headline + ' ' + sub) || /https?:\/\/|www\./i.test(caption)) continue;
      const check = await gemini('You are a careful fact checker. Compare the post with the report. List only real factual claims in the post (numbers, names, dates, events, quotes) that the report does not support or that contradict it. Opinions, the closing question and general phrasing about why it matters to readers are fine. Return JSON: {"unsupported": ["..."]}',
        `REPORT:\n${it.text}\n\nPOST:\n${headline}\n${caption}`);
      const bad = (check.unsupported || []).filter(Boolean);
      if (bad.length) { console.log('news: a draft failed the fact check, writing again'); feedback = `\n\nYour last draft included claims the report does not support. Leave these out: ${bad.join('; ')}`; continue; }
      return { kind: 'news', ref: 'news:' + sha(it.link), headline, sub: `Source: ${it.source}`, caption: caption + `\n\nSource: ${it.source}`, report: it,
        comment: `More Kenyan tech and money stories, and a community where you can share your own: ${SITE}/community/`, link: SITE + '/community/', alsoRef: 'news:' + sha(it.title.toLowerCase()) };
    }
  }
  return null;
}

async function leastUsed(kind, topics) {
  const rows = await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=eq.${kind}&select=ref,created_at&order=created_at.desc&limit=200`);
  const seen = new Map(rows.map((r) => [r.ref, Date.parse(r.created_at)]));
  const fresh = topics.filter((t) => !seen.has(`${kind}:${t}`));
  return fresh.length ? fresh[Math.floor(Math.random() * fresh.length)] : topics.slice().sort((a, b) => seen.get(`${kind}:${a}`) - seen.get(`${kind}:${b}`))[0];
}

async function planTip() {
  const topic = await leastUsed('tip', TIP_TOPICS);
  for (let t = 0; t < 3; t++) {
    const w = await gemini(`You write practical tip posts for the TECH na PESA Facebook Page (technology and money for ordinary Kenyans).
Give three to five clear, safe steps people can follow today. Never state fees, charges, interest rates, USSD codes, phone numbers, prices or statistics. No medical, legal or investment advice.
${PAGE_RULES}
Return JSON: {"caption":"80 to 140 words","headline":"poster headline, at most 7 words","sub":"poster line, at most 12 words"}`, `Topic: ${topic}`);
    const caption = clean(w.caption), headline = clean(w.headline).replace(/[.!]+$/, ''), sub = clean(w.sub || '');
    if (caption.length >= 200 && ok(caption + ' ' + headline + ' ' + sub) && !/https?:\/\/|www\.|\*\d+#|ksh\s?\d|\d+\s?%/i.test(caption))
      return { kind: 'tip', ref: 'tip:' + topic, topic, headline, sub, caption, comment: `More practical tech and money tips for Kenyans: ${SITE}/`, link: SITE + '/' };
  }
  return null;
}

async function planQuestion() {
  const topic = await leastUsed('question', QUESTION_TOPICS);
  for (let t = 0; t < 3; t++) {
    const w = await gemini(`You write the morning question for the TECH na PESA Facebook Page (technology and money for ordinary Kenyans). One warm, specific question people enjoy answering from their own life, with one or two short lines of context before it.
${PAGE_RULES}
Return JSON: {"caption":"25 to 60 words, ending with the question","headline":"the question for the poster, at most 10 words, ending with a question mark"}`, `Theme: ${topic}`);
    const caption = clean(w.caption), headline = clean(w.headline);
    if (caption.length >= 60 && /\?\s*$/.test(caption) && ok(caption + ' ' + headline) && !/https?:\/\//.test(caption))
      return { kind: 'question', ref: 'question:' + topic, headline, sub: 'Good morning from TECH na PESA', caption, comment: `Real stories from Kenyans on tech and money, and this week's challenge: ${SITE}/community/`, link: SITE + '/community/' };
  }
  return null;
}

async function siteCaption(brief, kind) {
  for (let t = 0; t < 3; t++) {
    const w = await gemini(`You write Facebook posts for the TECH na PESA Page about content on the TECH na PESA website. Use only the facts given; never invent prices, prizes, dates, numbers or claims.
${PAGE_RULES}
Return JSON: {"caption":"50 to 110 words","headline":"poster headline, at most 7 words","sub":"poster line, at most 12 words"}`, `Kind: ${kind}\n${brief}`);
    const caption = clean(w.caption), headline = clean(w.headline).replace(/[.!]+$/, ''), sub = clean(w.sub || '');
    if (caption.length >= 120 && ok(caption + ' ' + headline + ' ' + sub) && !/https?:\/\/|www\./i.test(caption)) return { caption, headline, sub };
  }
  return null;
}

async function planChallenge() {
  const ch = (await rest('challenge_list?phase=in.(open,voting)&order=opens_at.desc&limit=1&select=id,number,slug,title,question,brief,prize,sponsor_name,entries_close_at,voting_close_at,phase,entries'))[0];
  if (!ch) return null;
  const day = nowEAT().toISOString().slice(0, 10);
  const fmt = (d) => new Date(d).toLocaleString('en-KE', { weekday: 'long', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Nairobi' });
  const brief = `Challenge ${String(ch.number).padStart(2, '0')}: ${ch.title}. ${ch.question || ''} ${String(ch.brief || '').slice(0, 500)} Prize: ${ch.prize || 'airtime'}. ${ch.sponsor_name ? 'Sponsored by ' + ch.sponsor_name + '.' : ''}
Stage now: ${ch.phase === 'open' ? 'entries are open until ' + fmt(ch.entries_close_at) : 'voting is open until ' + fmt(ch.voting_close_at)}. Entries so far: ${ch.entries}. Entry and voting are free.`;
  const w = await siteCaption(brief, ch.phase === 'open' ? 'invite people to enter the weekly challenge' : 'invite people to read the entries and vote');
  if (!w) return null;
  return { kind: 'challenge', ref: `challenge:${ch.id}:${day}`, ...w, comment: `${ch.phase === 'open' ? 'Enter' : 'Read the entries and vote'} here: ${SITE}/c/${ch.slug}`, link: `${SITE}/c/${ch.slug}` };
}

async function planSite() {
  const done = new Set((await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=in.(story,listing)&status=eq.posted&select=ref`)).map((x) => x.ref));
  const since = new Date(Date.now() - 14 * 86400000).toISOString();
  const story = (await rest(`community_feed?published_at=gte.${since}&challenge_id=is.null&order=like_count.desc,published_at.desc&limit=10&select=id,slug,title,body,author_name,author_county`)).find((s) => !done.has(s.id));
  if (story) {
    const w = await siteCaption(`A reader story published on the TECH na PESA community. Title: ${story.title}. By ${story.author_name}${story.author_county ? ' from ' + story.author_county : ''}. Story: ${String(story.body).slice(0, 900)}
Introduce the story and its writer warmly, give a taste of it without retelling all of it, and mention that anyone can publish their own story on TECH na PESA and the best one each month wins a prize.`, 'reader story');
    if (w) return { kind: 'story', ref: story.id, ...w, comment: `Read ${story.author_name}'s full story here: ${SITE}/s/${story.slug}`, link: `${SITE}/s/${story.slug}` };
  }
  const listing = (await rest('businesses?status=eq.published&share_ok=is.true&select=id,slug,name,tagline,description,town&order=published_at.desc&limit=20')).find((b) => !done.has(b.id));
  if (listing) {
    const w = await siteCaption(`A business just listed on the TECH na PESA directory. Name: ${listing.name}. Town: ${listing.town || 'Kenya'}. In their words: ${listing.tagline || ''} ${String(listing.description || '').slice(0, 500)}`, 'new business listing');
    if (w) return { kind: 'listing', ref: listing.id, ...w, comment: `See ${listing.name} on TECH na PESA: ${SITE}/b/${listing.slug}`, link: `${SITE}/b/${listing.slug}` };
  }
  const promos = PROMOS.concat([
    { key: 'institutions', path: '/institutions/', brief: 'TECH na PESA for institutions: schools, clinics, SACCOs and organisations get designed weekly posts they approve first, a Google Business Profile, and sponsored community challenges that put their name in front of local people. Every package starts with a free trial.' },
    { key: 'community', path: '/vibe/', brief: 'TnPVibe is the free TECH na PESA community for adults: make friends, follow people, join communities, chat in private and earn points for airtime. Creating an account is free and takes a minute; nobody has to post anything.' }]);
  const week = new Date(Date.now() - 10 * 86400000).toISOString();
  const used = new Set((await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=eq.promo&status=eq.posted&posted_at=gte.${week}&select=ref`)).map((x) => x.ref));
  const pr = promos.find((p) => !used.has(p.key));
  if (!pr) return null;
  const w = await siteCaption(pr.brief, 'website feature');
  return w ? { kind: 'promo', ref: pr.key, ...w, comment: `Find out more: ${SITE}${pr.path}`, link: SITE + pr.path } : null;
}

// Every news story and tip the Page posts also becomes a full article on technapesa.co.ke (owner, 17 Nov 2026),
// and the Facebook post's first comment links to it. News articles are written only from the report and fact checked.
const slugify = (t) => String(t).toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 80) || 'article';
async function uploadPublic(objectPath, png) {
  const k = await serviceKey();
  const r = await fetch(`${SB}/storage/v1/object/site-media/${objectPath}`, { method: 'POST', signal: AbortSignal.timeout(60000), headers: { apikey: k, Authorization: 'Bearer ' + k, 'content-type': 'image/png', 'x-upsert': 'true' }, body: png });
  if (!r.ok) throw new Error('upload ' + r.status);
  return `${SB}/storage/v1/object/public/site-media/${objectPath}`;
}
async function writeArticle(post, png) {
  if (!['news', 'tip'].includes(post.kind)) return null;
  const done = await rest(`articles?origin_ref=eq.${encodeURIComponent(post.ref)}&select=slug`);
  if (done.length) return done[0].slug;
  const news = post.kind === 'news';
  const brief = news ? `Source: ${post.report.source}\nTitle: ${post.report.title}\nReport: ${post.report.text}` : `Topic: ${post.topic}\nThe Facebook post said: ${post.caption}`;
  const system = news
    ? `You write news articles for the TECH na PESA website (technology and money for ordinary Kenyans). Rewrite the report fully in your own words.
Use ONLY facts in the report. Never add numbers, names, dates, prices, quotes or claims that are not in it. No background knowledge of your own.
British English, plain and clear, short paragraphs separated by a blank line. No dashes, no emojis, no bullet symbols, no web addresses.
Return JSON: {"title":"at most 12 words","dek":"one sentence summary, at most 30 words","category":"one of technology, money, mpesa, business, opportunities","body":"250 to 450 words: what happened, the key facts, and what it means for ordinary Kenyans"}`
    : `You write practical guides for the TECH na PESA website (technology and money for ordinary Kenyans).
Expand the topic into a clear, safe, step by step guide. Never state fees, charges, interest rates, USSD codes, phone numbers, prices or statistics. No medical, legal or investment advice.
British English, short paragraphs separated by a blank line; you may use up to three short subheadings written as lines starting with "## ". No dashes, no emojis, no bullet symbols, no web addresses.
Return JSON: {"title":"at most 12 words","dek":"one sentence summary, at most 30 words","category":"one of technology, money, mpesa, business, guides","body":"300 to 500 words"}`;
  for (let t = 0; t < 2; t++) {
    const w = await gemini(system, brief);
    const title = clean(w.title).replace(/[.!]+$/, ''), dek = clean(w.dek || ''), body = String(w.body || '').split(/\n+/).map((x) => clean(x)).filter(Boolean).join('\n\n');
    if (title.length < 8 || body.length < 900 || !ok(title + ' ' + dek + ' ' + body) || /https?:\/\/|www\./i.test(body)) continue;
    if (!news && /\*\d+#|ksh\s?\d|\d+\s?%/i.test(body)) continue;
    if (news) {
      const check = await gemini('You are a careful fact checker. List only real factual claims in the article (numbers, names, dates, events, quotes) that the report does not support or that contradict it. Return JSON: {"unsupported": ["..."]}', `REPORT:\n${post.report.text}\n\nARTICLE:\n${title}\n${dek}\n${body}`);
      if ((check.unsupported || []).filter(Boolean).length) { console.log('article: failed the fact check'); continue; }
    }
    const cat = ['technology', 'money', 'mpesa', 'business', 'opportunities', 'guides'].includes(w.category) ? w.category : (news ? 'technology' : 'guides');
    let slug = slugify(title);
    if ((await rest(`articles?slug=eq.${slug}&select=id`)).length) slug = `${slug}-${Date.now().toString(36).slice(-4)}`;
    let cover = null;
    try { cover = await uploadPublic(`articles/${slug}.png`, png); } catch (e) { console.log('article: cover upload failed'); }
    await rest('articles', { method: 'POST', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ slug, title, dek: dek.slice(0, 300), body, category: cat, cover_url: cover, cover_alt: post.headline,
      source_name: news ? post.report.source : null, source_url: news ? post.report.link : null, origin: 'agent', origin_ref: post.ref, status: 'published' }) });
    console.log(`article: published ${post.kind}`);
    return slug;
  }
  return null;
}

async function fbPhoto(pg, png, caption, type = 'image/png') {
  const fd = new FormData();
  fd.append('source', new Blob([png], { type }), type === 'image/png' ? 'post.png' : 'photo.jpg');
  fd.append('message', caption); fd.append('published', 'true');
  const r = await fetch(`https://graph.facebook.com/${GV}/${FB_PAGES[PAGE_KEY].id}/photos`, { method: 'POST', headers: { Authorization: 'Bearer ' + pg.token }, body: fd, signal: AbortSignal.timeout(120000) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !(j.post_id || j.id)) throw new Error('facebook ' + r.status + ' ' + mask(JSON.stringify(j)).slice(0, 200));
  return j.post_id || `${FB_PAGES[PAGE_KEY].id}_${j.id}`;
}
async function fbComment(pg, postId, message) {
  for (let i = 0; i < 3; i++) {
    const r = await fetch(`https://graph.facebook.com/${GV}/${postId}/comments`, { method: 'POST', headers: { Authorization: 'Bearer ' + pg.token }, body: new URLSearchParams({ message }), signal: AbortSignal.timeout(60000) });
    const j = await r.json().catch(() => ({}));
    if (r.ok && j.id) return j.id;
    console.log('page: first comment attempt failed ' + r.status + ' ' + mask(JSON.stringify(j.error || {})).slice(0, 150));
    await new Promise((res) => setTimeout(res, 8000));
  }
  return null;
}

async function makePost(kind) {
  if (kind === 'question') return planQuestion();
  if (kind === 'news') return (await planNews()) || planTip();
  if (kind === 'tip') return planTip();
  if (kind === 'challenge') return (await planChallenge()) || (await planSite()) || planTip();
  return (await planSite()) || planTip();
}

async function runPage({ dry = false, only = null } = {}) {
  if (!dry) {
    if (PAUSED) { console.log('page: agent paused'); return; }
    if ((await setting('social.page_plan', 'on')) !== 'on') { console.log('page: switched off'); return; }
  }
  const now = nowEAT(), h = now.getUTCHours(), day = now.toISOString().slice(0, 10);
  const due = dry ? SLOTS.filter((s) => !only || s.name === only) : SLOTS.filter((s) => h >= s.hour && h < s.hour + 3);
  const out = [];
  for (const s of due) {
    const slot = `${day}:${s.name}`;
    if (!dry && (await rest(`social_shares?page_key=eq.${PAGE_KEY}&slot=eq.${encodeURIComponent(slot)}&status=in.(planned,posted)&select=id`)).length) continue;
    const kind = s.kind === 'midday' ? MIDDAY[now.getUTCDay()] : s.kind;
    let post;
    try { post = await makePost(kind); } catch (e) { console.log(`page ${s.name}: writing failed ${mask(e.message)}`); }
    if (!post) { console.log(`page ${s.name}: nothing passed the checks`); continue; }
    const png = poster({ business: 'TECH na PESA', headline: post.headline, sub: post.sub, colours: '#0b1d3a #f4b631', site: 'technapesa.co.ke' });
    if (dry) { out.push({ slot: s.name, kind: post.kind, headline: post.headline, sub: post.sub, caption: post.caption, comment: post.comment, png }); continue; }
    try {
      const slug = await writeArticle(post, png);
      if (slug) { post.link = `${SITE}/a/${slug}`; post.comment = post.kind === 'news' ? `Read the full story on TECH na PESA: ${post.link}` : `Read the full step by step guide on TECH na PESA: ${post.link}`; }
    } catch (e) { console.log('article: ' + mask(e.message)); }
    const pg = await pageToken(FB_PAGES[PAGE_KEY].id);
    if (!pg) { console.log('page: no posting key'); await telegram('TECH na PESA Page: the agent could not get the Page key, so nothing was posted. The Facebook login may need renewing.'); return; }
    if (!FB_PAGES[PAGE_KEY].mustBeNamed.test(pg.name)) { console.log('page: not renamed to TECH na PESA yet'); if (h === 9) await telegram('TECH na PESA Page: posting is ready, but the Page is not named TECH na PESA yet on Facebook, so nothing went out.'); return; }
    const row = (await rest('social_shares', { method: 'POST', body: JSON.stringify({ kind: post.kind, ref: post.ref, page_key: PAGE_KEY, link: post.link, caption: post.caption, slot, planned_for: new Date().toISOString() }) }))[0];
    try {
      const postId = await fbPhoto(pg, png, post.caption);
      const commentId = await fbComment(pg, postId, post.comment);
      await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'posted', fb_post_id: postId, comment_id: commentId, posted_at: new Date().toISOString() }) });
      if (post.alsoRef) await rest('social_shares', { method: 'POST', body: JSON.stringify({ kind: post.kind, ref: post.alsoRef, page_key: PAGE_KEY, link: post.link, status: 'skipped' }) });
      await audit('social.page_post', 'social_share', row.id, { slot, kind: post.kind, fb_post_id: postId, link_comment: Boolean(commentId) });
      console.log(`page ${s.name}: posted a ${post.kind}${commentId ? ' with the link comment' : ', link comment failed'}`);
      if (!commentId) await telegram(`TECH na PESA Page: the ${s.name} post went out, but the link comment failed. Add it by hand: ${post.comment}`);
    } catch (e) {
      await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'failed', error: mask(e.message).slice(0, 300) }) });
      console.log(`page ${s.name}: failed ${mask(e.message).slice(0, 200)}`);
      await telegram(`TECH na PESA Page: the ${s.name} post failed to publish. The agent tries again on the next hourly run.`);
    }
  }
  return out;
}

// Challenge entries: each approved entry goes on the Page with its own photo, the start of the story,
// the sponsor and the closing time; the link to read and vote goes in the first comment. Owner, 19 Nov 2026.
async function runEntries() {
  if (PAUSED) return;
  if ((await setting('social.page_plan', 'on')) !== 'on') return;
  const h = nowEAT().getUTCHours();
  if (h < 7 || h >= 21) return;                                   // daytime only
  const today = nowEAT().toISOString().slice(0, 10);
  const postedToday = await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=eq.entry&status=eq.posted&posted_at=gte.${today}T00:00:00%2B03:00&select=posted_at&order=posted_at.desc`);
  if (postedToday.length >= 6) return;                            // at most six entries a day
  if (postedToday[0] && Date.now() - new Date(postedToday[0].posted_at).getTime() < 50 * 60000) return;   // one an hour
  const ch = (await rest('challenge_list?phase=in.(open,voting)&order=opens_at.desc&limit=1&select=id,number,slug,title,prize,sponsor_name,voting_close_at'))[0];
  if (!ch) return;
  const done = new Set((await rest(`social_shares?page_key=eq.${PAGE_KEY}&kind=eq.entry&status=in.(planned,posted,skipped)&select=ref`)).map((x) => x.ref));
  const entries = await rest(`community_feed?challenge_id=eq.${ch.id}&select=id,slug,body,cover_path,author_id,author_name,published_at&order=published_at.asc&limit=100`);
  const e = entries.find((x) => !done.has(x.id) && x.cover_path);
  if (!e) return;
  const first = String(e.author_name || 'A reader').split(' ')[0];
  const story = String(e.body || '').replace(/\s+/g, ' ').trim();
  const opening = story.length > 260 ? story.slice(0, story.lastIndexOf(' ', 250)) + '...' : story;
  const closes = new Date(ch.voting_close_at).toLocaleString('en-KE', { weekday: 'long', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Nairobi' });
  const caption = `${e.author_name}'s primary school memory\n\n${opening}\n\n${first} is in the ${ch.sponsor_name ? ch.sponsor_name + ' ' : ''}Challenge on TECH na PESA. The entry with the most votes by ${closes} wins ${ch.prize}. Voting is free and takes a minute.\n\nWhat does this photo remind you of from your own primary school days?`;
  const comment = `Read ${first}'s full story and vote here: ${SITE}/s/${e.slug}`;
  if (!ok(caption)) { console.log('entries: caption failed the checks'); return; }
  const pg = await pageToken(FB_PAGES[PAGE_KEY].id);
  if (!pg || !FB_PAGES[PAGE_KEY].mustBeNamed.test(pg.name)) { console.log('entries: Page not ready'); return; }
  const img = await fetch(`${SB}/storage/v1/object/public/community-media/${e.cover_path}`, { signal: AbortSignal.timeout(60000) });
  if (!img.ok) { console.log('entries: photo not found for ' + e.slug); await rest('social_shares', { method: 'POST', body: JSON.stringify({ kind: 'entry', ref: e.id, page_key: PAGE_KEY, link: `${SITE}/s/${e.slug}`, status: 'skipped' }) }); return; }
  const photo = Buffer.from(await img.arrayBuffer());
  const type = (img.headers.get('content-type') || 'image/jpeg').split(';')[0];
  const row = (await rest('social_shares', { method: 'POST', body: JSON.stringify({ kind: 'entry', ref: e.id, page_key: PAGE_KEY, link: `${SITE}/s/${e.slug}`, caption, planned_for: new Date().toISOString() }) }))[0];
  try {
    const postId = await fbPhoto(pg, photo, caption, type);
    const commentId = await fbComment(pg, postId, comment);
    await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'posted', fb_post_id: postId, comment_id: commentId, posted_at: new Date().toISOString() }) });
    await audit('social.entry_post', 'story', e.id, { fb_post_id: postId, link_comment: Boolean(commentId) });
    const fbLink = `https://www.facebook.com/${postId}`;
    await rest('notifications', { method: 'POST', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ user_id: e.author_id, topic: 'content', title: 'Your challenge entry is on the TECH na PESA Facebook Page', body: `Share the Facebook post with friends so they vote for you: ${fbLink}`, link: `/s/${e.slug}` }) });
    console.log(`entries: posted ${e.slug}${commentId ? ' with the vote link' : ', vote link comment failed'}`);
    if (!commentId) await telegram(`TECH na PESA Page: an entry post went out, but the vote link comment failed. Add it by hand: ${comment}`);
  } catch (err) {
    await rest(`social_shares?id=eq.${row.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'failed', error: mask(err.message).slice(0, 300) }) });
    console.log('entries: failed ' + mask(err.message).slice(0, 200));
  }
}

// WhatsApp notifications through the WhatsApp Business Cloud API (needs WHATSAPP_TOKEN and WHATSAPP_PHONE_ID secrets
// and an approved utility template; see Admin, Settings, whatsapp.notifications).
async function whatsappSend() {
  try {
    const cfg = await setting('whatsapp.notifications', { on: false });
    const token = process.env.WHATSAPP_TOKEN, phoneId = process.env.WHATSAPP_PHONE_ID;
    if (!cfg.on || !token || !phoneId) return;
    await rest(`whatsapp_outbox?status=eq.queued&created_at=lt.${new Date(Date.now() - 2 * 86400000).toISOString()}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ status: 'skipped', error: 'older than two days' }) });
    const rows = await rest('whatsapp_outbox?status=eq.queued&order=id.asc&limit=40&select=id,phone,title,body,link');
    let sent = 0;
    for (const m of rows || []) {
      const params = [m.title, String(m.body || 'Open TECH na PESA for details.').slice(0, 500), `${SITE}${m.link || '/account/'}`].map((t) => ({ type: 'text', text: String(t).replace(/\s+/g, ' ').trim().slice(0, 900) }));
      const r = await fetch(`https://graph.facebook.com/v21.0/${phoneId}/messages`, { method: 'POST', signal: AbortSignal.timeout(30000), headers: { Authorization: 'Bearer ' + token, 'content-type': 'application/json' },
        body: JSON.stringify({ messaging_product: 'whatsapp', to: m.phone.replace('+', ''), type: 'template', template: { name: cfg.template || 'tnp_update', language: { code: cfg.language || 'en' }, components: [{ type: 'body', parameters: params }] } }) });
      const j = await r.json().catch(() => ({}));
      await rest(`whatsapp_outbox?id=eq.${m.id}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify(r.ok ? { status: 'sent', sent_at: new Date().toISOString() } : { status: 'failed', error: mask(JSON.stringify(j.error || r.status)).slice(0, 300) }) });
      if (r.ok) sent++;
    }
    if ((rows || []).length) console.log(`whatsapp: ${sent} of ${rows.length} sent`);
  } catch (e) { console.log('whatsapp: ' + mask(e.message)); }
}

// SMS to members (entry approved, entry needs a change). Provider is set in Admin, Settings, sms.notifications:
// "onfon" (the owner's Onfon Media account: ONFON_API_KEY, ONFON_CLIENT_ID and, if the account uses one, ONFON_ACCESS_KEY)
// or "africastalking" (AT_USERNAME, AT_API_KEY). Nothing is sent until the setting is on and the keys exist.
async function sendOneSms(cfg, phone, text) {
  if ((cfg.provider || 'onfon') === 'onfon') {
    const key = process.env.ONFON_API_KEY, client = process.env.ONFON_CLIENT_ID;
    if (!key || !client || !cfg.sender_id) return { skip: 'Onfon keys or sender ID missing' };
    const headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
    headers.AccessKey = process.env.ONFON_ACCESS_KEY || key;   // 20 Nov: the newer Onfon portal shows only Client ID and API Key; the API Key is the AccessKey
    const r = await fetch('https://api.onfonmedia.co.ke/v1/sms/SendBulkSMS', { method: 'POST', signal: AbortSignal.timeout(30000), headers,
      body: JSON.stringify({ SenderId: cfg.sender_id, IsUnicode: false, IsFlash: false, MessageParameters: [{ Number: phone.replace('+', ''), Text: text }], ApiKey: key, ClientId: client }) });
    const j = await r.json().catch(() => ({}));
    // 20 Nov: texts were accepted but never delivered; log Onfon's own answer (no keys, number shortened) to find out why
    console.log(`sms onfon: http ${r.status}, code ${j.ErrorCode}, ${String(j.ErrorDescription || '').slice(0, 80)}, ${(j.Data || []).length} item(s), message id ${j.Data?.[0]?.MessageId ? 'given' : 'none'}, access key ${process.env.ONFON_ACCESS_KEY ? 'own' : 'API key'}, to ...${phone.slice(-3)}`);
    { const d = (j.Data || [])[0] || {}; console.log('sms onfon item: ' + Object.entries(d).map(([k, v]) => `${k}=${/number|mobile/i.test(k) ? '...' + String(v).slice(-3) : String(v).slice(0, 80)}`).join(', ')); }
    return r.ok && Number(j.ErrorCode) === 0 && j.Data?.[0]?.MessageId ? { ok: true, id: j.Data?.[0]?.MessageId } : { error: mask(JSON.stringify(j.ErrorDescription || j || r.status)).slice(0, 300) };
  }
  const user = process.env.AT_USERNAME, key = process.env.AT_API_KEY;
  if (!user || !key) return { skip: "Africa's Talking keys missing" };
  const form = new URLSearchParams({ username: user, to: phone, message: text });
  if (cfg.sender_id) form.set('from', cfg.sender_id);
  const r = await fetch(user === 'sandbox' ? 'https://api.sandbox.africastalking.com/version1/messaging' : 'https://api.africastalking.com/version1/messaging',
    { method: 'POST', signal: AbortSignal.timeout(30000), headers: { apiKey: key, Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' }, body: form });
  const j = await r.json().catch(() => ({}));
  const rec = j.SMSMessageData?.Recipients?.[0];
  return r.ok && rec && /^(Success|Sent)$/i.test(rec.status) ? { ok: true, id: rec.messageId, cost: rec.cost } : { error: mask(JSON.stringify(rec || j.SMSMessageData || r.status)).slice(0, 300) };
}

async function smsSend() {
  try {
    const cfg = await setting('sms.notifications', { on: false });
    if (!cfg.on) return;
    await rest(`sms_outbox?status=eq.queued&created_at=lt.${new Date(Date.now() - 2 * 86400000).toISOString()}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ status: 'skipped', error: 'older than two days' }) });
    const rows = await rest('sms_outbox?status=eq.queued&order=id.asc&limit=50&select=id,phone,message');
    let sent = 0;
    for (const m of rows || []) {
      const res = await sendOneSms(cfg, m.phone, m.message);
      if (res.skip) { console.log('sms: ' + res.skip); return; }
      await rest(`sms_outbox?id=eq.${m.id}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify(res.ok ? { status: 'sent', sent_at: new Date().toISOString(), cost: res.cost || null } : { status: 'failed', error: res.error }) });
      if (res.ok) sent++;
    }
    if ((rows || []).length) console.log(`sms: ${sent} of ${rows.length} sent`);
  } catch (e) { console.log('sms: ' + mask(e.message)); }
}

async function staffAlerts() {   // anything the site could not send straight away (owner's phone, Telegram)
  try {
    const rows = await rest('staff_alerts?sent_at=is.null&order=id.asc&limit=20&select=id,message');
    for (const a of rows || []) { await telegram(`TECH na PESA: ${a.message}\nAdmin: ${SITE}/admin/growth/`); await rest(`staff_alerts?id=eq.${a.id}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ sent_at: new Date().toISOString() }) }); }
    if ((rows || []).length) console.log(`alerts: ${rows.length} sent`);
    const calls = await rest(`growth_clients?call_requested_at=lt.${new Date(Date.now() - 24 * 3600000).toISOString()}&call_done_at=is.null&select=business_name`);
    if (calls.length && nowEAT().getUTCHours() === 9) await telegram(`TECH na PESA: ${calls.length} call request(s) still waiting more than a day: ${calls.map((c) => c.business_name).join(', ')}. Admin, Digital Growth.`);
  } catch (e) { console.log('alerts: ' + mask(e.message)); }
}

// Sauti ya Elimu (owner, 4 Dec 2026): queue the Friday parent SMS; the database only acts on Fridays from 4pm and once the pilot is open.
async function elimuWeekly() {
  try { const n = await rest('rpc/elimu_weekly_sms', { method: 'POST', body: '{}' }); if (n) console.log(`elimu: ${n} Friday parent SMS queued`); }
  catch (e) { console.log('elimu: ' + mask(e.message)); }
}

async function vibeHourly() {   // TnPVibe: event reminders a day ahead, clearing expired stories
  try { const r = await rest('rpc/vibe_hourly', { method: 'POST', body: '{}' }); if (r.reminded_events || r.stories_cleared) console.log(`vibe: ${r.reminded_events} event reminders, ${r.stories_cleared} old stories cleared`); }
  catch (e) { console.log('vibe: ' + mask(e.message)); }
}

// TnP Desk (owner, 20 Nov 2026): the official @tnpdesk account keeps the county spaces alive with checked opportunities
// and a weekly county question. Its login is created once with a random password that is never stored or used.
async function vibeDesk() {
  try {
    const cfg = await setting('vibe.desk', {});
    if (!cfg.user_id) {
      const k = await serviceKey(); const email = 'tnpdesk@technapesa.co.ke';
      const pw = require('crypto').randomBytes(30).toString('base64url');
      let r = await fetch(`${SB}/auth/v1/admin/users`, { method: 'POST', signal: AbortSignal.timeout(30000), headers: { apikey: k, Authorization: 'Bearer ' + k, 'content-type': 'application/json' },
        body: JSON.stringify({ email, password: pw, email_confirm: true, user_metadata: { full_name: 'TnP Desk', accepted_terms: true, terms_version: '2026-11-16' } }) });
      let j = await r.json().catch(() => ({}));
      let id = j.id || j.user?.id;
      if (!id) {   // already exists: find it
        r = await fetch(`${SB}/auth/v1/admin/users?page=1&per_page=1000`, { signal: AbortSignal.timeout(30000), headers: { apikey: k, Authorization: 'Bearer ' + k } });
        j = await r.json().catch(() => ({})); id = (j.users || []).find((u) => u.email === email)?.id;
      }
      if (!id) { console.log('desk: could not create the desk account'); return; }
      const res = await rest('rpc/vibe_desk_setup', { method: 'POST', body: JSON.stringify({ p_user: id }) });
      console.log(`desk: set up in ${res.spaces} county spaces`);
    }
    const t = await rest('rpc/vibe_desk_tick', { method: 'POST', body: '{}' });
    if (t.sent) console.log(`desk: ${t.sent} county post(s)`);
  } catch (e) { console.log('desk: ' + mask(e.message)); }
}

async function billing() {
  try {
    const r = await rest('rpc/growth_billing_daily', { method: 'POST', body: '{}' });
    console.log(`billing: ${r.reminders} reminders, ${r.lapsed} lapsed`);
    if (r.lapsed) await telegram(`TECH na PESA: ${r.lapsed} Digital Growth package(s) ended without renewal. See Admin, Payments.`);
  } catch (e) { console.log('billing: ' + mask(e.message)); }
}

async function selftest() {
  const out = path.join(ROOT, 'data', 'tnp', 'selftest'); fs.mkdirSync(out, { recursive: true });
  const brief = { business_name: 'Grace Bakery Kangundo', category: 'Retail', town: 'Kangundo', county: 'Machakos', description: 'Fresh bread, cakes and pastries baked daily in Kangundo town since 2019. Birthday and wedding cakes made to order.', products: 'Bread, birthday cakes, wedding cakes, pastries', audience: 'Families and event planners in Kangundo and Tala', objectives: 'More cake orders on WhatsApp', promotions: '', platforms: ['facebook', 'instagram'] };
  const posts = await drafts(brief, 3, 'Sample run');
  posts.forEach((p, i) => fs.writeFileSync(path.join(out, `draft-${i + 1}.png`), poster({ business: brief.business_name, headline: p.headline, sub: p.sub, colours: 'pink and gold' })));
  fs.writeFileSync(path.join(out, 'drafts.json'), JSON.stringify(posts, null, 1));
  const share = clean((await gemini(SHARE_SYSTEM, PROMOS[2].brief)).caption || '');
  fs.writeFileSync(path.join(out, 'share.json'), JSON.stringify({ caption: share, passes: ok(share) }, null, 1));
  const pagePosts = await runPage({ dry: true }).catch((e) => { console.log('page dry run: ' + mask(e.message)); return []; });
  pagePosts.forEach((p) => { fs.writeFileSync(path.join(out, `page-${p.slot}.png`), p.png); delete p.png; });
  fs.writeFileSync(path.join(out, 'page.json'), JSON.stringify(pagePosts, null, 1));
  for (const p of pagePosts) console.log(`\n=== PAGE SAMPLE ${p.slot} (${p.kind}) ===\nPOSTER: ${p.headline} | ${p.sub}\nCAPTION:\n${p.caption}\nFIRST COMMENT: ${p.comment}`);
  const key = await serviceKey().then(() => 'platform key ok').catch((e) => 'platform key: ' + mask(e.message));
  const pg = await pageToken(FB_PAGES.techpulse.id).then((p) => (p ? `page key ok, page name ${p.name}` : 'no page key')).catch(() => 'page check failed');
  fs.writeFileSync(path.join(out, 'checks.json'), JSON.stringify({ at: new Date().toISOString(), drafts: posts.length, key, page: pg }, null, 1));
  console.log(`selftest: ${posts.length} drafts, ${key}, ${pg.replace(/page name .*/, 'page found')}`);
}

module.exports = { poster, clean, ok, palette };
if (require.main === module) (async () => {
  try {
    if (SELFTEST) return await selftest();
    if (PAUSED) console.log('agent paused: no shares; drafts still prepared for staff');
    await runJobs();
    if ((await setting('social.page_plan', 'on').catch(() => 'on')) === 'on') await runPage(); else await runShares();
    await runEntries().catch((e) => console.log('entries: ' + mask(e.message)));
    await staffAlerts();
    await billing();
    await vibeHourly();
    await elimuWeekly();
    await vibeDesk();
    await whatsappSend();
    await smsSend();
  } catch (e) { console.log('tnp: ' + mask(e.message)); process.exitCode = 1; }
})();
