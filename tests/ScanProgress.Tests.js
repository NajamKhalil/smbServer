// SMB Share Manager | ScanProgress.Tests.js
// Author: Najam Khalil
// Run against tests/WebPreview.py with Node and Playwright.

const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(6000);
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    let release;
    const wait = new Promise(resolve => { release = resolve; });
    const folder = url => ({url, name:url, directory:true, revision:'1'});
    await page.route('**/*summary=1', async route => {
      const req = route.request(), audio = req.headers()['x-library-type'] === 'audio';
      const path = new URL(req.url()).pathname;
      if (path === '/') return route.fulfill({json:{user:'test',entries:[folder('/A/')]}});
      if (audio) return route.fulfill({json:{entries:[],files:4,videos:0,saved:true,reused:true}});
      if (path === '/A/') return route.fulfill({json:{
        entries:[folder('/A/B/'),folder('/A/C/')],files:3,videos:1,saved:true,
        folders:[{url:'/A/B/',entries:[],files:2,videos:1,saved:true,reused:true}]
      }});
      await wait;
      return route.fulfill({status:403});
    });
    await page.goto('http://127.0.0.1:18765/');
    await page.getByText('Scanning · 5 items').waitFor();
    await page.getByText('Complete · 4 tracks').waitFor();
    assert.equal(await page.locator('.tube progress').evaluate(p => p.position),2/3);
    assert.match(await page.locator('.drive .scan-progress').textContent(), /1 shared folder/);
    release();
    await page.getByText('Partial scan · 2 videos').waitFor();
    assert.match(await page.locator('.photos .scan-progress').textContent(), /3 of 3 folders · 2 saved · 1 reused · 1 skipped/);
    await page.setViewportSize({width:360,height:800});
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.locator('.photos').click();
    await page.locator('#library-scan').getByText('Complete · 4 items').waitFor();
    assert.match(await page.locator('#library-scan').textContent(), /4 of 4 folders.*4 unsaved/);
    // A clean browser profile has no local storage from the first device.
    const device = await browser.newPage();
    device.setDefaultTimeout(6000);
    let children = 0;
    let inProgress = true;
    const scan = {done:4,total:4,saved:4,files:4,videos:2,limited:0};
    await device.route('**/*summary=1', route => {
      if (new URL(route.request().url()).pathname !== '/') children++;
      const audio = route.request().headers()['x-library-type'] === 'audio';
      const progress = inProgress ? {...scan,done:2,saved:2,files:2,videos:1} :
        audio ? {...scan,files:3,videos:0} : scan;
      return route.fulfill({json:{user:'test',entries:[{...folder('/A/'),scanning:inProgress,scan:progress}]}});
    });
    await device.goto('http://127.0.0.1:18765/');
    await device.getByText('Scanning · 1 video').waitFor();
    assert.equal(await device.locator('.tube progress').evaluate(p => p.position),0.5);
    inProgress = false;
    for (let i = 0; i < 2; i++) {
      if (i) await device.reload();
      await device.getByText('Complete · 2 videos').waitFor();
      await device.getByText('Complete · 3 tracks').waitFor();
      assert.match(await device.locator('.photos .scan-progress').textContent(), /4 of 4 folders.*4 reused/);
      assert.equal(children,0);
    }
    let resume;
    const gate = new Promise(resolve => { resume = resolve; });
    await device.route('**/?list=1', async route => {
      if (new URL(route.request().url()).pathname === '/') {
        return route.fulfill({json:{user:'test',entries:[{...folder('/Project%20files/'),scan}]}});
      }
      await gate;
      return route.continue();
    });
    await device.route('**/*media=thumbnail', route => route.fulfill({status:415}));
    await device.goto('http://127.0.0.1:18765/MyTube');
    await device.getByText('Loading indexed media…').waitFor();
    assert.equal(await device.locator('#library-scan progress').evaluate(p => p.position),1);
    resume();
    await device.waitForFunction(() => document.querySelector('.video-card video')?.readyState >= 1);
    assert.equal(await device.locator('.video-card video').count(),1);
    assert.deepEqual(errors,[]);
  } finally { await browser.close(); }
})();
