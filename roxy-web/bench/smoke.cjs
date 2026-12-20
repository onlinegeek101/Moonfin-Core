const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  const ctx = await b.newContext({ viewport: { width: 1920, height: 1080 } });
  await ctx.addInitScript(() => localStorage.setItem('roxy.session', JSON.stringify({ serverUrl: location.origin, token: 'mocktoken', userId: 'a'.repeat(32), deviceId: 'bench' })));
  const p = await ctx.newPage();
  p.on('console', (m) => console.log('console', m.type(), m.text()));
  p.on('pageerror', (e) => console.log('pageerror', e.message));
  await p.goto('http://127.0.0.1:8096/roxy/?tv=1&nosw');
  await p.waitForTimeout(2500);
  await p.screenshot({ path: '/tmp/claude-0/s-home.png' });
  for (const k of ['ArrowDown', 'ArrowRight', 'ArrowRight', 'ArrowDown']) { await p.keyboard.press(k); await p.waitForTimeout(250); }
  await p.waitForTimeout(600);
  await p.screenshot({ path: '/tmp/claude-0/s-home2.png' });
  await p.keyboard.press('Enter'); await p.waitForTimeout(1200);
  await p.screenshot({ path: '/tmp/claude-0/s-detail.png' });
  await p.keyboard.press('Enter'); await p.waitForTimeout(3000);
  await p.screenshot({ path: '/tmp/claude-0/s-player.png' });
  console.log(await p.evaluate(() => JSON.stringify(window.__roxyPerf)));
  await b.close();
})();
