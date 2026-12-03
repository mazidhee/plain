// Screenshots the faithful prototypes. usage: node shoot.mjs [prefix filter]
// → screens/<file>-<route>-<theme>.png at 1440×900, 2x.
import { chromium } from '/Users/divineuzoukwu/Documents/code/nod/.tools/e2e/node_modules/playwright-core/index.mjs';
import { dirname, join } from 'node:path'; import { fileURLToPath } from 'node:url';
const here = dirname(fileURLToPath(import.meta.url));
const sets = {
  plain: ['new', 'c/next4', 'c/next4+open', 'c/next4+panel', 'today', 'calendar', 'tasks', 'tasks/card/c15', 'search'],
  'plain-blend': ['new', 'new/school+mention', 'c/next4', 'c/next4+panel', 'c/next4+menu', 'today', 'today~new', 'today~next4', 'today/week', 'calendar~school', 'tasks', 'tasks/card/c15', 'chats', 'settings/appearance', 'today+inbox', 'today+search'],
  'plain-own': ['new', 'new/school+mention', 'c/next4', 'c/next4+panel', 'c/next4+menu', 'today', 'today~new', 'today~next4', 'today/week', 'calendar~school', 'tasks', 'tasks/card/c15', 'chats', 'settings/appearance', 'today+inbox', 'today+search'],
  'plain-notion': ['today', 'c/next4', 'tasks', 'tasks/card/c15', 'calendar', 'plan'],
};
const only = process.argv[2]; const themes = (process.argv[3] || 'light,dark').split(',');
const b = await chromium.launch({ executablePath: '/Users/divineuzoukwu/Library/Caches/ms-playwright/chromium-1248/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' });
for (const [file, routes] of Object.entries(sets)) {
  if (only && only !== file) continue;
  for (const theme of themes) {
    const p = await (await b.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 })).newPage();
    p.on('pageerror', e => console.log('ERR', file, e.message));
    for (const r of routes) {
      const [h, extra] = r.split('+');
      await p.goto(`file://${here}/${file}.html?theme=${theme}&r=${Math.random()}#${h === 'search' ? 'today' : h}`); await p.waitForTimeout(700);
      if (extra === 'open') { for (const t of await p.$$('.tool-line')) await t.click(); }
      if (extra === 'panel') await p.click('.artifact');
      if (extra === 'mention') await p.click('[data-act="mention"]');
      if (extra === 'menu') await p.click('.titlebtn');
      if (extra === 'inbox') await p.click('[data-act="inbox"]');
      if (extra === 'search') { await p.click('[data-act="search"]'); await p.keyboard.type('ecn'); }
      if (h === 'search') { await p.click('[data-act="search"]'); await p.keyboard.type('ecn'); }
      await p.waitForTimeout(400);
      await p.screenshot({ path: join(here, 'screens', `${file}-${r.replace(/[\/+~]/g, '-')}-${theme}.png`) });
    }
  }
}
await b.close(); console.log('ok');
