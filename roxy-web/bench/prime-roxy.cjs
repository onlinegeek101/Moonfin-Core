// Opens Roxy once in the headed bench profile and closes it cleanly, so the
// profile holds what a returning viewer's would (layout, home snapshot).
const { chromium } = require('playwright');
(async () => {
  const dir = (process.argv[2] || '/tmp/claude-0/profiles/roxy-headed') + '/chrome';
  const ctx = await chromium.launchPersistentContext(dir, { executablePath: '/opt/pw-browsers/chromium-1243/chrome-linux64/chrome', viewport: { width: 1920, height: 1080 } });
  const page = ctx.pages()[0] ?? await ctx.newPage();
  page.on('console', (m) => console.log('console', m.type(), m.text()));
  page.on('pageerror', (e) => console.log('pageerror', e.message));
  await page.goto('http://127.0.0.1:8096/roxy/?tv=1');
  await page.waitForTimeout(6000);
  console.log(await page.evaluate(() => Object.keys(localStorage)));
  await ctx.close();
})();
