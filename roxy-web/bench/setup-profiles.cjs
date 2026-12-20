// Signs both clients in once, into persistent browser profiles the bench
// copies for each run, so runs measure a returning, signed-in user.
const { chromium } = require('playwright');
const fs = require('fs');
const BASE = process.env.BASE ?? 'http://127.0.0.1:8096';
const DIR = process.env.PROFILES ?? '/tmp/claude-0/profiles';
(async () => {
  fs.rmSync(DIR, { recursive: true, force: true });
  // Moonfin: drive its Flutter login and skip the setup wizard.
  let ctx = await chromium.launchPersistentContext(`${DIR}/moonfin`, { viewport: { width: 1920, height: 1080 } });
  let p = ctx.pages()[0] ?? await ctx.newPage();
  await p.goto(`${BASE}/moonfin/`);
  await p.waitForTimeout(7000);
  await p.mouse.click(960, 312);
  await p.waitForTimeout(2000);
  await p.mouse.click(1032, 352);
  await p.waitForTimeout(1500);
  await p.keyboard.type('tj'); await p.keyboard.press('Tab'); await p.keyboard.type('pw'); await p.keyboard.press('Enter');
  await p.waitForTimeout(8000);
  await p.mouse.click(1785, 70);
  await p.waitForTimeout(6000);
  await p.screenshot({ path: '/tmp/claude-0/setup-moonfin.png' });
  await ctx.close();
  // Roxy: its own sign-in form.
  ctx = await chromium.launchPersistentContext(`${DIR}/roxy`, { viewport: { width: 1920, height: 1080 } });
  p = ctx.pages()[0] ?? await ctx.newPage();
  await p.goto(`${BASE}/roxy/?tv=1`);
  await p.waitForSelector('.login input');
  const inputs = await p.$$('.login input');
  await inputs[0].fill(BASE);
  await inputs[1].fill('tj');
  await inputs[2].fill('pw');
  await p.click('.login button');
  await p.waitForSelector('.card', { timeout: 15000 });
  await p.waitForTimeout(3000);
  await p.screenshot({ path: '/tmp/claude-0/setup-roxy.png' });
  await ctx.close();
  console.log('profiles ready');
})();
