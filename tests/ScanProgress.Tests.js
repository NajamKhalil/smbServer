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
    assert.deepEqual(errors,[]);
  } finally { await browser.close(); }
})();
