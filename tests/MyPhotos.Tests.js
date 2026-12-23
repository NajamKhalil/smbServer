// SMB Share Manager | MyPhotos.Tests.js
// Author: Najam Khalil
// Test gallery discovery, filtering, and previews.

// Run with Node and Playwright while tests/WebPreview.py serves the loopback fixture.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    const page = await browser.newPage({viewport:{width:360, height:740}});
    page.setDefaultTimeout(5000);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.clock.install();
    let revision = 1, visits = 0;
    await page.route('**/?list=1', async route => {
      if (new URL(route.request().url()).pathname !== '/') return route.continue();
      const response = await route.fetch();
      const root = await response.json();
      root.entries.forEach(entry => entry.revision = String(revision));
      await route.fulfill({json:root});
    });
    await page.route('**/Design%20assets/?list=1', route => {
      visits++;
      return route.fulfill({json:{entries:revision === 2 ? [{
        name:'Fresh.png', url:'/Project%20files/Design%20assets/Fresh.png',
        directory:false, modified:'2026-01-01T12:00:00Z'
      }] : []}});
    });
    await page.route('**/Documents/?list=1', route => route.fulfill({json:{
      entries:[{name:'Nested.JPG', url:'/Project%20files/Documents/Nested.JPG',
        directory:false, modified:'2025-08-01T12:00:00Z'}]
    }}));
    await page.goto('http://127.0.0.1:18765/');
    await page.click('.app-card.photos');
    await page.waitForFunction(() => document.querySelector('#photo-status')?.textContent.startsWith('5 items'));
    const tiles = page.locator('.photo-tile');
    assert.equal(await page.locator('#timeline h2').count(), 2);
    assert.equal(await tiles.last().innerText(), 'Nested.JPG');
    const poll = page.waitForResponse('http://127.0.0.1:18765/?list=1');
    await page.clock.fastForward(16000);
    await poll;
    assert.equal(visits, 1);
    revision++;
    await page.clock.fastForward(16000);
    await page.waitForFunction(() => document.querySelector('#photo-status').textContent.startsWith('6 items'));
    assert.equal(visits, 2);
    revision++;
    await page.clock.fastForward(16000);
    await page.waitForFunction(() => document.querySelector('#photo-status').textContent.startsWith('5 items'));
    assert.equal(await page.evaluate(() => document.body.scrollWidth), 360);
    await page.selectOption('#photo-folder','/Project%20files/');
    assert.equal(await tiles.count(), 4);
    await page.selectOption('#photo-kind','image');
    assert.equal(await tiles.count(), 2);
    await page.fill('#search','cover');
    await tiles.click();
    await page.waitForSelector('#preview-content img');
    await page.keyboard.press('Escape');
    await page.selectOption('#photo-kind','video');
    assert.equal(await tiles.count(), 0);
    await page.fill('#search','clip');
    await tiles.click();
    await page.waitForFunction(() => document.querySelector('#preview-content video')?.readyState >= 1);
    await page.keyboard.press('Escape');
    await page.route('**/Documents/?list=1', route => route.fulfill({status:403}));
    await page.click('#photo-refresh');
    await page.waitForFunction(() => document.querySelector('#photo-status').textContent.includes('could not be read'));
    assert.equal(await tiles.count(), 1);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
})();
