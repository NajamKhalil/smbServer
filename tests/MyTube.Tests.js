// SMB Share Manager | MyTube.Tests.js
// Author: Najam Khalil
// Test video browsing, playback, and saved preferences.

// Run with Node and Playwright while tests/WebPreview.py serves the loopback fixture.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(6500);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    let nestedRequests = 0;
    await page.route('**/Documents/?list=1', route => {
      nestedRequests++;
      return route.continue();
    });
    await page.route('**/Project%20files/?list=1', async route => {
      const listing = await (await route.fetch()).json();
      listing.folders = [{url:'/Project%20files/Documents/', entries:[
        {name:'Nested.MP4', url:'/Project%20files/Documents/Nested.MP4', directory:false, modified:'2025-08-01T12:00:00Z'}
      ]}];
      await route.fulfill({json:listing});
    });
    await page.goto('http://127.0.0.1:18765/');
    await page.click('.app-card.tube');
    await page.waitForFunction(() => document.querySelector('#photo-status')?.textContent === '3 videos');
    await page.waitForFunction(() => [...document.querySelectorAll('.video-card img')].filter(img => img.naturalWidth).length === 2);
    assert.equal(await page.locator('.video-card video').count(), 0);
    const cards = page.locator('.video-card');
    assert.equal(await cards.last().locator('strong').innerText(), 'Nested.MP4');
    assert.equal(nestedRequests, 0);
    await page.selectOption('#tube-sort','old');
    assert.equal(await cards.first().locator('strong').innerText(), 'Nested.MP4');
    await page.selectOption('#photo-folder','/Project%20files/Documents/');
    assert.equal(await cards.count(), 1);
    await page.selectOption('#photo-folder','');
    await page.selectOption('#tube-sort','name');
    await page.fill('#search','clip');
    await cards.click();
    await page.waitForFunction(() => document.querySelector('#watch-content video')?.readyState >= 1);
    await page.click('#watch-save');
    assert.equal(await page.locator('#watch-save').getAttribute('aria-pressed'), 'true');
    // Simulate a longer clip using the one-second synthetic fixture.
    await page.locator('#watch-content video').evaluate(video => {
      video.pause();
      Object.defineProperty(video, 'duration', {value:120});
      Object.defineProperty(video, 'currentTime', {value:42, writable:true});
      video.dispatchEvent(new Event('pause'));
      video.currentTime = 0;
      video.dispatchEvent(new Event('loadedmetadata'));
      if (video.currentTime !== 42) throw new Error('Resume failed');
    });
    assert.equal(await page.locator('#watch-download').getAttribute('href'), '/Project%20files/Clip.mp4');
    await page.fill('#search','');
    assert.equal(await cards.count(), 2);
    await page.setViewportSize({width:360,height:740});
    assert.equal(await page.evaluate(() => document.body.scrollWidth), 360);
    await page.fill('#search','recording');
    await page.check('#autoplay');
    await page.dispatchEvent('#watch-content video','ended');
    await page.waitForFunction(() => {
      const video = document.querySelector('#watch-content video');
      return video?.src.includes('media=converted') && video.readyState >= 1;
    });
    assert.equal(await cards.count(), 0);
    await page.goBack();
    await page.waitForFunction(() => document.querySelector('#watch-title').textContent === 'Clip.mp4');
    await page.click('#back-videos');
    await page.fill('#search','');
    assert.equal(await cards.count(), 3);
    assert.equal(await page.locator('#watch-content video').count(), 0);
    await page.reload();
    await page.waitForFunction(() => document.querySelector('#photo-status')?.textContent === '3 videos');
    await page.click('#tube-saved');
    assert.equal(await cards.count(), 1);
    assert.equal(await cards.locator('strong').innerText(), 'Clip.mp4');
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
})();
