// Clicks every interactive element on each route of a prototype and reports the ones that change nothing.
// usage: node docs/prototypes/tools/clicktest.mjs <file.html> [route ...]   (routes default: today chat tasks tasks/card/c15)
// "Changed" = the DOM (minus [data-live] tickers and tooltips), the URL, an open menu/sheet/toast, or focus moved into a field.
import { chromium } from '/Users/divineuzoukwu/Documents/code/nod/.tools/e2e/node_modules/playwright-core/index.mjs';
import { resolve } from 'node:path';
const [file, ...routesArg] = process.argv.slice(2);
const routes = routesArg.length ? routesArg : ['today', 'chat', 'tasks', 'tasks/card/c15'];
const url = 'file://' + resolve(file);
const SEL = 'button, a[href], [data-go], [role=button], [role=checkbox], [role=switch], [role=tab], [role=menuitem], [role=radio], input, textarea, select, [data-card], summary, [tabindex="0"], [contenteditable="true"]';
const b = await chromium.launch({ executablePath: '/Users/divineuzoukwu/Library/Caches/ms-playwright/chromium-1248/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' });
const ctx = await b.newContext({ viewport: { width: 1440, height: 900 } });
const page = await ctx.newPage();
const errors = new Set(); page.on('pageerror', e => errors.add(e.message));
const sig = () => page.evaluate(() => {
  const c = document.body.cloneNode(true);
  c.querySelectorAll('[data-live], .kit-tip, svg.i').forEach(e => e.replaceChildren());
  c.querySelectorAll('[style]').forEach(e => { if (/transform|width/.test(e.getAttribute('style')) && e.closest('[data-live]')) e.removeAttribute('style'); });
  let h = 0; const s = c.innerHTML + '|' + location.href + '|' + document.documentElement.dataset.theme;
  for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0; return h;
});
const load = async r => { await page.goto(url + '?theme=light&n=' + (++nav) + '#' + r); await page.waitForTimeout(500); };
let dead = [], total = 0, nav = 0;
for (const r of routes) {
  await load(r);
  const n = await page.evaluate(s => [...document.querySelectorAll(s)].filter(e => { const b = e.getBoundingClientRect(); return b.width > 0 && b.height > 0 && getComputedStyle(e).visibility !== 'hidden'; }).length, SEL);
  for (let i = 0; i < n; i++) {
    await load(r);
    const info = await page.evaluate(([s, i]) => {
      const els = [...document.querySelectorAll(s)].filter(e => { const b = e.getBoundingClientRect(); return b.width > 0 && b.height > 0 && getComputedStyle(e).visibility !== 'hidden'; });
      const e = els[i]; if (!e) return null; e.setAttribute('data-ct', '1');
      return { tag: e.tagName.toLowerCase(), field: /input|textarea|select/i.test(e.tagName) || e.isContentEditable, text: (e.getAttribute('aria-label') || e.textContent || e.placeholder || '').trim().replace(/\s+/g, ' ').slice(0, 60), cls: e.className && e.className.baseVal === undefined ? e.className : '' };
    }, [SEL, i]);
    if (!info) continue; total++;
    if (info.field) continue; // focusable fields count as alive
    const before = await sig();
    try { await page.click('[data-ct]', { timeout: 1500 }); } catch { try { await page.$eval('[data-ct]', e => e.click()); } catch {} }
    await page.waitForTimeout(450);
    const after = await sig();
    if (before === after) dead.push(`${r} · <${info.tag} class="${info.cls}"> ${info.text}`);
  }
}
console.log(`Clicked ${total} elements on ${routes.length} routes. Dead: ${dead.length}`);
dead.forEach(d => console.log('  DEAD ' + d));
if (errors.size) { console.log('Page errors:'); errors.forEach(e => console.log('  ' + e)); }
await b.close();
