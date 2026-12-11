// Sends Browser.close over the DevTools port: the normal shutdown path runs.
const { chromium } = require('playwright');
(async () => {
  const b = await chromium.connectOverCDP(process.argv[2]);
  const s = await b.newBrowserCDPSession();
  await s.send('Browser.close').catch(() => {});
})().catch(e => { console.error(String(e)); process.exit(1); });
