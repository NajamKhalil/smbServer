'use strict';
const $ = id => document.getElementById(id);
const driveHome = '/Mydrive';
const paths = {
  apps: 'M5 5h.01M12 5h.01M19 5h.01M5 12h.01M12 12h.01M19 12h.01M5 19h.01M12 19h.01M19 19h.01',
  more: 'M12 5h.01M12 12h.01M12 19h.01',
  close: 'M6 6l12 12M6 18L18 6',
  clock: 'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 7v5l3 2',
  folder: 'M3 7V5a1 1 0 0 1 1-1h5l2 3h9a1 1 0 0 1 1 1v11a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V7Z',
  file: 'M14 3H6a1 1 0 0 0-1 1v16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V8l-5-5Zm0 0v5h5M8 13h8M8 17h5',
  search: 'M21 21l-5-5M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0Z',
  upload: 'M12 16V3m-5 5 5-5 5 5M4 15v5h16v-5',
  download: 'M12 3v13m-5-5 5 5 5-5M4 16v5h16v-5',
  addfolder: 'M3 7V5h6l2 3h10v12H3V7Zm9 4v6m-3-3h6',
  edit: 'm15 4 5 5M4 20l5-1L21 7l-5-5L4 14v6Z',
  trash: 'M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7',
  refresh: 'M20 8A8 8 0 1 0 21 14M20 3v5h-5',
  grid: 'M3 3h7v7H3V3Zm11 0h7v7h-7V3ZM3 14h7v7H3v-7Zm11 0h7v7h-7v-7Z',
  list: 'M3 5h2m4 0h12M3 12h2m4 0h12M3 19h2m4 0h12',
  shield: 'm12 2 8 4v6c0 5-8 10-8 10S4 17 4 12V6l8-4Zm-4 9 3 3 5-6',
  open: 'm9 5 7 7-7 7',
  star: 'm12 3 2.8 5.7 6.2.9-4.5 4.4 1.1 6.2-5.6-3-5.6 3 1.1-6.2L3 9.6l6.2-.9Z'
};
function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(svg.namespaceURI, 'path');
  path.setAttribute('d', paths[name] || paths.file); svg.append(path); return svg;
}
document.querySelectorAll('[data-icon]').forEach(el => el.append(icon(el.dataset.icon)));
let data = null, selected = null, loading = false, busy = false, requestId = 0, activeUpload = null, cancelUploads = false, toastTimer;
let view = 'grid';
let visibleEntries = [], previewItems = [], previewIndex = 0, previewRequest = 0, previewAbort = null, previewUrl = null;
let pdfTask = null, pdfDocument = null, pdfPage = 1, pdfRender = null, pdfGeneration = 0;
try { if (localStorage.getItem('lan-drive-view') === 'list') view = 'list'; } catch (_) {}
const text = (tag, value, cls) => { const el = document.createElement(tag); el.textContent = value; if (cls) el.className = cls; return el; };
let favourites = [], favouritesUser = null;
const recentKey = user => 'lan-drive-recent:' + user.toLowerCase();
function recentItems(user) {
  try {
    const saved = JSON.parse(localStorage.getItem(recentKey(user)) || '[]');
    return saved.filter(item => item && typeof item.name === 'string' &&
      typeof item.url === 'string' && /^\/(?!\/)[^\\?#\s]+$/.test(item.url) &&
      new URL(item.url, location.origin).pathname === item.url &&
      typeof item.directory === 'boolean' && item.directory === item.url.endsWith('/')).slice(0, 20);
  } catch (_) { return []; }
}
function saveRecent(user, items) {
  try {
    if (items.length) localStorage.setItem(recentKey(user), JSON.stringify(items.slice(0, 20)));
    else localStorage.removeItem(recentKey(user));
  } catch (_) { notify('Could not update recent items in this browser.'); }
}
function remember(item, user) {
  if (!user || item.url === '/') return;
  const others = recentItems(user).filter(entry => entry.url !== item.url);
  saveRecent(user, [{name:item.name, url:item.url, directory:item.directory}, ...others]);
}
function renderRecent() {
  const list = $('recent-list'), user = data.user, items = recentItems(user);
  list.replaceChildren();
  $('recent-clear').hidden = !items.length;
  if (!items.length) list.append(text('p', 'Open a folder or file to see it here.'));
  for (const item of items) {
    const row = text('div', '', 'recent-row');
    const open = text('button', '', 'recent-open');
    const label = text('span', item.name);
    let path = item.url;
    try { path = decodeURIComponent(path); } catch (_) {}
    label.append(text('small', path)); open.title = path;
    open.append(icon(item.directory ? 'folder' : 'file'), label);
    open.addEventListener('click', () => {
      $('recents').close();
      if (item.directory) navigate(item.url);
      else navigate(item.url.slice(0, item.url.lastIndexOf('/') + 1), item);
    });
    const remove = text('button', '×', 'recent-remove');
    remove.setAttribute('aria-label', 'Remove from recent: ' + item.name);
    remove.addEventListener('click', () => {
      saveRecent(user, recentItems(user).filter(entry => entry.url !== item.url));
      renderRecent();
    });
    row.append(open, remove); list.append(row);
  }
}
$('recent').addEventListener('click', () => { renderRecent(); $('recents').showModal(); });
$('recent-close').addEventListener('click', () => $('recents').close());
$('recent-clear').addEventListener('click', () => { saveRecent(data.user, []); renderRecent(); });
function favouriteTarget() {
  if (selected) return selected.directory ? selected : null;
  return data?.share ? {name:data.name, url:data.path} : null;
}
function saveFavourites() {
  try { localStorage.setItem('lan-drive-favourites:' + favouritesUser, JSON.stringify(favourites)); }
  catch (_) { notify('Favourites could not be saved in this browser.'); }
  renderFavourites(); controls();
}
function loadFavourites(user) {
  favouritesUser = user.toLowerCase();
  favourites = [];
  try {
    const saved = JSON.parse(localStorage.getItem('lan-drive-favourites:' + favouritesUser) || '[]');
    if (Array.isArray(saved)) favourites = saved.filter(item =>
      item && typeof item.name === 'string' && typeof item.url === 'string' &&
      /^\/(?!\/)[^\\?#]*\/$/.test(item.url)).slice(0, 200);
  } catch (_) {}
  renderFavourites();
}
function renderFavourites() {
  const list = $('favourites-list'); list.replaceChildren();
  if (!favourites.length) list.append(text('p', 'Select a folder and choose Favourite folder.', 'favourites-empty'));
  for (const item of favourites) {
    const row = text('div', '', 'favourite-row');
    const open = text('button', item.name, 'favourite-open'); open.title = item.url;
    open.addEventListener('click', () => navigate(item.url));
    const remove = text('button', '×', 'favourite-remove');
    remove.setAttribute('aria-label', 'Remove favourite: ' + item.name);
    remove.addEventListener('click', () => { favourites = favourites.filter(entry => entry.url !== item.url); saveFavourites(); });
    row.append(open, remove); list.append(row);
  }
}
$('favourite').addEventListener('click', () => {
  const item = favouriteTarget();
  if (!item || busy || loading || !favouritesUser) return;
  if (favourites.some(entry => entry.url === item.url)) favourites = favourites.filter(entry => entry.url !== item.url);
  else {
    if (favourites.length >= 200) { notify('You can save up to 200 favourite folders.'); return; }
    favourites.push({name:item.name, url:item.url});
  }
  saveFavourites();
});
function notify(message) { $('toast').textContent = message; $('toast').hidden = false; clearTimeout(toastTimer); toastTimer = setTimeout(() => $('toast').hidden = true, 6500); }
function size(value) { if (value == null) return '—'; if (value < 1024) return value + ' B'; const units = ['KB','MB','GB']; let i = -1; do { value /= 1024; i++; } while (value >= 1024 && i < 2); return value.toFixed(value < 10 ? 1 : 0) + ' ' + units[i]; }
function controls() {
  closeMenu();
  $('clear-selection').hidden = !selected;
  $('actions').classList.toggle('selecting', !!selected);
  $('new-folder').hidden = !!selected || !data?.canWrite;
  $('recent').disabled = busy || loading || !data;
  const target = favouriteTarget();
  const saved = !!target && favourites.some(item => item.url === target.url);
  $('favourite').disabled = !target || busy || loading;
  $('favourite').setAttribute('aria-pressed', saved);
  $('favourite-label').textContent = saved ? 'Remove favourite' : 'Favourite folder';
  $('favourite').setAttribute('aria-label', saved ? 'Remove favourite folder' : 'Add favourite folder');
  $('favourite').title = saved ? 'Remove favourite folder' : 'Add selected or current folder to favourites';
  const writable = !!data?.canWrite && !busy && !loading;
  $('upload').disabled = $('new-folder').disabled = !writable;
  $('rename').disabled = $('delete').disabled = !writable || !selected;
  $('download').disabled = !selected || busy || loading;
  $('download').title = $('download-label').textContent = selected?.directory ? 'Download as ZIP' : 'Download';
  for (const id of ['rename','delete','download','favourite']) $(id).hidden = $(id).disabled;
  $('permission').hidden = !data?.share;
  $('permission').textContent = data?.canWrite ? 'Read / write share' : 'Read-only share';
  $('permission').classList.toggle('read-only', !data?.canWrite);
  $('permission').title = 'Your Windows folder permissions also apply.';
}
const menu = $('item-menu');
let menuTrigger = null, menuScrollY = 0;
function closeMenu(restore = false) {
  if (!menuTrigger) return;
  menu.hidden = true;
  menuTrigger.setAttribute('aria-expanded', 'false');
  if (restore) menuTrigger.focus({preventScroll:true});
  menuTrigger = null;
}
function selectItem(item, row) {
  selected = item;
  const previous = $('files').querySelector('.is-selected');
  if (previous) {
    previous.classList.remove('is-selected');
    previous.querySelector('.filename').setAttribute('aria-pressed', 'false');
  }
  if (row) {
    row.classList.add('is-selected');
    row.querySelector('.filename').setAttribute('aria-pressed', 'true');
  }
  controls();
}
function showMenu(item, row, trigger, pointer) {
  if (busy || loading) return;
  selectItem(item, row);
  menuTrigger = trigger;
  trigger.setAttribute('aria-expanded', 'true');
  menu.replaceChildren();
  function action(label, symbol, run, shortcut) {
    const button = text('button', '');
    button.setAttribute('role', 'menuitem');
    button.tabIndex = -1;
    button.append(icon(symbol), label);
    if (shortcut) button.append(text('kbd', shortcut));
    button.addEventListener('click', () => { closeMenu(true); run(); });
    menu.append(button);
  }
  if (item.directory || previewKind(item)) {
    action(item.directory ? 'Open' : 'Preview', 'open', () => openItem(item), 'Enter');
  }
  if (!$('download').disabled) action($('download').title, 'download', () => $('download').click());
  if (!$('favourite').disabled) action($('favourite-label').textContent, 'star', () => $('favourite').click());
  if (!$('rename').disabled) action('Rename', 'edit', () => $('rename').click(), 'F2');
  if (!$('delete').disabled) {
    menu.append(document.createElement('hr'));
    action('Delete', 'trash', () => $('delete').click(), 'Delete');
  }
  const rect = trigger.getBoundingClientRect();
  menuScrollY = window.scrollY;
  menu.hidden = false;
  const x = pointer ? pointer.clientX : rect.right - menu.offsetWidth;
  const y = pointer ? pointer.clientY : rect.bottom;
  menu.style.left = Math.max(8, Math.min(x, document.documentElement.clientWidth - menu.offsetWidth - 8)) + 'px';
  menu.style.top = Math.max(8, Math.min(y, innerHeight - menu.offsetHeight - 8)) + 'px';
  menu.firstElementChild.focus({preventScroll:true});
}
menu.addEventListener('keydown', e => {
  const items = Array.from(menu.querySelectorAll('button'));
  const index = items.indexOf(e.target);
  if (e.key === 'Tab') return closeMenu(true);
  if (e.key === 'Escape') closeMenu(true);
  else if (e.key === 'ArrowDown') items[(index + 1) % items.length].focus();
  else if (e.key === 'ArrowUp') items[(index + items.length - 1) % items.length].focus();
  else if (e.key === 'Home') items[0].focus();
  else if (e.key === 'End') items.at(-1).focus();
  else return;
  e.preventDefault();
  e.stopPropagation();
});
document.addEventListener('pointerdown', e => {
  if (!menu.contains(e.target) && !menuTrigger?.contains(e.target)) closeMenu();
});
document.addEventListener('focusin', e => {
  if (!menu.contains(e.target) && e.target !== menuTrigger) closeMenu();
});
window.addEventListener('resize', () => closeMenu());
// A scroll that brought the button into view can dispatch after the click.
window.addEventListener('scroll', () => { if (window.scrollY !== menuScrollY) closeMenu(); });
$('clear-selection').addEventListener('click', () => selectItem(null));
$('drop-zone').addEventListener('click', e => {
  if (selected && !e.target.closest('.file-row,button,select,.toolbar')) selectItem(null);
});
document.addEventListener('keydown', e => {
  if (!selected || e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey ||
      e.target.closest('input,select,dialog')) return;
  if (e.key === 'Escape') selectItem(null);
  if (e.key === 'F2' || e.key === 'Delete') {
    e.preventDefault();
    closeMenu(true);
    $(e.key === 'F2' ? 'rename' : 'delete').click();
  }
});
function render() {
  if (!data) return;
  const query = $('search').value.toLocaleLowerCase();
  const entries = data.entries.filter(item => item.name.toLocaleLowerCase().includes(query));
  const order = $('sort').value;
  entries.sort((a,b) => Number(b.directory) - Number(a.directory) ||
    (order === 'modified' ? (Date.parse(b.modified) || 0) - (Date.parse(a.modified) || 0) :
     order === 'size' ? (b.size || 0) - (a.size || 0) : 0) ||
    a.name.localeCompare(b.name, undefined, {numeric:true, sensitivity:'base'}));
  const container = $('files'); container.replaceChildren(); container.className = 'files ' + view;
  visibleEntries = entries;
  $('list-view').classList.toggle('selected', view === 'list'); $('grid-view').classList.toggle('selected', view === 'grid');
  $('list-view').setAttribute('aria-pressed', view === 'list'); $('grid-view').setAttribute('aria-pressed', view === 'grid');
  const header = text('div', '', 'list-header');
  header.append(text('span','Name'), text('span','Date modified','modified'), text('span','Size','size'), text('span',''));
  container.append(header);
  for (const item of entries) {
    const row = text('div', '', 'file-row');
    row.classList.toggle('is-selected', selected?.url === item.url);
    const filename = text('button', '', 'filename');
    filename.setAttribute('aria-pressed', selected?.url === item.url);
    const category = item.directory ? 'folder' : /\.(png|jpg|jpeg|gif|webp|svg|heic)$/i.test(item.name) ? 'image' : ['video','audio'].includes(previewKind(item)) ? previewKind(item) : /\.(txt|pdf|docx?|xlsx?|csv|md)$/i.test(item.name) ? 'document' : '';
    const fileIcon = text('span', '', 'file-icon ' + category); fileIcon.append(icon(item.directory ? 'folder' : 'file'));
    const name = text('span', item.name, 'name'); name.title = item.name;
    filename.append(fileIcon, name);
    const date = item.modified ? new Date(item.modified).toLocaleDateString(undefined, {month:'short', day:'numeric', year:'numeric'}) : 'Shared folder';
    const more = text('button', '', 'row-more');
    more.append(icon('more'));
    more.title = 'More actions';
    more.setAttribute('aria-label', 'More actions for ' + item.name);
    more.setAttribute('aria-haspopup', 'menu');
    more.setAttribute('aria-expanded', 'false');
    more.addEventListener('click', e => {
      e.stopPropagation();
      if (menuTrigger === more) closeMenu(true);
      else showMenu(item, row, more);
    });
    row.append(filename, text('span', date, 'modified'), text('span', item.directory ? 'Folder' : size(item.size), 'size'), more);
    row.addEventListener('click', () => selectItem(item, row));
    row.addEventListener('dblclick', e => { if (!more.contains(e.target)) openItem(item); });
    row.addEventListener('contextmenu', e => {
      e.preventDefault();
      showMenu(item, row, more, e);
    });
    row.addEventListener('keydown', e => {
      if (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) {
        e.preventDefault();
        showMenu(item, row, more);
      } else if (e.target === filename && e.key === 'Enter') {
        e.preventDefault();
        openItem(item);
      }
    });
    container.append(row);
  }
  $('empty').hidden = entries.length !== 0;
  $('empty-title').textContent = query ? 'No matching files' : data.share ? 'This folder is empty' : 'No shared folders yet';
  $('empty-message').textContent = query ? 'Try another name.' : data.canWrite ? 'Drop files here, or use Upload files to get started.' : data.share ? 'Your account has read-only access to this share.' : 'Enable browser access for a share in the Windows app.';
  $('count').textContent = entries.length + (entries.length === 1 ? ' item' : ' items');
  controls();
}
function breadcrumbs() {
  const root = $('breadcrumbs'); root.replaceChildren();
  root.hidden = !data.share;
  const button = text('button','Shared folders'); button.addEventListener('click', () => navigate(driveHome)); root.append(button);
  const parts = data.path.split('/').filter(Boolean); let url = '/';
  parts.forEach((part, index) => {
    root.append(text('span','›')); url += part + '/';
    if (index === parts.length - 1) root.append(text('span', decodeURIComponent(part), 'current'));
    else { const crumb = text('button', decodeURIComponent(part)); const target = url; crumb.addEventListener('click', () => navigate(target)); root.append(crumb); }
  });
}
async function load(path, reopen = null) {
  const previousUser = data?.user;
  if ($('recents').open) $('recents').close();
  $('recent-list').replaceChildren();
  if ($('preview').open) $('preview').close();
  const id = ++requestId; loading = true; selected = null; data = null; controls();
  favourites = []; favouritesUser = null; $('favourites-list').replaceChildren();
  $('loading').hidden = false; $('files').replaceChildren(); $('empty').hidden = true; $('notice').hidden = true;
  try {
    const response = await fetch(path + '?list=1', {credentials:'same-origin', cache:'no-store'});
    const result = await response.json(); if (!response.ok) throw new Error(result.error || 'Could not open folder.');
    if (id !== requestId) return;
    data = result; $('title').textContent = data.name; document.title = data.name + ' · MyDrive';
    loadFavourites(data.user);
    if (!reopen && data.share) remember({name:data.name, url:data.path, directory:true}, data.user);
    $('user').textContent = data.user; $('avatar').textContent = data.user.split('\\').pop().charAt(0).toUpperCase(); $('avatar').title = data.user;
    breadcrumbs(); $('notice').hidden = !data.truncated; $('notice').textContent = 'Showing the first 5,000 items in this folder.';
  } catch (error) {
    if (id !== requestId) return;
    $('notice').textContent = error.message; $('notice').hidden = false;
  } finally {
    if (id === requestId) { loading = false; $('loading').hidden = true; render(); controls(); }
  }
  // Only reopen a file returned by the current account's fresh folder listing.
  if (reopen && data && data.user === previousUser) {
    const file = visibleEntries.find(entry => !entry.directory && entry.url === reopen.url);
    if (file) openItem(file);
    else notify('File unavailable in this folder. It may have moved or been deleted.');
  }
}
function navigate(path, reopen = null) { if (busy) { notify('Wait for the current operation to finish.'); return; } history.pushState(null,'',path); $('search').value = ''; load(path, reopen); }
function downloadItem(item) {
  if (busy || loading) return;
  const a = document.createElement('a');
  a.href = item.url + (item.directory ? '?zip=1' : '');
  a.download = item.name + (item.directory ? '.zip' : '');
  a.click();
  remember(item, data?.user);
}
const PREVIEW_KINDS = { jpg:'image', jpeg:'image', png:'image', gif:'image', webp:'image', bmp:'image', ico:'image', pdf:'pdf', txt:'text',
  mp4:'video', m4v:'video', webm:'video', ogv:'video', mov:'video', mkv:'video', avi:'video', wmv:'video',
  flv:'video', mpg:'video', mpeg:'video', mts:'video', m2ts:'video', ts:'video', '3gp':'video', '3g2':'video', vob:'video',
  asf:'video', divx:'video', f4v:'video', mxf:'video', rm:'video', rmvb:'video', ogm:'video', dv:'video',
  mp3:'audio', wav:'audio', wave:'audio', m4a:'audio', aac:'audio', flac:'audio', ogg:'audio', oga:'audio',
  opus:'audio', weba:'audio', wma:'audio', aiff:'audio', aif:'audio', amr:'audio', ac3:'audio', dts:'audio',
  ape:'audio', mka:'audio', m4b:'audio', au:'audio', caf:'audio', wv:'audio' };
const NATIVE_VIDEO = new Set(['mp4','m4v','webm','ogv','ogg','mov']);
const NATIVE_AUDIO = new Set(['mp3','wav','wave','m4a','aac','flac','ogg','oga','opus','weba','m4b']);
function extensionOf(name) { const match = name.match(/\.([a-z0-9]+)$/i); return match ? match[1].toLowerCase() : ''; }
function previewKind(item) { return item.directory ? null : PREVIEW_KINDS[extensionOf(item.name)] || null; }
function openItem(item) {
  if (busy) return;
  if (item.directory) navigate(item.url);
  else if (previewKind(item)) {
    previewItems = visibleEntries.filter(previewKind);
    previewIndex = previewItems.findIndex(entry => entry.url === item.url);
    $('preview').showModal(); $('preview-close').focus(); showPreview();
  } else downloadItem(item);
}
function clearPreview() {
  ++previewRequest; previewAbort?.abort(); previewAbort = null;
  ++pdfGeneration; pdfRender?.cancel(); pdfRender = null; pdfTask?.destroy(); pdfTask = null; pdfDocument = null;
  $('pdf-controls').hidden = true;
  const video = $('preview-content').querySelector('video, audio');
  if (video) { video.pause(); video.removeAttribute('src'); video.load(); }
  $('preview-content').replaceChildren(); $('preview-content').classList.remove('actual');
  if (previewUrl) URL.revokeObjectURL(previewUrl);
  previewUrl = null; $('preview-zoom').hidden = true; $('preview-zoom').textContent = 'Actual size';
}
async function showPreview() {
  clearPreview();
  const id = previewRequest, item = previewItems[previewIndex], kind = previewKind(item);
  const mime = kind === 'image' ? 'image/' + (extensionOf(item.name) === 'jpg' ? 'jpeg' : extensionOf(item.name)) : kind === 'pdf' ? 'application/pdf' : 'text/plain';
  const controller = new AbortController(); previewAbort = controller;
  $('preview-name').textContent = item.name;
  $('preview-count').textContent = (previewIndex + 1) + ' / ' + previewItems.length;
  $('preview-download').href = item.url; $('preview-download').download = item.name;
  $('preview-prev').disabled = previewIndex === 0;
  $('preview-next').disabled = previewIndex === previewItems.length - 1;
  const status = $('preview-status'), content = $('preview-content');
  status.hidden = false; status.textContent = 'Loading preview…'; content.hidden = true;
  if (kind === 'video' || kind === 'audio') { await playMedia(item, id, controller, kind); return; }
  try {
    const limit = (kind === 'text' ? 2 : 100) * 1024 ** 2;
    if (item.size > limit) throw new Error('This file is too large to preview. Use Download.');
    const response = await fetch(item.url + '?preview=1', {credentials:'same-origin',cache:'no-store',signal:controller.signal});
    if (!response.ok) throw new Error(response.status === 403 ? 'You no longer have permission to view this file.' : response.status === 413 ? 'This file is too large to preview. Use Download.' : 'Preview unavailable. The file may have moved or been deleted.');
    const blob = await response.blob();
    if (id !== previewRequest) return;
    if (blob.size > limit) throw new Error('This file is too large to preview. Use Download.');
    if (mime === 'text/plain') {
      const bytes = new Uint8Array(await blob.arrayBuffer());
      if (id !== previewRequest) return;
      const encoding = bytes[0] === 255 && bytes[1] === 254 ? 'utf-16le' : bytes[0] === 254 && bytes[1] === 255 ? 'utf-16be' : 'utf-8';
      content.append(text('pre', new TextDecoder(encoding).decode(bytes)));
    } else {
      previewUrl = URL.createObjectURL(new Blob([blob], {type:mime}));
      if (mime === 'application/pdf') {
        const pdfjs = await import('/?asset=PdfRenderer.mjs');
        if (id !== previewRequest) return;
        pdfjs.GlobalWorkerOptions.workerSrc = '/?asset=PdfWorker.mjs';
        const bytes = new Uint8Array(await blob.arrayBuffer());
        if (id !== previewRequest) return;
        pdfTask = pdfjs.getDocument({data:bytes,isEvalSupported:false,useWasm:false,useSystemFonts:true});
        pdfTask.onPassword = () => { if (id === previewRequest) { status.hidden = false; status.textContent = 'This PDF needs a password. Download it to open it.'; } };
        const loadedDocument = await pdfTask.promise;
        if (id !== previewRequest) return;
        pdfDocument = loadedDocument;
        pdfPage = 1; $('pdf-controls').hidden = false;
        await renderPdfPage();
        if (id !== previewRequest) return;
      } else {
        const image = new Image(); image.alt = item.name; image.src = previewUrl;
        await image.decode();
        if (id !== previewRequest) return;
        content.append(image); $('preview-zoom').hidden = false;
      }
    }
    status.hidden = true; content.hidden = false;
    remember(item, data?.user);
  } catch (error) {
    if (id !== previewRequest || error.name === 'AbortError') return;
    status.hidden = false; status.textContent = error.name === 'EncodingError' ? 'This image cannot be displayed. Use Download to open it.' : error.message;
  }
}
async function playMedia(item, id, controller, kind) {
  const status = $('preview-status'), content = $('preview-content');
  const video = document.createElement(kind);
  video.addEventListener('loadedmetadata', () => {
    if (id === previewRequest) remember(item, data?.user);
  }, {once:true});
  video.controls = true; video.playsInline = true; video.preload = 'metadata';
  video.setAttribute('aria-label', item.name);
  const fail = message => {
    if (id !== previewRequest) return;
    status.hidden = false; status.textContent = message; content.hidden = true;
  };
  const convert = async () => {
    status.hidden = false; status.textContent = 'Preparing ' + kind + '…'; content.hidden = true;
    while (id === previewRequest) {
      let state;
      try {
        const response = await fetch(item.url + '?media=status', {credentials:'same-origin',cache:'no-store',signal:controller.signal});
        if (!response.ok) throw new Error('This media file is no longer available.');
        state = await response.json();
      } catch (error) { if (id === previewRequest && error.name !== 'AbortError') fail(error.message); return; }
      if (id !== previewRequest) return;
      if (state.state === 'ready') {
        video.dataset.converted = '1';
        video.src = item.url + '?media=converted'; content.hidden = false; status.hidden = true;
        video.play().catch(() => {});
        return;
      }
      if (state.state === 'error') { fail(state.message || 'This media file cannot be played here. Use Download.'); return; }
      status.textContent = 'Preparing ' + kind + '…' + (state.percent > 0 ? ' ' + state.percent + '%' : '');
      await new Promise(resolve => setTimeout(resolve, 1200));
    }
  };
  video.addEventListener('error', () => {
    if (id !== previewRequest) return;
    if (video.dataset.converted === '1') { fail('This media file cannot be played in this browser. Use Download.'); return; }
    video.dataset.converted = '1';
    convert();
  });
  content.append(video);
  if ((kind === 'audio' ? NATIVE_AUDIO : NATIVE_VIDEO).has(extensionOf(item.name))) {
    video.src = item.url + '?media=1'; content.hidden = false; status.hidden = true;
  } else {
    await convert();
  }
}
async function renderPdfPage() {
  const generation = ++pdfGeneration, doc = pdfDocument;
  pdfRender?.cancel();
  $('pdf-prev').disabled = pdfPage <= 1;
  $('pdf-next').disabled = pdfPage >= doc.numPages;
  $('pdf-page').textContent = pdfPage + ' / ' + doc.numPages;
  try {
    const page = await doc.getPage(pdfPage);
    if (generation !== pdfGeneration) return;
    const original = page.getViewport({scale:1});
    const width = Math.min(1400, Math.max(300, $('preview').clientWidth - 32));
    const scale = Math.min(width / original.width, Math.sqrt(8000000 / (original.width * original.height)));
    const viewport = page.getViewport({scale});
    const canvas = document.createElement('canvas'); canvas.width = Math.ceil(viewport.width); canvas.height = Math.ceil(viewport.height);
    canvas.setAttribute('aria-label', 'PDF page ' + pdfPage); canvas.setAttribute('role','img');
    pdfRender = page.render({canvasContext:canvas.getContext('2d'),viewport});
    await pdfRender.promise;
    if (generation !== pdfGeneration) return;
    $('preview-content').replaceChildren(canvas);
    $('preview-content').scrollTop = 0;
  } catch (error) {
    if (generation !== pdfGeneration || error.name === 'RenderingCancelledException') return;
    $('preview-status').hidden = false; $('preview-status').textContent = 'Could not render this PDF page. Use Download to open it.';
    throw error;
  }
}
for (const [id, delta] of [['pdf-prev',-1],['pdf-next',1]]) $(id).addEventListener('click', () => {
  if (!pdfDocument) return;
  pdfPage = Math.max(1, Math.min(pdfDocument.numPages, pdfPage + delta)); renderPdfPage().catch(() => {});
});
function stepPreview(delta) { const next = previewIndex + delta; if (next >= 0 && next < previewItems.length) { previewIndex = next; showPreview(); } }
$('preview-close').addEventListener('click', () => $('preview').close());
$('preview').addEventListener('close', clearPreview);
$('preview-prev').addEventListener('click', () => stepPreview(-1));
$('preview-next').addEventListener('click', () => stepPreview(1));
$('preview-zoom').addEventListener('click', () => { const actual = $('preview-content').classList.toggle('actual'); $('preview-zoom').textContent = actual ? 'Fit to screen' : 'Actual size'; });
$('preview').addEventListener('keydown', e => { if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); stepPreview(e.key === 'ArrowLeft' ? -1 : 1); } });
function ask(title, description, initial, confirmText = 'Save', danger = false) {
  return new Promise(resolve => {
    $('dialog-title').textContent = title; $('dialog-description').textContent = description;
    $('dialog-label').hidden = initial === null; $('dialog-input').value = initial || ''; $('dialog-input').required = initial !== null;
    $('dialog-submit').textContent = confirmText; $('dialog-submit').classList.toggle('danger', danger);
    $('dialog').returnValue = '';
    $('dialog').addEventListener('close', () => resolve($('dialog').returnValue === 'ok' ? (initial === null ? true : $('dialog-input').value) : null), {once:true});
    $('dialog').showModal(); if (initial !== null) { $('dialog-input').focus(); $('dialog-input').select(); } else $('dialog-cancel').focus();
  });
}
$('dialog-form').addEventListener('submit', e => { e.preventDefault(); $('dialog').close('ok'); });
$('dialog-cancel').addEventListener('click', () => $('dialog').close('cancel'));
async function mutate(action, name, to) {
  const path = data.path; busy = true; controls();
  try {
    const query = new URLSearchParams({action, name}); if (to != null) query.set('to',to);
    const response = await fetch(path + '?' + query, {method:'POST', credentials:'same-origin', headers:{'X-SMB-CSRF':data.csrf}});
    const result = await response.json(); if (!response.ok) throw new Error(result.error || 'Operation failed.');
    notify(action === 'delete' ? 'Item deleted.' : action === 'rename' ? 'Item renamed.' : 'Folder created.');
    await load(path);
  } catch (error) { notify(error.message); } finally { busy = false; controls(); }
}
async function upload(files) {
  if (!data?.canWrite || busy || loading) { notify('Open a writable shared folder first.'); return; }
  const chosen = Array.from(files); if (!chosen.length) return;
  const path = data.path, csrf = data.csrf; let succeeded = 0;
  busy = true; cancelUploads = false; controls(); $('transfer').hidden = false;
  try {
    for (let i = 0; i < chosen.length && !cancelUploads; i++) {
      const file = chosen[i]; if (file.size > 1024 ** 3) { notify(file.name + ': maximum file size is 1 GB.'); continue; }
      $('transfer-title').textContent = 'Uploading ' + (i + 1) + ' of ' + chosen.length;
      $('transfer-file').textContent = file.name; $('progress').value = 0;
      try {
        await new Promise((resolve,reject) => {
          const xhr = new XMLHttpRequest(); activeUpload = xhr;
          xhr.open('POST', path + '?' + new URLSearchParams({action:'upload',name:file.name}));
          xhr.setRequestHeader('X-SMB-CSRF',csrf); xhr.setRequestHeader('Content-Type','application/octet-stream');
          xhr.timeout = 15 * 60 * 1000;
          xhr.upload.onprogress = event => { if (event.lengthComputable) $('progress').value = event.loaded / event.total * 100; };
          xhr.onload = () => {
            if (xhr.status >= 200 && xhr.status < 300) resolve();
            else { let message = 'Upload failed.'; try { message = JSON.parse(xhr.responseText).error || message; } catch (_) {} reject(new Error(message)); }
          };
          xhr.onerror = () => reject(new Error('Connection lost. Check the folder before retrying.'));
          xhr.onabort = () => reject(new Error('Upload cancelled.'));
          xhr.ontimeout = () => reject(new Error('Upload timed out. Check the folder before retrying.'));
          xhr.send(file);
        }); succeeded++;
      } catch (error) { notify(file.name + ': ' + error.message); }
      finally { activeUpload = null; }
    }
    if (succeeded) notify(succeeded + (succeeded === 1 ? ' file uploaded.' : ' files uploaded.'));
    await load(path);
  } finally { busy = false; $('transfer').hidden = true; $('file-input').value = ''; controls(); }
}
$('upload').addEventListener('click', () => $('file-input').click());
$('file-input').addEventListener('change', () => upload($('file-input').files));
$('cancel-upload').addEventListener('click', () => { cancelUploads = true; activeUpload?.abort(); });
$('new-folder').addEventListener('click', async () => { const name = await ask('New folder','Create a folder in ' + data.name + '.', 'Untitled folder', 'Create'); if (name !== null) mutate('mkdir', name); });
$('rename').addEventListener('click', async () => { if (!selected) return; const item = selected; const name = await ask('Rename item','Choose a new name. Existing items will not be overwritten.',item.name,'Rename'); if (name !== null && name !== item.name) mutate('rename',item.name,name); });
$('delete').addEventListener('click', async () => {
  if (!selected) return; const item = selected;
  const yes = await ask('Delete ' + item.name + '?','This permanently deletes the item from the PC. There is no web recycle bin. Folders must be empty.',null,'Delete',true);
  if (yes) mutate('delete',item.name);
});
$('download').addEventListener('click', () => { if (selected) downloadItem(selected); });
$('home').addEventListener('click', () => navigate(driveHome));
document.querySelector('.brand').addEventListener('click', e => { e.preventDefault(); navigate(driveHome); });
document.querySelector('.all-apps').addEventListener('click', e => {
  if (busy) { e.preventDefault(); notify('Wait for the current operation to finish.'); }
});
$('refresh').addEventListener('click', () => { if (!busy) load(location.pathname); });
$('search').addEventListener('input', () => { selected = null; render(); });
$('sort').addEventListener('change', render);
for (const mode of ['list','grid']) $(mode + '-view').addEventListener('click', () => { view = mode; try { localStorage.setItem('lan-drive-view',mode); } catch (_) {} render(); });
window.addEventListener('popstate', () => load(location.pathname));
document.addEventListener('keydown', e => { if (e.key === '/' && !['INPUT','TEXTAREA'].includes(e.target.tagName) && !document.querySelector('dialog[open]')) { e.preventDefault(); $('search').focus(); } });
let dragging = 0;
window.addEventListener('dragenter', e => { if (Array.from(e.dataTransfer?.types || []).includes('Files')) { e.preventDefault(); dragging++; if (data?.canWrite && !busy) { $('drop-overlay').hidden = false; $('drop-folder').textContent = 'Into ' + data.name; } } });
window.addEventListener('dragover', e => { e.preventDefault(); });
window.addEventListener('dragleave', e => { e.preventDefault(); if (--dragging <= 0) { dragging = 0; $('drop-overlay').hidden = true; } });
window.addEventListener('drop', e => { e.preventDefault(); dragging = 0; $('drop-overlay').hidden = true; upload(e.dataTransfer.files); });
load(location.pathname);
