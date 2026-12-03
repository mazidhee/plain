// Screenshots a prototype's routes in light and dark.
// usage: node docs/prototypes/tools/shoot.mjs <file.html> <prefix> [route ...]  → screens/<prefix>-<route>-<theme>.png
// Route names: today, chat, tasks, tasks/card/c15 (saved as "card"). Viewport 1440×900 at 2x.
import { chromium } from '/Users/divineuzoukwu/Documents/code/nod/.tools/e2e/node_modules/playwright-core/index.mjs';
import { resolve, dirname, join } from 'node:path';
const [file, prefix, ...routesArg] = process.argv.slice(2);
const routes = routesArg.length ? routesArg : ['today', 'chat', 'tasks', 'tasks/card/c15'];
const out = join(dirname(resolve(file)), 'screens');
const b = await chromium.launch({ executablePath: '/Users/divineuzoukwu/Library/Caches/ms-playwright/chromium-1248/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' });
for (const theme of ['light', 'dark']) {
  const p = await (await b.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, colorScheme: theme })).newPage();
  p.on('pageerror', e => console.log('ERR', e.message));
  for (const r of routes) {
    await p.goto('file://' + resolve(file) + `?theme=${theme}#${r}`); await p.waitForTimeout(1100);
    const name = r.startsWith('tasks/card') ? 'card' : r.replace(/\//g, '-');
    await p.screenshot({ path: join(out, `${prefix}-${name}-${theme}.png`) });
  }
}
await b.close(); console.log('saved to', out);
