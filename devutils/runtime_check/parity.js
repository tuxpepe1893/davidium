// Runtime checks of a running davidium, connected over its DevTools port on loopback.
// Usage: node parity.js <cdp-endpoint> <base-url> <out.json>
const { chromium } = require('playwright');
const fs = require('fs');
const [endpoint, base, outFile] = process.argv.slice(2);
const res = {};
const save = () => fs.writeFileSync(outFile, JSON.stringify(res, null, 1));
const step = async (name, fn) => { try { res[name] = await fn(); } catch (e) { res[name] = { error: String(e).slice(0, 400) }; } save(); };

const PROBE = async () => {
  const ty = (f) => { try { return typeof f(); } catch (e) { return 'throws:' + e.name; } };
  const o = {};
  o.title = document.title;
  o.isSecureContext = isSecureContext;
  o.crossOriginIsolated = self.crossOriginIsolated;
  o.window = { inner: [innerWidth, innerHeight], outer: [outerWidth, outerHeight], screenXY: [screenX, screenY] };
  o.screen = { size: [screen.width, screen.height], avail: [screen.availWidth, screen.availHeight, screen.availLeft, screen.availTop], depth: [screen.colorDepth, screen.pixelDepth], orientation: screen.orientation && screen.orientation.type };
  o.devicePixelRatio = devicePixelRatio;
  o.navigator = { userAgent: navigator.userAgent, appVersion: navigator.appVersion, platform: navigator.platform, vendor: navigator.vendor,
    hardwareConcurrency: navigator.hardwareConcurrency, languages: navigator.languages, language: navigator.language,
    maxTouchPoints: navigator.maxTouchPoints, webdriver: navigator.webdriver, doNotTrack: navigator.doNotTrack,
    globalPrivacyControl: navigator.globalPrivacyControl, pdfViewerEnabled: navigator.pdfViewerEnabled, cookieEnabled: navigator.cookieEnabled,
    plugins: navigator.plugins ? navigator.plugins.length : null, mimeTypes: navigator.mimeTypes ? navigator.mimeTypes.length : null };
  const r = Intl.DateTimeFormat().resolvedOptions();
  o.intl = { timeZone: r.timeZone, locale: r.locale, tzOffset: new Date().getTimezoneOffset(), dateString: new Date(0).toString(), numberFormat: (1234567.891).toLocaleString() };
  o.media = { dark: matchMedia('(prefers-color-scheme: dark)').matches, reducedMotion: matchMedia('(prefers-reduced-motion: reduce)').matches,
    contrastMore: matchMedia('(prefers-contrast: more)').matches, hover: matchMedia('(hover: hover)').matches, pointerFine: matchMedia('(pointer: fine)').matches };
  const ts = []; for (let i = 0; i < 5000; i++) ts.push(performance.now());
  o.timerSteps = [...new Set(ts.map((v, i) => i ? +(v - ts[i - 1]).toFixed(4) : 0))].filter(x => x > 0).slice(0, 6);
  o.dateNowMod = Date.now() % 100;
  const names = ['navigator.vibrate', 'ReportingObserver', 'ReportBody', 'ClipboardChangeEvent', 'showOpenFilePicker', 'showSaveFilePicker',
    'LanguageModel', 'Summarizer', 'Translator', 'LanguageDetector', 'Writer', 'Rewriter', 'navigator.userAgentData', 'GPUAdapter', 'navigator.gpu',
    'navigator.deviceMemory', 'navigator.serviceWorker', 'ServiceWorkerContainer', 'VideoDecoder', 'VideoEncoder', 'AudioDecoder', 'ImageDecoder',
    'navigator.mediaDevices', 'navigator.getUserMedia', 'console.memory', 'performance.memory', 'navigator.credentials', 'PublicKeyCredential',
    'PasswordCredential', 'FederatedCredential', 'IdentityCredential', 'IdentityProvider', 'IdentityCredentialError', 'Credential',
    'CredentialsContainer', 'navigator.login', 'WebGL2RenderingContext', 'SharedArrayBuffer', 'WebAssembly', 'navigator.connection', 'navigator.getBattery',
    'navigator.requestMIDIAccess', 'navigator.getGamepads', 'navigator.geolocation', 'RTCPeerConnection', 'webkitRTCPeerConnection', 'XSLTProcessor',
    'documentPictureInPicture', 'HTMLVideoElement.prototype.requestPictureInPicture', 'navigator.requestMediaKeySystemAccess', 'navigator.usb',
    'navigator.bluetooth', 'navigator.hid', 'navigator.serial', 'navigator.xr', 'IdleDetector', 'navigator.keyboard', 'Accelerometer', 'Gyroscope',
    'speechSynthesis', 'navigator.storage', 'navigator.cpuPerformance', 'navigator.managed', 'launchQueue', 'HTMLFencedFrameElement',
    'document.browsingTopics', 'document.interestCohort', 'navigator.joinAdInterestGroup', 'navigator.runAdAuction', 'Notification', 'PushManager',
    'BackgroundFetchManager', 'PaymentRequest', 'NDEFReader', 'EyeDropper', 'navigator.wakeLock', 'getScreenDetails', 'queryLocalFonts',
    'navigator.contacts', 'navigator.share', 'navigator.canShare', 'CookieStore', 'MediaStreamTrackProcessor', 'TrustedTypePolicy'];
  o.types = {};
  for (const n of names) o.types[n] = ty(() => n.split('.').reduce((a, k) => a[k], self));
  o.inChecks = { onclipboardchange: !!(navigator.clipboard && ('onclipboardchange' in navigator.clipboard)) };
  try { new WebAssembly.Memory({ initial: 1, maximum: 1, shared: true }); o.sharedWasmMemory = 'made'; } catch (e) { o.sharedWasmMemory = 'throws:' + e.name; }
  try { const m = new WebAssembly.Memory({ initial: 1, maximum: 1, shared: true }); postMessage(m.buffer, '*'); o.sharedPost = 'posted'; } catch (e) { o.sharedPost = 'throws:' + e.name; }
  const c = document.createElement('canvas'); c.width = 64; c.height = 32;
  const blank = c.toDataURL();
  const cx = c.getContext('2d'); cx.fillStyle = '#f60'; cx.fillRect(0, 0, 40, 20); cx.fillStyle = '#069'; cx.font = '14px Arial'; cx.fillText('davidium', 2, 15);
  const drawn = c.toDataURL();
  const d1 = cx.getImageData(0, 0, 64, 32).data; let sum = 0; for (const v of d1) sum += v;
  o.canvas = { drawnEqualsBlank: drawn === blank, drawnLen: drawn.length, imageDataSum: sum, pixel0: Array.from(d1.slice(0, 4)) };
  const gc = document.createElement('canvas'); const gl = gc.getContext('webgl');
  if (gl) {
    const dbg = gl.getExtension('WEBGL_debug_renderer_info');
    o.webgl = { vendor: gl.getParameter(gl.VENDOR), renderer: gl.getParameter(gl.RENDERER),
      unmaskedVendor: dbg ? gl.getParameter(dbg.UNMASKED_VENDOR_WEBGL) : null, unmaskedRenderer: dbg ? gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL) : null,
      maxTexture: gl.getParameter(gl.MAX_TEXTURE_SIZE), maxViewport: Array.from(gl.getParameter(gl.MAX_VIEWPORT_DIMS)),
      vertexTexUnits: gl.getParameter(gl.MAX_VERTEX_TEXTURE_IMAGE_UNITS), fragTexUnits: gl.getParameter(gl.MAX_TEXTURE_IMAGE_UNITS),
      combinedTexUnits: gl.getParameter(gl.MAX_COMBINED_TEXTURE_IMAGE_UNITS), vertexAttribs: gl.getParameter(gl.MAX_VERTEX_ATTRIBS),
      pointSize: Array.from(gl.getParameter(gl.ALIASED_POINT_SIZE_RANGE)), extensions: (gl.getSupportedExtensions() || []).length };
  } else o.webgl = null;
  try {
    const ac = new AudioContext();
    o.audio = { sampleRate: ac.sampleRate, baseLatency: ac.baseLatency, outputLatency: ac.outputLatency, maxChannelCount: ac.destination.maxChannelCount,
      passedRate: new AudioContext({ sampleRate: 22050 }).sampleRate };
  } catch (e) { o.audio = 'throws:' + e.name; }
  const before = [outerWidth, outerHeight, screenX, screenY];
  try { resizeTo(500, 400); moveTo(50, 60); resizeBy(-10, -10); moveBy(5, 5); } catch (e) {}
  await new Promise(r => setTimeout(r, 500));
  o.moveResize = { before, after: [outerWidth, outerHeight, screenX, screenY] };
  o.fonts = { arial: document.fonts.check('12px "Arial"'), dejavu: document.fonts.check('12px "DejaVu Sans"'), liberation: document.fonts.check('12px "Liberation Sans"') };
  return o;
};

