import { chromium } from '/Users/divineuzoukwu/Documents/code/nod/.tools/e2e/node_modules/playwright-core/index.mjs';
const dir = '/Users/divineuzoukwu/Documents/code/plain/docs/prototypes/faithful';
const b = await chromium.launch({ executablePath: '/Users/divineuzoukwu/Library/Caches/ms-playwright/chromium-1248/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' });
const p = await (await b.newContext({ viewport: { width: 1800, height: 700 } })).newPage();
for (const k of ['claude-home','claude-chat','claude-artifact','notion-page','notion-board','notion-peek','notion-ai','blend-dock','blend-chats','blend-chat','own-chat','own-today','own-grok']) {
  await p.goto(`file://${dir}/compare.html?p=${k}`); await p.waitForTimeout(500);
  await p.screenshot({ path: `${dir}/screens/compare-${k}.png`, fullPage: true });
}
await b.close();
