// SMB Share Manager | MediaFeed.Tests.js
// Author: Najam Khalil
// Exercise large indexed libraries and slow folder walks with Playwright.

const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    for (const app of ['MyTube','MyPhotos']) {
      const page = await browser.newPage();
      page.setDefaultTimeout(12000);
      const errors = [], offsets = [];
      page.on('pageerror', error => errors.push(error.message));
      const tube = app === 'MyTube';
      const cards = page.locator(tube ? '.video-card' : '.photo-tile');
      const makeItem = n => ({name:'Media ' + n + (n === 3542 ? '.jpg' : '.mp4'),
        modified:n < 25 ? '2025-01-01T00:00:00Z' : '2025-02-01T00:00:00Z',size:100});
      const scan = {files:3543,videos:3542,done:43508,total:43515,saved:43508,limited:10};
      const root = {url:'/Share/',name:'Share',directory:true,revision:'1',feed:true,scan,scanning:true};
      let second, third;
      const release2 = new Promise(r => { second = r; });
      const release3 = new Promise(r => { third = r; });
      await page.route('**/*media=thumbnail', route => route.fulfill({status:404}));
      await page.route('**/*list=1*', async route => {
        const u = new URL(route.request().url());
        if (u.pathname === '/') return route.fulfill({json:{user:'test',entries:[root]}});
        if (u.searchParams.get('feed') !== (tube ? 'videos' : 'media')) {
          errors.push('Unexpected folder walk ' + u.href);
          return route.fulfill({status:404});
        }
        const offset = Number(u.searchParams.get('offset'));
        offsets.push(offset);
        if (offset === 1) await release2;
        if (offset === 2) await release3;
        const start = offset * 25;
        const length = offset === 2 ? (tube ? 3542 : 3543) - start : 25;
        const entries = Array.from({length}, (_,i) => makeItem(i + start));
        return route.fulfill({json:{folders:[{parts:["Sam's videos",'Part '+offset],entries}],
          next:offset === 2 ? null : offset+1,skipped:0}});
      });
      await page.goto('http://127.0.0.1:18765/'+app);
      await cards.nth(24).waitFor({state:'attached'});
      assert.equal(await cards.count(),25);
      const first = await cards.first().elementHandle();
      second();
      await cards.nth(49).waitFor({state:'attached'});
      assert.equal(await cards.count(),50);
      assert.ok(await first.evaluate(el => el.isConnected));
      assert.ok((await cards.first().getAttribute('title')).includes('Part 1'));
      third();
      await cards.nth(tube ? 3541 : 3542).waitFor({state:'attached'});
      assert.equal(await cards.count(),tube ? 3542 : 3543);
      assert.ok(await first.evaluate(el => el.isConnected));
      assert.deepEqual(offsets,[0,1,2]);
      await page.selectOption('#photo-folder','/Share/Sam%27s%20videos/Part%201/');
      assert.equal(await cards.count(),25);
      // Without an index, keep publishing while a sibling request hangs.
      let finish;
      const gate = new Promise(r => { finish = r; });
      await page.route('**/*list=1', async route => {
        const path = new URL(route.request().url()).pathname;
        if (path === '/') return route.fulfill({json:{user:'test',entries:[{...root,feed:false,scan:null}]}});
        if (path === '/Share/') return route.fulfill({json:{entries:[
          {...makeItem(0),url:path+'0.mp4'},
          ...['one','two'].map(name => ({name,url:path+name+'/',directory:true}))
        ]}});
        if (path.endsWith('/two/')) await gate;
        else await new Promise(r => setTimeout(r,900));
        return route.fulfill({json:{entries:[{...makeItem(1),url:path+'1.mp4'}]}});
      });
      await page.reload();
      await cards.first().waitFor({state:'attached'});
      assert.equal(await cards.count(),1);
      await cards.nth(1).waitFor({state:'attached'});
      assert.equal(await cards.count(),2);
      finish();
      await cards.nth(2).waitFor({state:'attached'});
      assert.deepEqual(errors,[]);
      await page.close();
    }
  } finally { await browser.close(); }
})();
