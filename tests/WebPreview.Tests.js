// SMB Share Manager | WebPreview.Tests.js
// Author: Najam Khalil
// Exercise MyDrive interactions against synthetic shared folders.

// Run in the browser console at the synthetic fixture's /Project%20files/ URL.
// Never run against a real share: exercises UI state with synthetic files.
(async () => {
  const assert = (condition, message) => { if (!condition) throw new Error(message); };
  assert(location.hostname === '127.0.0.1' && location.port === '18765', 'Use the loopback fixture.');
  const rowFor = name => Array.from(document.querySelectorAll('.file-row'))
    .find(row => row.querySelector('.name').textContent === name);
  const menuLabels = () => Array.from($('item-menu').querySelectorAll('button'), button => button.childNodes[1].textContent);
  await load('/');
  rowFor('Project files').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true}));
  assert(menuLabels().join(',') === 'Open,Download as ZIP,Favourite folder', 'Unexpected share actions.');
  function checkDownload(path, name) {
    const original = HTMLAnchorElement.prototype.click;
    let link;
    try {
      HTMLAnchorElement.prototype.click = function () { link = this; };
      $('item-menu').querySelectorAll('button')[1].click();
      assert(link?.getAttribute('href') === path && link.download === name, 'Wrong download target for ' + name);
    } finally { HTMLAnchorElement.prototype.click = original; }
  }
  checkDownload('/Project%20files/?zip=1', 'Project files.zip');
  rowFor('Project files').querySelector('.row-more').click();
  await load('/Project%20files/');
  assert($('item-menu').hidden, 'Menu stayed open during navigation.');
  const files = Array.from(document.querySelectorAll('.file-row'));
  const click = (index, modifiers = {}) => files[index].dispatchEvent(new MouseEvent('click', {bubbles:true, ...modifiers}));
  const checked = () => files.flatMap((row, i) => row.classList.contains('is-selected') ? [i] : []).join(',');
  click(1);
  click(3, {ctrlKey:true});
  assert(checked() === '1,3', 'Ctrl-click did not add to selection.');
  click(1, {ctrlKey:true});
  assert(checked() === '3', 'Ctrl-click did not toggle off.');
  click(4);
  click(2, {shiftKey:true});
  assert(checked() === '2,3,4', 'Reverse range failed.');
  click(3, {shiftKey:true});
  assert(checked() === '3,4', 'Range anchor moved.');
  click(0, {ctrlKey:true});
  click(1, {ctrlKey:true, shiftKey:true});
  assert(checked() === '0,1,3,4', 'Additive range failed.');
  files[3].dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true}));
  assert(menuLabels().join(',') === 'Download,Delete' && checked() === '0,1,3,4', 'Group menu lost selection.');
  $('item-menu').lastElementChild.click();
  assert($('dialog-title').textContent === 'Delete 4 items?', 'Group confirmation count incorrect.');
  $('dialog-cancel').click();
  await new Promise(resolve => $('dialog').addEventListener('close', resolve, {once:true}));
  $('clear-selection').click();
  assert(!checked() && !$('files').querySelector('[aria-pressed="true"]'), 'Selection was not cleared.');
  const lastButton = Array.from(document.querySelectorAll('.row-more')).pop();
  lastButton.scrollIntoView();
  lastButton.click();
  await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  const bounds = $('item-menu').getBoundingClientRect();
  assert(bounds.height && bounds.bottom <= innerHeight && bounds.right <= innerWidth, 'Menu hidden or clipped.');
  document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true}));
  assert($('item-menu').hidden && document.activeElement === lastButton, 'Menu focus not restored.');
  rowFor('Meeting notes.txt').querySelector('.row-more').click();
  assert(menuLabels().join(',') === 'Preview,Download,Rename,Delete', 'Unexpected file actions.');
  checkDownload('/Project%20files/Meeting%20notes.txt', 'Meeting notes.txt');
  rowFor('Meeting notes.txt').querySelector('.row-more').click();
  $('item-menu').lastElementChild.click();
  assert($('dialog').open && $('dialog-title').textContent.includes('Meeting notes.txt'), 'Wrong delete target.');
  $('dialog-cancel').click();
  $('clear-selection').click();
  window.scrollTo(0, 0);
  const favouritesKey = 'lan-drive-favourites:' + data.user.toLowerCase();
  const previousFavourites = localStorage.getItem(favouritesKey);
  try {
    localStorage.removeItem(favouritesKey); loadFavourites(data.user);
    clearSelection(); controls();
    $('favourite').click();
    assert(favourites.length === 1 && favourites[0].url === data.path, 'Current folder not favourited.');
    loadFavourites(data.user);
    assert(favourites.length === 1 && document.querySelector('.favourite-open').textContent === data.name, 'Favourite did not persist.');
    loadFavourites('DEMO\\other');
    assert(favourites.length === 0, 'Favourites leaked between account keys.');
    loadFavourites(data.user);
    document.querySelector('.favourite-remove').click();
    assert(favourites.length === 0 && JSON.parse(localStorage.getItem(favouritesKey)).length === 0, 'Favourite removal did not persist.');
    await load('/');
    const selected = data.entries.find(item => item.directory); selectItem(selected);
    $('favourite').click();
    assert(favourites[0].url === selected.url, 'Selected folder not favourited.');
    document.querySelector('.favourite-open').click();
    while (loading) await new Promise(resolve => setTimeout(resolve, 10));
    assert(data.path === '/Project%20files/', 'Favourite navigation failed.');
  } finally {
    if (previousFavourites === null) localStorage.removeItem(favouritesKey);
    else localStorage.setItem(favouritesKey, previousFavourites);
    await load('/Project%20files/');
  }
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
  const ready = video => new Promise((resolve, reject) => {
    if (video.readyState >= 1) return resolve();
    video.addEventListener('loadedmetadata', resolve, {once:true});
    video.addEventListener('error', () => reject(new Error('Video failed: ' + (video.error?.message || video.error?.code))), {once:true});
  });
  previewIndex = previewItems.findIndex(item => item.name === 'Clip.mp4');
  await showPreview();
  const direct = document.querySelector('#preview-content video');
  assert(direct && direct.getAttribute('src') === previewItems[previewIndex].url + '?media=1', 'Native video did not load directly.');
  await ready(direct);
  assert(direct.videoWidth === 64 && direct.duration > 0.5, 'Native video metadata missing.');
  previewIndex = previewItems.findIndex(item => item.name === 'Old recording.avi');
  await showPreview();
  const converted = document.querySelector('#preview-content video');
  assert(converted && converted.getAttribute('src') === previewItems[previewIndex].url + '?media=converted', 'Converted video source not used.');
  assert($('preview-status').hidden && !$('preview-content').hidden, 'Converted video not shown.');
  await ready(converted);
  assert(converted.videoWidth === 64 && converted.duration > 0.5, 'Converted video metadata missing.');
  for (const [name, mode] of [['Song.wav', '1'], ['Voice.wma', 'converted']]) {
    previewIndex = previewItems.findIndex(item => item.name === name);
    await showPreview();
    const audio = document.querySelector('#preview-content audio');
    assert(audio && audio.getAttribute('src') === previewItems[previewIndex].url + '?media=' + mode, 'Audio source wrong: ' + name);
    await ready(audio);
    assert(audio.duration > 0.5 && audio.controls, 'Audio metadata or controls missing: ' + name);
    clearPreview();
    assert(!audio.getAttribute('src') && !document.querySelector('#preview-content audio'), 'Audio resources leaked.');
  }
  const originalClick = HTMLAnchorElement.prototype.click;
  let downloaded;
  try {
    HTMLAnchorElement.prototype.click = function () { downloaded = this.getAttribute('href'); };
    const selected = visibleEntries.find(item => item.name.endsWith('.txt'));
    selectItem(selected);
    $('download').disabled = false; $('download').click();
    assert(downloaded === selected.url && !downloaded.includes('preview='), 'Download routed to preview.');
  } finally { HTMLAnchorElement.prototype.click = originalClick; }
  // A rapid file switch must not let the old async task overwrite the current one.
  const txtIndex = previewItems.findIndex(item => item.name === 'Meeting notes.txt');
  previewIndex = previewItems.findIndex(item => item.name === 'Cover image.png');
  const first = showPreview();
  previewIndex = txtIndex; const second = showPreview();
  await Promise.all([first, second]);
  assert(!!document.querySelector('#preview-content pre'), 'Stale preview replaced TXT.');
  const original = previewItems[txtIndex];
  try {
    previewItems[txtIndex] = {...original, url:'/missing.txt'};
    await showPreview();
    assert(!$('preview-status').hidden && $('preview-content').hidden, 'Missing file error not shown.');
    previewItems[txtIndex] = {...original, size:3 * 1024 ** 2};
    await showPreview();
    assert($('preview-status').textContent.includes('too large'), 'Preview size limit missing.');
  } finally { previewItems[txtIndex] = original; }
  $('preview').close();
  await new Promise(resolve => requestAnimationFrame(resolve));
  assert(!previewUrl && !pdfDocument && !$('preview-content').childElementCount, 'Preview resources leaked after close.');
  assert(getComputedStyle($('preview')).display === 'none', 'Closed preview remains visible.');
  return 'PASS: favourites persistence/account separation/navigation/removal, image decoding/zoom, inert Unicode TXT, PDF rendering/pages, direct and converted video/audio playback, independent downloads, rapid switching, errors, size limits, cleanup.';
})();
