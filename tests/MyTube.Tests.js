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
    // The parent contains two videos. Its nested folder has only one.
    const channels = page.locator('button.channel-card');
    assert.equal(await channels.count(),1);
    assert.equal(await channels.locator('strong').innerText(),'Project files');
    assert.match(await channels.innerText(),/2 videos/);
    await channels.click();
    assert.equal(await cards.count(),2);
    assert.equal(await cards.filter({hasText:'Nested.MP4'}).count(),0);
    await page.fill('#search','recording');
    assert.equal(await cards.count(),1);
    await page.fill('#search','');
    await cards.filter({hasText:'Clip.mp4'}).click();
    await page.waitForFunction(() => document.querySelector('#watch-content video')?.readyState >= 1);
    assert.equal(await cards.count(),1);
    assert.equal(await cards.locator('strong').innerText(),'Old recording.avi');
    await page.click('#back-videos');
    assert.equal(await cards.count(),2);
    await page.click('#channel-toggle');
    assert.equal(await cards.count(),3);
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
    await cards.click();
    await page.click('#watch-channel');
    assert.equal(await cards.count(),2);
    assert.equal(await page.evaluate(() => document.body.scrollWidth),360);
    await page.reload();
    await page.waitForSelector('div.channel-card');
    assert.equal(await cards.count(),2);
    await page.click('#channel-toggle');
    await page.goBack();
    await page.waitForSelector('div.channel-card');
    assert.equal(await cards.count(),2);
    await page.click('#channel-toggle');
    // Distinct paths with the same leaf name remain separate channels.
    let single = false;
    await page.route('**/Project%20files/?list=1', async route => {
      const listing = await (await route.fetch()).json();
      listing.entries = [];
      listing.folders = [];
      for (const name of ['A','B','C','D','E']) {
        const url = '/Project%20files/' + name + '/Clips/';
        listing.entries.push({name:name + ' / Clips',url,directory:true});
        listing.folders.push({url,entries:(single && name === 'E' ? [1] : [1,2]).map(n => ({
          name:name+n+'.mp4',url:url+n+'.mp4',directory:false,modified:'2025-08-01T12:00:00Z'
        }))});
      }
      await route.fulfill({json:listing});
    });
    await page.click('#photo-refresh');
    await page.getByText('Channels (5)').waitFor();
    assert.equal(await channels.count(),4);
    await page.click('#channel-toggle');
    assert.equal(await channels.count(),5);
    await page.locator('[title="Project files / E / Clips"]').click();
    assert.deepEqual(await cards.locator('strong').allTextContents(),['E1.mp4','E2.mp4']);
    single = true;
    await page.click('#photo-refresh');
    await page.getByText('Channels (4)').waitFor();
    assert.equal(await cards.count(),9);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
})();
