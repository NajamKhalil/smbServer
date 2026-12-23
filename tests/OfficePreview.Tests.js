// SMB Share Manager | OfficePreview.Tests.js
// Author: Najam Khalil
// Exercise the in-browser Office reader via tests/OfficePreview.py.

const assert = require('node:assert/strict');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({channel:'msedge'});
  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(4500);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', req => {
      if (/^https?:/.test(req.url()) && !req.url().startsWith('http://127.0.0.1:18765/')) errors.push(req.url());
    });
    await page.goto('http://127.0.0.1:18765/Project%20files/Documents/');
    async function open(name) {
      await page.getByText(name,{exact:true}).dblclick();
      await page.waitForSelector('#preview[open]');
      assert.equal(await page.locator('#preview-download').getAttribute('download'),name);
    }
    async function close() {
      await page.keyboard.press('Escape');
      await page.waitForSelector('#preview-content:empty',{state:'attached'});
    }
    await open('Report.docx');
    assert.equal(await page.locator('.office-paper h1').innerText(),'Quarterly overview');
    assert.ok((await page.locator('.office-paper').innerText()).includes('<unsafe> & costs'));
    assert.equal(await page.locator('.office-paper td').innerText(),'Sales totals');
    await page.waitForFunction(() => document.querySelector('.office-paper img')?.naturalWidth);
    await close();
    await open('Pitch.pptx');
    await page.waitForSelector('.office-slide');
    assert.equal(await page.locator('.office-slide').innerText(),'First slide');
    await page.getByRole('button',{name:'Next slide'}).click();
    await page.waitForFunction(() => document.querySelector('.office-slide img')?.naturalWidth);
    assert.equal(await page.locator('.office-slide').innerText(),'Second slide');
    await close();
    await open('Sales.xlsx');
    await page.waitForSelector('.office-grid');
    assert.deepEqual(await page.locator('.office-bar option').allTextContents(),['Summary','Lines']);
    assert.deepEqual(await page.locator('.office-grid td').allTextContents(),['Sales','2025-04-22','25%','=SUM(A2:A3)']);
    await page.selectOption('.office-bar select','1');
    await page.getByText('Next rows').click();
    await page.getByText('Line 204',{exact:true}).waitFor();
    await page.setViewportSize({width:360,height:740});
    assert.equal(await page.evaluate(() => document.querySelector('#preview').scrollWidth),360);
    await close();
    await open('Broken.docx');
    await page.waitForFunction(() => document.querySelector('#preview-status').textContent.includes('Download'));
    await close();
    assert.deepEqual(errors,[]);
    console.log('PASS Word, PowerPoint, Excel, mobile layout, damaged file, local-only requests.');
  } finally {
    await browser.close();
  }
})();
