// Run in the browser console at the synthetic fixture's /Project%20files/ URL.
// Never run against a real share: exercises UI state with synthetic files.
(async () => {
  const assert = (condition, message) => { if (!condition) throw new Error(message); };
  assert(location.hostname === '127.0.0.1' && location.port === '18765', 'Use the loopback fixture.');
  if ($('preview').open) $('preview').close();
  await new Promise(resolve => requestAnimationFrame(resolve));
  assert(getComputedStyle($('preview')).display === 'none', 'Closed preview covers the app.');
  openItem(visibleEntries.find(item => item.name.endsWith('.png')));
  await showPreview();
  assert(document.querySelector('#preview-content img')?.naturalWidth > 0, 'Image did not decode.');
  $('preview-zoom').click();
  assert($('preview-content').classList.contains('actual'), 'Zoom failed.');
  previewIndex = previewItems.findIndex(item => item.name.endsWith('.txt'));
  await showPreview();
  assert($('preview-content').textContent.includes("<script>alert('must stay text')</script>"), 'TXT content lost.');
  assert(!document.querySelector('#preview-content script'), 'TXT was interpreted as HTML.');
  previewIndex = previewItems.findIndex(item => item.name.endsWith('.pdf'));
  await showPreview();
  assert(pdfDocument.numPages === 2, 'PDF did not parse.');
  assert(document.querySelector('#preview-content canvas')?.width > 0, 'PDF was not rendered.');
  pdfPage = 2; await renderPdfPage();
  assert($('pdf-page').textContent === '2 / 2' && $('pdf-next').disabled, 'PDF pagination failed.');
  const originalClick = HTMLAnchorElement.prototype.click;
  let downloaded;
  try {
    HTMLAnchorElement.prototype.click = function () { downloaded = this.getAttribute('href'); };
    selected = visibleEntries.find(item => item.name.endsWith('.txt'));
    $('download').disabled = false; $('download').click();
    assert(downloaded === selected.url && !downloaded.includes('preview='), 'Download routed to preview.');
  } finally { HTMLAnchorElement.prototype.click = originalClick; }
  // A rapid file switch must not let the old async task overwrite the current one.
  previewIndex = 0; const first = showPreview();
  previewIndex = 1; const second = showPreview();
  await Promise.all([first, second]);
  assert(!!document.querySelector('#preview-content pre'), 'Stale preview replaced TXT.');
  const original = previewItems[1];
  try {
    previewItems[1] = {...original, url:'/missing.txt'};
    await showPreview();
    assert(!$('preview-status').hidden && $('preview-content').hidden, 'Missing file error not shown.');
    previewItems[1] = {...original, size:3 * 1024 ** 2};
    await showPreview();
    assert($('preview-status').textContent.includes('too large'), 'Preview size limit missing.');
  } finally { previewItems[1] = original; }
  $('preview').close();
  await new Promise(resolve => requestAnimationFrame(resolve));
  assert(!previewUrl && !pdfDocument && !$('preview-content').childElementCount, 'Preview resources leaked after close.');
  assert(getComputedStyle($('preview')).display === 'none', 'Closed preview remains visible.');
  return 'PASS: image decoding/zoom, inert Unicode TXT, PDF rendering/pages, independent downloads, rapid switching, errors, size limits, cleanup.';
})();