(async () => {
  const browser = await chromium.connectOverCDP(endpoint);
  const ctx = browser.contexts()[0];
  await step('startupPages', async () => ctx.pages().map(p => p.url()));
  const first = ctx.pages()[0];
  await step('firstWindow', async () => first.evaluate(() => ({ inner: [innerWidth, innerHeight], outer: [outerWidth, outerHeight], screen: [screen.width, screen.height, screen.availWidth, screen.availHeight] })));
  await step('homeText', async () => (await first.evaluate(() => document.body ? document.body.innerText : '')).slice(0, 600));
  const page = await ctx.newPage();
  await step('page', async () => { await page.goto(base + '/page', { timeout: 30000 }); await page.waitForTimeout(1500); return Object.assign({ url: page.url() }, await page.evaluate(PROBE)); });
  await step('coi', async () => {
    const p = await ctx.newPage(); await p.goto(base + '/coi', { timeout: 30000 });
    const r = await p.evaluate(() => ({ sab: typeof SharedArrayBuffer, coi: self.crossOriginIsolated })); await p.close(); return r;
  });
  await step('version', async () => {
    const p = await ctx.newPage(); await p.goto('chrome://version');
    const r = await p.evaluate(() => ({ text: document.body.innerText,
      credentials: typeof navigator.credentials, pkc: typeof PublicKeyCredential, vibrate: typeof navigator.vibrate }));
    await p.close(); return r;
  });
  await step('sandbox', async () => { const p = await ctx.newPage(); await p.goto('chrome://sandbox'); await p.waitForTimeout(1000); const t = await p.evaluate(() => document.body.innerText); await p.close(); return t; });
  await step('searchEngines', async () => {
    const p = await ctx.newPage(); await p.goto('chrome://settings/searchEngines'); await p.waitForTimeout(2500);
    const t = await p.evaluate(() => new Promise(r => chrome.send ? r(null) : r(null)));
    const names = await p.evaluate(() => { const out = []; const walk = (n) => { if (!n) return; if (n.shadowRoot) walk(n.shadowRoot); for (const c of n.children || []) walk(c); if (n.tagName === 'SETTINGS-SEARCH-ENGINE-ENTRY' && n.engine) out.push([n.engine.name, n.engine.keyword, n.engine.default]); }; walk(document.body); return out; });
    await p.close(); return names;
  });
  // Letterboxing: the inner size at several window sizes.
  await step('letterbox', async () => {
    const cdp = await ctx.newCDPSession(page);
    const { windowId } = await cdp.send('Browser.getWindowForTarget');
    const out = [];
    for (const [w, h] of [[1366, 768], [1280, 1024], [1000, 700], [1600, 900], [801, 601], [1920, 1080], [1450, 1000]]) {
      await cdp.send('Browser.setWindowBounds', { windowId, bounds: { width: w, height: h } });
      await page.waitForTimeout(1500);
      out.push({ window: [w, h], bounds: (await cdp.send('Browser.getWindowBounds', { windowId })).bounds,
        page: await page.evaluate(() => [innerWidth, innerHeight, outerWidth, outerHeight, screen.width, screen.height]) });
    }
    return out;
  });
  await step('popup', async () => {
    const [pop] = await Promise.all([ctx.waitForEvent('page', { timeout: 10000 }), page.evaluate(b => window.open(b + '/page?popup', '_blank', 'width=300,height=200'), base)]);
    await pop.waitForLoadState().catch(() => {}); await pop.waitForTimeout(1000);
    const r = await pop.evaluate(() => [innerWidth, innerHeight, outerWidth, outerHeight]);
    const cdp = await ctx.newCDPSession(pop); const w1 = await cdp.send('Browser.getWindowForTarget');
    const cdp0 = await ctx.newCDPSession(page); const w0 = await cdp0.send('Browser.getWindowForTarget');
    await pop.close(); return { inner_outer: r, sameWindowAsOpener: w1.windowId === w0.windowId };
  });
  // The bundled extensions.
  await step('extensions', async () => {
    await page.waitForTimeout(3000);
    const out = [];
    for (const sw of ctx.serviceWorkers()) {
      const info = { url: sw.url() };
      try {
        info.name = await sw.evaluate(() => chrome.runtime.getManifest().name + ' ' + chrome.runtime.getManifest().version);
        info.rulesets = await sw.evaluate(async () => {
          if (!chrome.declarativeNetRequest) return null;
          const m = chrome.runtime.getManifest();
          const all = (m.declarative_net_request ? m.declarative_net_request.rule_resources : []).map(r => r.id);
          const on = await chrome.declarativeNetRequest.getEnabledRulesets();
          return { inManifest: all.length, enabled: on.length, missing: all.filter(id => !on.includes(id)),
            dynamic: (await chrome.declarativeNetRequest.getDynamicRules()).length, session: (await chrome.declarativeNetRequest.getSessionRules()).length };
        });
      } catch (e) { info.error = String(e).slice(0, 200); }
      out.push(info);
    }
    const ubol = out.find(e => e.name && e.name.startsWith('uBlock'));
    if (ubol) {
      const id = new URL(ubol.url).host;
      const d = await ctx.newPage();
      try { await d.goto(`chrome-extension://${id}/dashboard.html`); await d.waitForTimeout(1500);
        ubol.defaultFilteringMode = await d.evaluate(() => chrome.runtime.sendMessage({ what: 'getDefaultFilteringMode' }));
        ubol.pageHasServiceWorkerApi = await d.evaluate(() => typeof navigator.serviceWorker);
      } catch (e) { ubol.dashError = String(e).slice(0, 200); }
      await d.close();
    }
    return out;
  });
  await step('cookiesBeforeQuit', async () => {
    await page.evaluate(() => { document.cookie = 'davidium_check=1; max-age=86400'; localStorage.setItem('davidium_check', '1'); });
    return (await ctx.cookies()).map(c => c.name + '@' + c.domain);
  });
  await browser.close().catch(() => {});
})().catch(e => { res.fatal = String(e).slice(0, 500); save(); process.exit(1); });
