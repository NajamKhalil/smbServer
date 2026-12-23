// SMB Share Manager | MyMusic.Tests.js
// Author: Najam Khalil
// Run against tests/WebPreview.py with Node and Playwright.

const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(6000);
    const errors = [], requests = [];
    page.on('pageerror', e => errors.push(e.message));
    page.on('request', req => {
      if (req.url().includes('list=1') && !req.url().includes('summary=1')) requests.push(req.headers());
      if (req.url().includes('?media=') && !/\.(wav|wma)\?media=/.test(req.url())) errors.push(req.url());
    });
    await page.clock.install();
    let revision = 1;
    await page.route('**/Documents/?list=1', route => route.fulfill({json:{entries:[
      {name:'Skip.mp4',url:'/Project%20files/Documents/Skip.mp4',directory:false},
      {name:'Skip.jpg',url:'/Project%20files/Documents/Skip.jpg',directory:false},
      ...(revision === 1 ? [{name:'Nested.FLAC',url:'/Project%20files/Documents/Nested.FLAC',directory:false,modified:'2025-04-20T12:00:00Z'}] : [])
    ]}}));
    await page.route('http://127.0.0.1:18765/?list=1',async route => {
      const root = await (await route.fetch()).json();
      root.entries.forEach(entry => entry.revision = String(revision));
      await route.fulfill({json:root});
    });
    await page.goto('http://127.0.0.1:18765/');
    await page.click('.app-card.music');
    const results = page.locator('.track-row');
    const ready = count => page.waitForFunction(n => document.querySelector('#photo-status')?.textContent.startsWith(n+' songs'),count);
    await ready(3);
    assert.deepEqual(await results.locator('strong').allTextContents(),['Song','Voice','Nested']);
    assert.ok(requests.length >= 5 && requests.every(h => h['x-library-type'] === 'audio'));
    await page.selectOption('#photo-folder','/Project%20files/Documents/');
    assert.equal(await results.count(),1);
    await page.selectOption('#photo-folder','');
    await page.getByRole('button',{name:'Like Song.wav'}).click();
    await page.click('#music-liked');
    assert.equal(await results.count(),1);
    await page.click('#music-liked');
    revision++;
    await page.clock.fastForward(16000);
    await ready(2);
    await page.click('#play-all');
    await page.waitForFunction(() => document.querySelector('#music-content audio')?.readyState >= 1);
    await page.locator('#music-content audio').evaluate(a => a.pause());
    assert.equal(await page.locator('#music-title').innerText(),'Song');
    await page.fill('#search','voice');
    assert.equal(await results.count(),1);
    await page.getByRole('button',{name:'Add to queue: Voice.wma'}).click();
    await page.click('#show-queue');
    assert.equal(await page.locator('.queue-row').count(),3);
    await page.locator('.queue-row').last().locator('button').last().click();
    assert.equal(await page.locator('.queue-row').count(),2);
    await page.click('#queue-close');
    await page.click('#music-repeat');
    await page.click('#music-repeat');
    assert.ok(await page.locator('#music-content audio').evaluate(a => a.loop));
    await page.click('#music-repeat');
    await page.dispatchEvent('#music-content audio','ended');
    await page.waitForFunction(() => document.querySelector('#music-content audio')?.src.includes('media=converted'));
    assert.equal(await page.locator('#music-title').innerText(),'Voice');
    await page.setViewportSize({width:360,height:740});
    assert.equal(await page.evaluate(() => document.body.scrollWidth),360);
    await page.click('#music-stop');
    assert.equal(await page.locator('#music-content audio').count(),0);
    await page.reload();
    await ready(2);
    await page.click('#music-liked');
    assert.equal(await results.count(),1);
    await page.click('#mix-all');
    await page.click('#photo-refresh');
    await page.waitForFunction(() => document.querySelector('#photo-status').textContent === '1 song');
    assert.equal(await page.locator('#music-title').innerText(),'Song');
    assert.ok(requests.some(h => h['x-library'] === 'refresh'));
    assert.deepEqual(errors,[]);
  } finally { await browser.close(); }
})();
