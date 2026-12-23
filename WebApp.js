// SMB Share Manager | WebApp.js
// Author: Najam Khalil
// Handle file browsing, media discovery, and playback.

'use strict';
const $ = id => document.getElementById(id);
const driveHome = '/Mydrive';
const photosApp = location.pathname.toLowerCase() === '/myphotos';
const tubeApp = location.pathname.toLowerCase() === '/mytube';
const musicApp = location.pathname.toLowerCase() === '/mymusic';
const paths = {
  add: 'M12 4v16M4 12h16',
  music: 'M9 17V5l12-3v12M9 9l12-3M9 17a3.5 3 0 1 1-7 0 3.5 3 0 1 1 7 0M21 14a3.5 3 0 1 1-7 0 3.5 3 0 1 1 7 0',
  shuffle: 'M3 6h3c5 0 7 12 12 12h3m-3-3 3 3-3 3M3 18h3q2 0 4-3m4-6q2-3 4-3h3m-3-3 3 3-3 3',
  heart: 'M12 21 3.5 12A5.6 5.6 0 0 1 12 5a5.6 5.6 0 0 1 8.5 7Z',
  previous: 'M6 5v14m12-14L8 12l10 7Z',
  next: 'M18 5v14M6 5l10 7-10 7Z',
  repeat: 'M3 11V9a4 4 0 0 1 4-4h13m-3-3 3 3-3 3M21 13v2a4 4 0 0 1-4 4H4m3 3-3-3 3-3',
  play: 'M8 5v14l12-7Z',
  photo: 'M3 4h18v16H3zM3 16l5-5 4 4 4-5 5 6M15 8h.01',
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
let data = null, loading = false, busy = false, requestId = 0, activeUpload = null, cancelUploads = false, toastTimer;
let selection = new Set(), anchor = null;
const rows = new Map();
const singleItem = () => selection.size === 1 ? selection.values().next().value : null;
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
  if (selection.size) return singleItem()?.directory ? singleItem() : null;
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
  const count = selection.size;
  $('selection-count').textContent = count + ' selected';
  $('clear-selection').hidden = !count;
  $('actions').classList.toggle('selecting', count > 0);
  $('new-folder').hidden = !!count || !data?.canWrite;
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
  $('rename').disabled = !writable || count !== 1;
  $('delete').disabled = !writable || !count;
  $('download').disabled = !count || busy || loading;
  $('download').title = $('download-label').textContent = singleItem()?.directory ? 'Download as ZIP' : 'Download';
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
function markRow(item, active) {
  const row = rows.get(item);
  row.classList.toggle('is-selected', active);
  row.querySelector('.filename').setAttribute('aria-pressed', active);
}
function setSelection(next, start) {
  anchor = start;
  if (selection.size === next.size && [...next].every(item => selection.has(item))) return;
  for (const item of selection) if (!next.has(item)) markRow(item, false);
  for (const item of next) if (!selection.has(item)) markRow(item, true);
  selection = next;
  controls();
}
function clearSelection() { setSelection(new Set(), null); }
function selectItem(item, event = {}) {
  const additive = event.ctrlKey || event.metaKey;
  const next = additive ? new Set(selection) : new Set();
  if (event.shiftKey && anchor) {
    const from = visibleEntries.indexOf(anchor), to = visibleEntries.indexOf(item);
    for (let i = Math.min(from, to); i <= Math.max(from, to); i++) next.add(visibleEntries[i]);
    setSelection(next, anchor);
  } else {
    if (next.has(item)) next.delete(item);
    else next.add(item);
    setSelection(next, item);
  }
}
const workspace = document.querySelector('.workspace');
const box = $('selection-box');
let marquee = null, dragFrame = 0, suppressClick = false;
function finishMarquee() {
  if (!marquee) return;
  const id = marquee.id;
  marquee = null;
  cancelAnimationFrame(dragFrame);
  dragFrame = 0;
  box.hidden = true;
  workspace.classList.remove('selecting-items');
  if (workspace.hasPointerCapture(id)) workspace.releasePointerCapture(id);
}
function cancelMarquee() {
  if (!marquee) return;
  setSelection(marquee.original, marquee.anchor);
  finishMarquee();
}
function drawMarquee() {
  dragFrame = 0;
  const drag = marquee;
  const origin = $('files').getBoundingClientRect();
  const x = drag.x + origin.left, y = drag.y + origin.top;
  const left = Math.min(x, drag.clientX), top = Math.min(y, drag.clientY);
  const right = Math.max(x, drag.clientX), bottom = Math.max(y, drag.clientY);
  Object.assign(box.style, {left:left+'px', top:top+'px', width:(right-left)+'px', height:(bottom-top)+'px'});
  const next = drag.additive ? new Set(drag.original) : new Set();
  let first = null;
  for (const rect of drag.bounds) {
    if (rect.right < left - origin.left || rect.left > right - origin.left ||
        rect.bottom < top - origin.top || rect.top > bottom - origin.top) continue;
    if (!first) first = rect.item;
    if (drag.toggle && next.has(rect.item)) next.delete(rect.item);
    else next.add(rect.item);
  }
  setSelection(next, first || (drag.additive ? drag.anchor : null));
  const dy = drag.clientY < 32 ? -16 : drag.clientY > innerHeight - 32 ? 16 : 0;
  if (dy && (dy < 0 ? scrollY > 0 : scrollY + innerHeight < document.documentElement.scrollHeight)) {
    window.scrollBy(0, dy);
    dragFrame = requestAnimationFrame(drawMarquee);
  }
}
workspace.addEventListener('pointerdown', e => {
  if (e.pointerType !== 'mouse' || e.button !== 0 || busy || loading || !rows.size ||
      e.target.closest('.row-more,.heading,.toolbar,.breadcrumbs,.notice,.loading')) return;
  const origin = $('files').getBoundingClientRect();
  marquee = {id:e.pointerId, x:e.clientX-origin.left, y:e.clientY-origin.top,
    original:selection, anchor, toggle:e.ctrlKey || e.metaKey, additive:e.ctrlKey || e.metaKey || e.shiftKey};
});
window.addEventListener('pointermove', e => {
  const drag = marquee;
  if (!drag || drag.id !== e.pointerId) return;
  if (!(e.buttons & 1)) return cancelMarquee();
  if (!drag.bounds) {
    const origin = $('files').getBoundingClientRect();
    if (Math.hypot(e.clientX-origin.left-drag.x, e.clientY-origin.top-drag.y) < 5) return;
    workspace.setPointerCapture(e.pointerId);
    suppressClick = true;
    workspace.classList.add('selecting-items');
    box.hidden = false;
    // Cache layout once relative to the file area so scrolling doesn't require a read per row.
    drag.bounds = [];
    for (const [item, row] of rows) {
      const r = row.getBoundingClientRect();
      drag.bounds.push({item, left:r.left-origin.left, right:r.right-origin.left,
        top:r.top-origin.top, bottom:r.bottom-origin.top});
    }
  }
  drag.clientX = e.clientX;
  drag.clientY = e.clientY;
  if (!dragFrame) dragFrame = requestAnimationFrame(drawMarquee);
});
window.addEventListener('pointerup', e => {
  if (!marquee || marquee.id !== e.pointerId) return;
  if (marquee.bounds) {
    cancelAnimationFrame(dragFrame);
    marquee.clientX = e.clientX;
    marquee.clientY = e.clientY;
    drawMarquee();
  }
  finishMarquee();
});
window.addEventListener('pointercancel', cancelMarquee);
window.addEventListener('blur', cancelMarquee);
window.addEventListener('resize', cancelMarquee);
// Ignore the native click generated on mouse-up after a drag.
document.addEventListener('pointerdown', () => { suppressClick = false; }, true);
workspace.addEventListener('click', e => {
  if (suppressClick && e.detail) { e.preventDefault(); e.stopPropagation(); }
}, true);
function showMenu(item, trigger, pointer) {
  if (busy || loading) return;
  if (!selection.has(item)) selectItem(item);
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
  if (selection.size === 1 && (item.directory || previewKind(item))) {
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
$('clear-selection').addEventListener('click', clearSelection);
$('drop-zone').addEventListener('click', e => {
  if (!e.target.closest('.file-row,button,select,.toolbar')) clearSelection();
});
document.addEventListener('keydown', e => {
  if (photosApp || tubeApp || musicApp) return;
  if (e.defaultPrevented || e.altKey || e.target.closest('input,textarea,select,dialog') || document.querySelector('dialog[open]')) return;
  if (e.ctrlKey || e.metaKey) {
    if (e.key.toLowerCase() === 'a' && visibleEntries.length && !busy && !loading && !marquee) {
      e.preventDefault();
      setSelection(new Set(visibleEntries), visibleEntries[0]);
    }
    return;
  }
  if (e.key === 'Escape') {
    if (marquee) cancelMarquee();
    else clearSelection();
  }
  if (!selection.size || marquee) return;
  if (e.key === 'F2' || e.key === 'Delete') {
    e.preventDefault();
    closeMenu(true);
    $(e.key === 'F2' ? 'rename' : 'delete').click();
  }
});
function render() {
  if (!data) return;
  cancelMarquee();
  rows.clear();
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
    rows.set(item, row);
    row.classList.toggle('is-selected', selection.has(item));
    const filename = text('button', '', 'filename');
    filename.setAttribute('aria-pressed', selection.has(item));
    const category = item.directory ? 'folder' : /\.(png|jpg|jpeg|gif|webp|svg|heic)$/i.test(item.name) ? 'image' : ['video','audio'].includes(previewKind(item)) ? previewKind(item) : /\.(txt|pdf|docx?|xlsx?|pptx?|csv|md)$/i.test(item.name) ? 'document' : '';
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
      else showMenu(item, more);
    });
    row.append(filename, text('span', date, 'modified'), text('span', item.directory ? 'Folder' : size(item.size), 'size'), more);
    row.addEventListener('click', e => selectItem(item, e));
    row.addEventListener('dblclick', e => { if (!more.contains(e.target) && !e.ctrlKey && !e.metaKey && !e.shiftKey) openItem(item); });
    row.addEventListener('contextmenu', e => {
      e.preventDefault();
      showMenu(item, more, e);
    });
    row.addEventListener('keydown', e => {
      if (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) {
        e.preventDefault();
        showMenu(item, more);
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
const driveMeter = ScanProgress.meter($('drive-scan'), 'Folder loading');
async function load(path, reopen = null) {
  driveMeter.pending();
  const previousUser = data?.user;
  if ($('recents').open) $('recents').close();
  $('recent-list').replaceChildren();
  if ($('preview').open) $('preview').close();
  cancelMarquee();
  clearSelection();
  rows.clear();
  visibleEntries = [];
  const id = ++requestId; loading = true; data = null; controls();
  favourites = []; favouritesUser = null; $('favourites-list').replaceChildren();
  $('loading').hidden = false; $('files').replaceChildren(); $('empty').hidden = true; $('notice').hidden = true;
  try {
    const response = await fetch(path + '?list=1', {credentials:'same-origin', cache:'no-store'});
    const result = await response.json(); if (!response.ok) throw new Error(result.error || 'Could not open folder.');
    if (id !== requestId) return;
    data = result; $('title').textContent = data.name; document.title = data.name + ' · MyDrive';
    driveMeter.drive(data);
    loadFavourites(data.user);
    if (!reopen && data.share) remember({name:data.name, url:data.path, directory:true}, data.user);
    $('user').textContent = data.user; $('avatar').textContent = data.user.split('\\').pop().charAt(0).toUpperCase(); $('avatar').title = data.user;
    breadcrumbs(); $('notice').hidden = !data.truncated; $('notice').textContent = 'Showing the first 5,000 items in this folder.';
  } catch (error) {
    if (id !== requestId) return;
    driveMeter.error();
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
  docx:'office', pptx:'office', xlsx:'office',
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
  if (kind === 'video' || kind === 'audio') { await playMedia(item, controller.signal, kind); return; }
  try {
    const limit = (kind === 'text' ? 2 : kind === 'office' ? 25 : 100) * 1024 ** 2;
    if (item.size > limit) throw new Error('This file is too large to preview. Use Download.');
    const response = await fetch(item.url + '?preview=1', {credentials:'same-origin',cache:'no-store',signal:controller.signal});
    if (!response.ok) throw new Error(response.status === 403 ? 'You no longer have permission to view this file.' : response.status === 413 ? 'This file is too large to preview. Use Download.' : 'Preview unavailable. The file may have moved or been deleted.');
    const blob = await response.blob();
    if (id !== previewRequest) return;
    if (blob.size > limit) throw new Error('This file is too large to preview. Use Download.');
    if (kind === 'office') {
      const {openOffice} = await import('/?asset=OfficePreview.mjs');
      const viewer = await openOffice(blob, extensionOf(item.name), controller.signal);
      if (id !== previewRequest) return;
      content.append(viewer);
      content.scrollTop = 0;
    } else if (mime === 'text/plain') {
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
async function playMedia(item, signal, kind, player = 'preview') {
  const status = $(player + '-status'), content = $(player + '-content');
  const video = document.createElement(kind);
  video.addEventListener('loadedmetadata', () => {
    if (!signal.aborted) remember(item, data?.user);
  }, {once:true});
  video.controls = true; video.playsInline = true; video.preload = 'metadata';
  video.setAttribute('aria-label', item.name);
  const fail = message => {
    if (signal.aborted) return;
    status.hidden = false; status.textContent = message; content.hidden = true;
  };
  const convert = async () => {
    status.hidden = false; status.textContent = 'Preparing ' + kind + '…'; content.hidden = true;
    while (!signal.aborted) {
      let state;
      try {
        const response = await fetch(item.url + '?media=status', {credentials:'same-origin',cache:'no-store',signal});
        if (!response.ok) throw new Error('This media file is no longer available.');
        state = await response.json();
      } catch (error) { if (!signal.aborted && error.name !== 'AbortError') fail(error.message); return; }
      if (signal.aborted) return;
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
    if (signal.aborted) return;
    if (video.dataset.converted === '1') { fail('This media file cannot be played in this browser. Use Download.'); return; }
    video.dataset.converted = '1';
    convert();
  });
  content.append(video);
  if ((kind === 'audio' ? NATIVE_AUDIO : NATIVE_VIDEO).has(extensionOf(item.name))) {
    video.src = item.url + '?media=1'; content.hidden = false; status.hidden = true;
    if (player !== 'preview') video.play().catch(() => {});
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
$('preview').addEventListener('keydown', e => {
  if (e.defaultPrevented || e.target.closest('select')) return;
  if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); stepPreview(e.key === 'ArrowLeft' ? -1 : 1); }
});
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
async function mutate(action, names, to) {
  const folder = data;
  const targets = Array.isArray(names) ? names : [names];
  let completed = 0;
  busy = true; controls();
  try {
    for (const name of targets) {
      if (folder !== data) throw new Error('Folder changed.');
      const query = new URLSearchParams({action, name}); if (to != null) query.set('to',to);
      const response = await fetch(folder.path + '?' + query, {method:'POST', credentials:'same-origin', headers:{'X-SMB-CSRF':folder.csrf}});
      const result = await response.json(); if (!response.ok) throw new Error(result.error || 'Operation failed.');
      completed++;
    }
    notify(completed > 1 ? completed + ' items deleted.' : action === 'delete' ? 'Item deleted.' : action === 'rename' ? 'Item renamed.' : 'Folder created.');
  } catch (error) {
    notify(targets.length > 1 ? 'Deleted ' + completed + ' of ' + targets.length + '. Stopped at ' + targets[completed] + ': ' + error.message : error.message);
  } finally {
    if (completed && folder === data) await load(folder.path);
    busy = false; controls();
  }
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
$('rename').addEventListener('click', async () => { const item = singleItem(); if (!item) return; const name = await ask('Rename item','Choose a new name. Existing items will not be overwritten.',item.name,'Rename'); if (singleItem() === item && name !== null && name !== item.name) mutate('rename',item.name,name); });
$('delete').addEventListener('click', async () => {
  if (!selection.size || !data?.canWrite) return;
  const folder = data, names = [...selection].map(item => item.name);
  const title = names.length === 1 ? names[0] : names.length + ' items';
  const summary = names.length === 1 ? '' : names.slice(0, 4).join(', ') + (names.length > 4 ? ' and ' + (names.length - 4) + ' more' : '') + '. ';
  const yes = await ask('Delete ' + title + '?', summary + 'Deletion is permanent. There is no web recycle bin. Folders must be empty.',null,'Delete',true);
  if (yes && folder === data) mutate('delete',names);
});
$('download').addEventListener('click', () => {
  if (selection.size > 1) notify('Allow multiple downloads in your browser to save all selected items.');
  for (const item of selection) downloadItem(item);
});
document.addEventListener('keydown', e => { if (e.key === '/' && !['INPUT','TEXTAREA'].includes(e.target.tagName) && !document.querySelector('dialog[open]')) { e.preventDefault(); $('search').focus(); } });

function startDrive() {
  $('home').addEventListener('click', () => navigate(driveHome));
  document.querySelector('.brand').addEventListener('click', e => { e.preventDefault(); navigate(driveHome); });
  document.querySelector('.all-apps').addEventListener('click', e => {
    if (busy) { e.preventDefault(); notify('Wait for the current operation to finish.'); }
  });
  $('refresh').addEventListener('click', () => { if (!busy) load(location.pathname); });
  $('search').addEventListener('input', () => { cancelMarquee(); clearSelection(); render(); });
  $('sort').addEventListener('change', render);
  for (const mode of ['list','grid']) $(mode + '-view').addEventListener('click', () => { view = mode; try { localStorage.setItem('lan-drive-view',mode); } catch (_) {} render(); });
  window.addEventListener('popstate', () => load(location.pathname));
  let dragging = 0;
  window.addEventListener('dragenter', e => { if (Array.from(e.dataTransfer?.types || []).includes('Files')) { e.preventDefault(); dragging++; if (data?.canWrite && !busy) { $('drop-overlay').hidden = false; $('drop-folder').textContent = 'Into ' + data.name; } } });
  window.addEventListener('dragover', e => { e.preventDefault(); });
  window.addEventListener('dragleave', e => { e.preventDefault(); if (--dragging <= 0) { dragging = 0; $('drop-overlay').hidden = true; } });
  window.addEventListener('drop', e => { e.preventDefault(); dragging = 0; $('drop-overlay').hidden = true; upload(e.dataTransfer.files); });
  load(location.pathname);
}

// The queue is a snapshot of the chosen songs. Searching and browsing other
// folders leaves it intact. A rescan removes unavailable tracks from the queue.
function setupMusic(renderLibrary, folder, timeline) {
  const panel = $('music-player'), content = $('music-content'), dialog = $('music-queue');
  const rows = new Map(), liked = new Set();
  let likedKey, likedOnly = false, tracks = [], queue = [], position = -1, controller, repeat = 0;
  const current = () => queue[position];
  const title = item => item.name.replace(/\.[^.]+$/, '');
  const parent = item => item.url.slice(0, item.url.lastIndexOf('/') + 1);
  const modes = ['Off','All','One'];
  $('music-home').hidden = $('music-liked').hidden = false;
  timeline.className = 'track-list';

  function action(label, symbol, run) {
    const button = text('button','');
    button.title = label;
    button.setAttribute('aria-label',label);
    button.append(icon(symbol));
    button.onclick = run;
    return button;
  }
  function artwork(item) {
    const badge = text('span','','track-art');
    let hue = 0;
    for (const char of item.folder) hue = (hue * 31 + char.charCodeAt(0)) % 360;
    badge.style.setProperty('--hue', hue);
    badge.append(icon('music'));
    return badge;
  }
  function details(item) {
    const info = text('span','','track-info');
    info.append(text('strong',title(item)),text('span',item.folder));
    return info;
  }
  function showQueue() {
    const fragment = document.createDocumentFragment();
    queue.forEach((item, i) => {
      const row = text('div','','queue-row');
      const pick = text('button','','track-pick');
      pick.append(text('span',i + 1), details(item));
      pick.onclick = () => { dialog.close(); play(i); };
      row.append(pick);
      if (i === position) row.classList.add('current');
      else row.append(action('Remove ' + item.name,'close',() => {
        queue.splice(i,1);
        if (i < position) position--;
        updatePlayer();
      }));
      fragment.append(row);
    });
    $('queued-tracks').replaceChildren(fragment);
  }
  function updatePlayer() {
    const item = current();
    for (const [url,row] of rows) row.classList.toggle('current', url === item?.url);
    panel.hidden = !item;
    document.body.classList.toggle('has-track', !!item);
    document.title = item ? title(item) + ' · MyMusic' : 'MyMusic · SMB Share Manager';
    if (!item) { dialog.close(); return; }
    $('music-title').textContent = title(item);
    $('music-source').textContent = item.folder;
    $('music-prev').disabled = position === 0 && repeat !== 1;
    $('music-next').disabled = position === queue.length - 1 && repeat !== 1;
    if (dialog.open) showQueue();
  }
  function release() {
    controller?.abort();
    const audio = content.querySelector('audio');
    if (audio) {
      audio.onended = null;
      audio.pause();
      audio.removeAttribute('src');
      audio.load();
    }
    content.replaceChildren();
  }
  function stop() {
    release();
    queue = [];
    position = -1;
    updatePlayer();
  }
  function play(i) {
    if (i < 0 || i >= queue.length) return;
    release();
    position = i;
    updatePlayer();
    controller = new AbortController();
    playMedia(current(),controller.signal,'audio','music');
    const audio = content.querySelector('audio');
    audio.loop = repeat === 2;
    audio.onended = () => step(1);
  }
  function step(delta) {
    let next = position + delta;
    if (repeat === 1) next = (next + queue.length) % queue.length;
    play(next);
  }
  function start(index, shuffle = false) {
    queue = tracks.slice();
    if (shuffle) {
      for (let i = queue.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1));
        [queue[i],queue[j]] = [queue[j],queue[i]];
      }
    }
    play(index);
  }
  $('play-all').onclick = () => start(0);
  $('mix-all').onclick = () => start(0,true);
  $('music-prev').onclick = () => step(-1);
  $('music-next').onclick = () => step(1);
  $('music-stop').onclick = stop;
  $('music-repeat').onclick = () => {
    repeat = (repeat + 1) % modes.length;
    $('music-repeat').setAttribute('aria-pressed',repeat !== 0);
    $('music-repeat').setAttribute('aria-label','Repeat ' + modes[repeat]);
    $('repeat-mode').textContent = modes[repeat];
    content.querySelector('audio').loop = repeat === 2;
    updatePlayer();
  };
  $('show-queue').onclick = () => {
    showQueue();
    dialog.showModal();
    dialog.querySelector('.current')?.scrollIntoView({block:'center'});
  };
  $('queue-close').onclick = () => dialog.close();
  $('music-liked').onclick = () => {
    likedOnly = !likedOnly;
    $('music-liked').setAttribute('aria-pressed',likedOnly);
    renderLibrary();
  };

  function trackRow(item,i) {
    const row = text('div','','track-row');
    rows.set(item.url,row);
    const pick = text('button','','track-pick');
    pick.title = item.folder + ' / ' + item.name;
    pick.setAttribute('aria-label','Play ' + item.name);
    pick.append(artwork(item),details(item));
    pick.onclick = () => start(i);
    const heart = action('Like ' + item.name,'heart',() => {
      if (liked.has(item.url)) liked.delete(item.url);
      else liked.add(item.url);
      try { localStorage.setItem(likedKey, JSON.stringify([...liked])); }
      catch { notify('Liked songs could not be saved in this browser.'); }
      heart.setAttribute('aria-pressed',liked.has(item.url));
      if (likedOnly) renderLibrary();
    });
    heart.setAttribute('aria-pressed',liked.has(item.url));
    const add = action('Add to queue: ' + item.name,'add',() => {
      if (!current()) { queue = [item]; play(0); }
      else { queue.push(item); updatePlayer(); notify('Added to queue'); }
    });
    const download = action('Download ' + item.name,'download',() => downloadItem(item));
    row.append(pick,text('span',extensionOf(item.name).toUpperCase(),'track-type'),heart,add,download);
    return row;
  }
  function render(library, visible) {
    tracks = visible;
    rows.clear();
    const groups = new Map();
    for (const item of library) {
      const url = parent(item);
      if (!groups.has(url)) groups.set(url, {item, count:0});
      groups.get(url).count++;
    }
    $('music-summary').textContent = library.length + (library.length === 1 ? ' song' : ' songs') + ' · ' +
      groups.size + (groups.size === 1 ? ' folder' : ' folders');
    const folders = document.createDocumentFragment();
    for (const [url,{item,count}] of groups) {
      const button = text('button','','music-folder');
      button.title = item.folder;
      button.setAttribute('aria-pressed',folder.value === url);
      button.append(artwork(item),text('strong',item.folder.split(' / ').pop()),text('span',count + (count === 1 ? ' song' : ' songs')));
      button.onclick = () => { folder.value = folder.value === url ? '' : url; renderLibrary(); };
      folders.append(button);
    }
    $('music-folders').replaceChildren(folders);
    $('play-all').disabled = $('mix-all').disabled = !tracks.length;
    const fragment = document.createDocumentFragment();
    tracks.forEach((item,i) => fragment.append(trackRow(item,i)));
    timeline.replaceChildren(fragment);
    updatePlayer();
  }
  return {
    render,
    matches: item => !likedOnly || liked.has(item.url),
    empty: library => !library.length ? 'No audio files found in your shared folders.' :
      likedOnly ? 'No matching liked songs. Use the heart beside a song to save it.' : 'No songs match these filters.',
    loadUser(user) {
      stop();
      liked.clear();
      likedKey = 'lan-music-liked:' + user.toLowerCase();
      try {
        const saved = JSON.parse(localStorage.getItem(likedKey) || '[]');
        if (Array.isArray(saved)) for (const url of saved) if (typeof url === 'string') liked.add(url);
      } catch { /* Likes remain available in memory. */ }
    },
    sync(library) {
      if (!current()) return;
      const byUrl = new Map(library.map(item => [item.url,item]));
      const fresh = byUrl.get(current().url);
      if (!fresh || fresh.modified !== current().modified || fresh.size !== current().size) { stop(); return; }
      const before = queue.slice(0,position).filter(item => byUrl.has(item.url)).length;
      queue = queue.map(item => byUrl.get(item.url)).filter(Boolean);
      position = before;
      updatePlayer();
    }
  };
}

function startMediaLibrary() {
  const app = musicApp ? 'MyMusic' : tubeApp ? 'MyTube' : 'MyPhotos';
  document.body.classList.add(musicApp ? 'music-app' : tubeApp ? 'tube-app' : 'photos-app');
  document.title = app + ' · SMB Share Manager';
  document.querySelector('.sidebar').hidden = $('drop-zone').hidden = true;
  $('photos').hidden = false;
  const brand = document.querySelector('.brand');
  brand.href = '/' + app;
  brand.setAttribute('aria-label', app + ' home');
  brand.lastElementChild.textContent = app;
  brand.firstElementChild.replaceChildren(icon(musicApp ? 'music' : tubeApp ? 'play' : 'photo'));
  const search = $('search'), folder = $('photo-folder'), kind = $('photo-kind');
  search.placeholder = musicApp ? 'Search songs and folders' : tubeApp ? 'Search videos and folders' : 'Search files and folders';
  search.setAttribute('aria-label', search.placeholder);
  const timeline = $('timeline'), status = $('photo-status');
  const dateLabel = new Intl.DateTimeFormat(undefined, {dateStyle:'full'});
  const library = [];
  let scan, scanning, skipped, truncated, loadingIndex, indexedCount;
  const sort = $('tube-sort'), heading = document.querySelector('.photo-tools h1');
  const music = musicApp ? setupMusic(renderLibrary, folder, timeline) : null;
  if (musicApp) {
    heading.textContent = 'Songs';
    kind.hidden = true;
    sort.hidden = false;
    sort.setAttribute('aria-label', 'Sort songs');
    sort.onchange = renderLibrary;
  }
  let playing = null, playback = null;
  const channels = new Map();
  let expanded = false;
  function groupChannels() {
    channels.clear();
    for (const item of library) {
      if (!channels.has(item.folderUrl)) {
        const parts = item.folder.split(' / ');
        channels.set(item.folderUrl, {url:item.folderUrl, name:parts.pop(), parent:parts.join(' / '), count:0});
      }
      channels.get(item.folderUrl).count++;
    }
    for (const [url, channel] of channels) if (channel.count < 2) channels.delete(url);
    if (!scanning && history.state?.channel && !channels.has(history.state.channel)) {
      history.replaceState({video:history.state.video}, '', location.pathname);
    }
  }
  function openChannel(channel) {
    history.pushState(channel ? {channel:channel.url} : null, '', location.pathname);
    search.value = folder.value = '';
    savedOnly = false;
    $('tube-saved').setAttribute('aria-pressed', 'false');
    if (playing) watch(null);
    else renderLibrary();
    window.scrollTo(0,0);
    (channel ? $('channel-toggle') : $('channel-list').querySelector('button'))?.focus({preventScroll:true});
  }
  function channelBadge(channel) {
    const initials = channel.name.split(/\s+/).slice(0,2).map(word => Array.from(word)[0]).join('');
    const badge = text('span', initials.toUpperCase(), 'channel-avatar');
    badge.setAttribute('aria-hidden', 'true');
    let hash = 0;
    for (const letter of channel.url) hash = (hash * 31 + letter.charCodeAt(0)) % 6;
    badge.dataset.tint = hash;
    return badge;
  }
  function renderChannels(active) {
    const section = $('tube-channels'), toggle = $('channel-toggle');
    const source = playing && channels.get(playing.folderUrl);
    $('watch-channel').hidden = !source;
    if (source) {
      $('watch-channel').replaceChildren(channelBadge(source), text('span',source.name));
      $('watch-channel').title = 'View channel · ' + playing.folder;
      $('watch-channel').onclick = () => openChannel(source);
    }
    $('back-videos').textContent = active ? '← Back to channel' : '← All videos';
    folder.hidden = !!active;
    if (!playing) document.title = active ? active.name + ' · MyTube' : 'MyTube · SMB Share Manager';
    section.hidden = !!playing || (!active && savedOnly);
    if (section.hidden) return;
    const matches = new Set(visibleEntries.map(item => item.folderUrl));
    const list = active ? [active] : [...channels.values()].filter(channel => matches.has(channel.url));
    section.hidden = !list.length;
    if (!list.length) return;
    $('channels-heading').textContent = active ? 'Channel' : 'Channels (' + list.length + ')';
    toggle.hidden = !active && list.length <= 4;
    toggle.textContent = active ? '← All videos' : expanded ? 'Show fewer' : 'Show all';
    toggle.setAttribute('aria-expanded', String(!active && expanded));
    toggle.onclick = () => {
      if (active) openChannel(null);
      else { expanded = !expanded; renderChannels(null); }
    };
    const fragment = document.createDocumentFragment();
    for (const channel of expanded ? list : list.slice(0,4)) {
      const card = text(active ? 'div' : 'button', '', 'channel-card');
      const info = text('span', '', 'channel-info');
      info.append(text('strong',channel.name),text('span',channel.count + ' videos'));
      if (channel.parent) info.append(text('small',channel.parent));
      card.title = [channel.parent,channel.name].filter(Boolean).join(' / ');
      card.append(channelBadge(channel),info);
      if (!active) card.onclick = () => openChannel(channel);
      fragment.append(card);
    }
    $('channel-list').replaceChildren(fragment);
  }
  const watched = new Set();
  let saved = new Set(), positions = new Map(), savedOnly = false;
  const storageKey = () => 'lan-tube:' + data.user.toLowerCase();
  function loadVideoState() {
    saved = new Set();
    positions = new Map();
    try {
      const state = JSON.parse(localStorage.getItem(storageKey()) || '{}');
      saved = new Set(state.saved);
      positions = new Map(state.positions);
    } catch (_) { /* Browsing still works without local storage. */ }
  }
  function saveVideoState() {
    try {
      localStorage.setItem(storageKey(), JSON.stringify({saved:[...saved], positions:[...positions]}));
    } catch (_) { notify('Could not save video preferences in this browser.'); }
  }
  function updateSaveButton() {
    const active = saved.has(playing.url);
    $('watch-save').setAttribute('aria-pressed', active);
    $('watch-save').textContent = active ? '✓ Saved' : '+ Watch later';
  }
  function trackProgress(video, item, signal) {
    const key = item.url + '|' + item.modified;
    video.addEventListener('loadedmetadata', () => {
      const time = positions.get(key);
      if (!signal.aborted && time > 0 && time < video.duration - 5) video.currentTime = time;
    }, {signal});
    function checkpoint() {
      if (!Number.isFinite(video.duration) || !video.readyState) return;
      const time = Math.floor(video.currentTime);
      positions.delete(key);
      if (!video.ended && time >= 5 && time < video.duration - 5) positions.set(key, time);
      if (positions.size > 100) positions.delete(positions.keys().next().value);
      saveVideoState();
    }
    video.addEventListener('pause', checkpoint, {signal});
    window.addEventListener('pagehide', checkpoint, {signal});
    signal.addEventListener('abort', checkpoint, {once:true});
  }
  if (tubeApp) {
    heading.textContent = 'Videos';
    kind.hidden = true;
    sort.hidden = false;
    sort.onchange = renderLibrary;
    $('tube-saved').hidden = false;
    $('tube-saved').onclick = () => {
      savedOnly = !savedOnly;
      $('tube-saved').setAttribute('aria-pressed', savedOnly);
      renderLibrary();
    };
    $('watch-save').onclick = () => {
      if (saved.has(playing.url)) saved.delete(playing.url);
      else saved.add(playing.url);
      saveVideoState();
      updateSaveButton();
      renderLibrary();
    };
    timeline.className = 'video-feed';
    $('back-videos').onclick = () => {
      history.replaceState({channel:history.state?.channel}, '', location.pathname);
      watch(null);
    };
    window.addEventListener('popstate', () => {
      if (!playing && !history.state?.video) renderLibrary();
      else watchFromHistory();
    });
  }

  function watchFromHistory() {
    const item = library.find(entry => entry.url === history.state?.video);
    if (item || !scanning) watch(item || null);
  }

  function selectVideo(item) {
    history.pushState({video:item.url, channel:history.state?.channel}, '', location.pathname);
    watch(item);
  }

  function watch(item) {
    if (playing === item) return;
    playback?.abort();
    const content = $('watch-content');
    const previous = content.querySelector('video');
    if (previous) {
      previous.pause();
      previous.removeAttribute('src');
      previous.load();
    }
    content.replaceChildren();
    playing = item;
    if (item) watched.add(item.url);
    else watched.clear();
    $('photos').classList.toggle('watching', !!item);
    $('watch').hidden = $('autoplay-label').hidden = !item;
    $('tube-saved').hidden = !!item;
    heading.textContent = item ? 'Up next' : 'Videos';
    document.title = item ? item.name + ' · MyTube' : 'MyTube · SMB Share Manager';
    if (item) {
      updateSaveButton();
      $('watch-title').textContent = item.name;
      $('watch-details').textContent = item.folder + ' · ' + dateLabel.format(item.date) + ' · ' + size(item.size);
      $('watch-download').href = item.url;
      $('watch-download').download = item.name;
      playback = new AbortController();
      playMedia(item, playback.signal, 'video', 'watch');
      const video = content.querySelector('video');
      trackProgress(video, item, playback.signal);
      video.onended = () => {
        if ($('autoplay').checked && playing === item && visibleEntries.length) selectVideo(visibleEntries[0]);
      };
    }
    renderLibrary();
    window.scrollTo(0, 0);
  }

  // Keep thumbnail work bounded, leaving connections available for playback.
  const pending = new Set(), loaded = new Map();
  let active = 0;
  function unload(frame) {
    pending.delete(frame);
    const task = loaded.get(frame);
    if (!task) return;
    task.abort();
    if (task.url) URL.revokeObjectURL(task.url);
    const media = frame.querySelector('img,video');
    if (media?.tagName === 'VIDEO') {
      media.removeAttribute('src');
      media.load();
    }
    media?.remove();
    loaded.delete(frame);
  }
  function duration(frame, value) {
    if (!tubeApp || !Number.isFinite(value) || value <= 0) return;
    const seconds = Math.floor(value);
    const parts = [Math.floor(seconds / 60) % 60, seconds % 60].map(n => String(n).padStart(2,'0'));
    if (seconds >= 3600) parts.unshift(Math.floor(seconds / 3600));
    frame.querySelector('.play-badge').textContent = parts.join(':');
  }
  async function loadThumbnail(frame) {
    const task = new AbortController();
    loaded.set(frame, task);
    const {signal} = task, {url} = frame.dataset;
    let media = new Image();
    media.alt = '';
    if (frame.dataset.video) {
      try {
        const response = await fetch(url + '?media=thumbnail', {signal, cache:'no-store'});
        if (signal.aborted) return;
        if (response.ok && response.headers.get('Content-Type')?.startsWith('image/')) {
          const image = await response.blob();
          if (signal.aborted) return;
          duration(frame, Number(response.headers.get('X-Duration')));
          media.src = task.url = URL.createObjectURL(image);
        } else if (response.status === 415) {
          const converted = response.headers.get('X-Thumbnail-Source') === 'converted';
          if (!converted && !NATIVE_VIDEO.has(extensionOf(url))) return;
          media = document.createElement('video');
          media.muted = media.playsInline = true;
          media.preload = 'metadata';
          media.onloadedmetadata = () => duration(frame, media.duration);
          media.src = url + (converted ? '?media=converted' : '?media=1') + '#t=0.1';
        } else return;
      } catch { return; }
    } else media.src = url + '?preview=1';
    media.onerror = () => media.remove();
    frame.insertBefore(media, frame.querySelector('.play-badge'));
  }
  function drain() {
    while (active < 2 && pending.size) {
      const frame = pending.values().next().value;
      pending.delete(frame);
      if (!frame.isConnected || loaded.has(frame)) continue;
      active++;
      loadThumbnail(frame).finally(() => { active--; drain(); });
    }
  }
  const observer = new IntersectionObserver(entries => {
    for (const {target, isIntersecting} of entries) {
      if (isIntersecting) pending.add(target);
      else unload(target);
    }
    drain();
  }, {rootMargin:'350px'});

  function thumbnail(item) {
    const video = previewKind(item) === 'video';
    const frame = text('span', '', 'media-frame');
    frame.append(icon(video ? 'play' : 'photo'));
    frame.dataset.url = item.url;
    if (video) {
      frame.dataset.video = '1';
      frame.append(text('span', tubeApp ? extensionOf(item.name).toUpperCase() : '▶', 'play-badge'));
    }
    observer.observe(frame);
    return frame;
  }

  function tile(item) {
    const button = text('button', '', tubeApp ? 'video-card' : 'photo-tile');
    button.title = item.folder + ' / ' + item.name;
    button.setAttribute('aria-label', button.title);
    button.append(thumbnail(item));
    if (tubeApp) {
      const info = text('span', '', 'video-info');
      info.append(text('strong', item.name), text('span', item.folder),
        text('span', item.date.toLocaleDateString() + ' · ' + size(item.size)));
      button.append(info);
      button.onclick = () => selectVideo(item);
    } else {
      button.append(text('span', item.name, 'photo-caption'));
      button.onclick = () => openItem(item);
    }
    return button;
  }

  const rendered = new Map(), dayGrids = new Map();
  function renderLibrary(statusOnly = false, extend = false) {
    const query = search.value.trim().toLowerCase();
    const channel = tubeApp && channels.get(history.state?.channel);
    visibleEntries = library.filter(item =>
      (channel ? item.folderUrl === channel.url : item.url.startsWith(folder.value)) &&
      (!kind.value || previewKind(item) === kind.value) &&
      (item.folder + '/' + item.name).toLowerCase().includes(query));
    if (tubeApp || musicApp) {
      if (musicApp) visibleEntries = visibleEntries.filter(music.matches);
      if (savedOnly) visibleEntries = visibleEntries.filter(item => saved.has(item.url));
      if (sort.value === 'old') visibleEntries.reverse();
      if (sort.value === 'name') visibleEntries.sort((a,b) => a.name.localeCompare(b.name, undefined, {numeric:true}));
      if (playing) visibleEntries = visibleEntries.filter(item => !watched.has(item.url));
    }
    const count = visibleEntries.length;
    const empty = musicApp ? music.empty(library) : playing ? 'No more videos in this queue.' : savedOnly ? 'No saved videos match. Turn off Watch later to browse all videos.' : library.length ? 'No matches. Try another folder or search.' :
      tubeApp ? 'No videos found.' : 'No photos or videos found.';
    const progress = loadingIndex && indexedCount > library.length ?
      library.length.toLocaleString() + ' of ' + indexedCount.toLocaleString() + ' loaded · ' :
      loadingIndex ? 'Loading indexed media… ' : 'Scanning shared folders… ';
    status.textContent = (scanning ? progress : '') +
      (count ? count + (musicApp ? (count === 1 ? ' song' : ' songs') : tubeApp ? (count === 1 ? ' video' : ' videos') :
        (count === 1 ? ' item' : ' items') + ' · Newest modified first') : scanning ? '' : empty) +
      (skipped ? ' Some folders could not be read.' : '') +
      (truncated ? ' Some folders exceeded the 5,000-entry limit.' : '');
    if (statusOnly === true) return;
    if (tubeApp) renderChannels(channel);
    if (musicApp) { music.render(library, visibleEntries); return; }
    // A later batch may sort ahead of results already on screen. Insert just
    // the new tiles so loaded thumbnails and active requests survive.
    if (extend) {
      const visible = new Set(visibleEntries);
      for (const item of rendered.keys()) if (!visible.has(item)) { extend = false; break; }
    }
    if (!extend) {
      observer.disconnect();
      pending.clear();
      loaded.forEach((_, frame) => unload(frame));
      rendered.clear();
      dayGrids.clear();
      timeline.replaceChildren();
    }
    let section = timeline.firstChild, grid = timeline, cursor = section;
    for (const item of visibleEntries) {
      if (!tubeApp) {
        const day = dateLabel.format(item.date);
        if (!dayGrids.has(day)) {
          const group = text('div', '', 'photo-grid');
          timeline.insertBefore(text('h2', day), section);
          timeline.insertBefore(group, section);
          dayGrids.set(day, group);
        }
        if (grid !== dayGrids.get(day)) {
          grid = dayGrids.get(day);
          section = grid.nextSibling;
          cursor = grid.firstChild;
        }
      }
      const existing = rendered.get(item);
      if (existing) cursor = existing.nextSibling;
      else {
        const button = tile(item);
        rendered.set(item, button);
        grid.insertBefore(button, cursor);
      }
    }
  }

  const meter = ScanProgress.meter($('library-scan'), 'Library scan');
  const unit = musicApp ? 'track' : tubeApp ? 'video' : 'item';
  let snapshots = new Map(), revision, lastCheck = 0, lastFullCheck = 0;
  async function refresh(force = false) {
    scan?.abort();
    scan = new AbortController();
    const {signal} = scan;
    lastCheck = Date.now();
    const next = new Map(), items = [], folders = new Map();
    const newest = (a,b) => b.date - a.date || a.url.localeCompare(b.url);
    if (force) meter.pending();
    async function list(url, previous) {
      const headers = {'X-Library':force ? 'refresh' : previous?.version || 'read'};
      if (!force && url === '/') headers['X-Library-Feed'] = '1';
      if (musicApp) headers['X-Library-Type'] = 'audio';
      const response = await fetch(url + '?list=1', {cache:'no-store', signal, headers});
      if (response.status === 204 && previous) return {...previous, reused:true};
      if (!response.ok) throw new Error('Folder unavailable');
      return response.json();
    }
    let root;
    try {
      root = await list('/');
    } catch {
      if (!signal.aborted) {
        meter.error();
        status.textContent = 'Could not check shared folders. Retrying shortly.';
        scanning = false;
        revision = null;
      }
      return;
    }
    if (signal.aborted) return;
    // Background indexing can add media without a filesystem change.
    const stamp = JSON.stringify([root.user, root.entries.map(e =>
      [e.url,e.revision,tubeApp ? e.scan?.videos : e.scan?.files])]);
    const tracked = root.entries.every(entry => entry.revision);
    // A single authenticated request normally suffices. Revalidate occasionally
    // even if a filesystem notification was lost or the volume lacks watchers.
    if (!force && revision === stamp && Date.now() - lastFullCheck < (tracked && !skipped ? 600000 : 60000)) {
      if (root.entries.length && root.entries.every(e => e.feed)) {
        const progress = ScanProgress.indexed(root.entries);
        meter.update(progress, tubeApp ? progress.videos : progress.files, unit);
      }
      return;
    }
    const sameUser = data?.user === root.user;
    if (!sameUser) {
      snapshots.clear();
      library.length = 0;
      channels.clear();
    }
    data = root;
    if (musicApp && !sameUser) music.loadUser(root.user);
    if (tubeApp) loadVideoState();
    $('avatar').title = root.user;
    $('avatar').textContent = root.user.split('\\').pop()[0].toUpperCase();
    scanning = true;
    const baseline = force ? null : ScanProgress.indexed(root.entries);
    indexedCount = tubeApp ? baseline?.videos : baseline?.files;
    loadingIndex = !!baseline?.done;
    status.textContent = loadingIndex ? 'Loading indexed media…' : 'Checking shared folders…';
    if (loadingIndex) meter.update(baseline, indexedCount, unit);
    function accept(listing, parent) {
      next.set(parent.url, listing);
      for (const item of listing.entries) {
        if (item.directory) continue;
        const kind = previewKind(item);
        if (musicApp ? kind === 'audio' : kind === 'video' || (!tubeApp && kind === 'image')) {
          items.push({...item, folder:parent.label, folderUrl:parent.url, date:new Date(item.modified)});
        }
      }
    }
    // Keep publishing on a slow connection, even while another request in
    // the same batch is still pending. Leave an existing library intact during
    // a recheck so its current selection and playback stay available.
    let published = 0;
    const timer = library.length ? null : setInterval(() => {
      if (signal.aborted || items.length === published || history.state?.video) return;
      while (published < items.length) library.push(items[published++]);
      library.sort(newest);
      if (tubeApp) groupChannels();
      renderLibrary(false, published > 0);
    }, 600);
    signal.addEventListener('abort', () => clearInterval(timer), {once:true});
    const fallback = [], indexed = [];
    let missed = 0, changed = false;
    // Match Uri.EscapeDataString for links, saved videos and channel IDs.
    const escapePart = name => encodeURIComponent(name).replace(/[!'()*]/g,
      c => '%' + c.charCodeAt(0).toString(16).toUpperCase());
    async function readFeed(share) {
      const headers = {'X-Library':'read'};
      if (musicApp) headers['X-Library-Type'] = 'audio';
      const base = share.url + '?list=1&feed=' + (tubeApp ? 'videos' : 'media') + '&offset=';
      let offset = 0;
      const seen = new Set();
      do {
        const response = await fetch(base + offset, {cache:'no-store', signal, headers});
        if (!response.ok) throw new Error('Index unavailable');
        const page = await response.json();
        if (signal.aborted) return;
        for (const group of page.folders) {
          let url = share.url, label = share.name;
          folders.set(url, label);
          for (const part of group.parts) {
            url += escapePart(part) + '/';
            label += ' / ' + part;
            folders.set(url, label);
          }
          if (seen.has(url)) continue;
          seen.add(url);
          for (const item of group.entries) {
            items.push({...item, url:url + escapePart(item.name), folder:label, folderUrl:url,
              date:new Date(item.modified)});
          }
        }
        missed += page.skipped || 0;
        if (page.next != null && !(page.next > offset)) throw new Error('Invalid index cursor');
        offset = page.next;
      } while (offset != null && !signal.aborted);
    }
    for (const share of root.entries) {
      if (!force && share.feed && share.scan) {
        const start = items.length;
        try {
          await readFeed(share);
          indexed.push(share);
          if (items.length - start !== (tubeApp ? share.scan.videos : share.scan.files)) changed = true;
        } catch {
          if (signal.aborted) return;
          // A partial feed must not be counted again during the fallback walk.
          items.length = start;
          if (published > start) { library.length = 0; published = 0; }
          fallback.push(share);
        }
      } else fallback.push(share);
      if (signal.aborted) return;
    }
    const cached = ScanProgress.indexed(indexed);
    function report(s) {
      const stats = {...cached};
      for (const key of Object.keys(s)) stats[key] += s[key];
      stats.failed += missed;
      if (stats.done < stats.total && baseline?.done && stats.done < baseline.done) return;
      meter.update(stats, items.length, unit);
    }
    const {queue, stats} = await ScanProgress.walk({entries:fallback}, signal,
      url => list(url, snapshots.get(url)), accept, report);
    clearInterval(timer);
    if (signal.aborted) return;
    const selected = folder.value;
    folder.length = 1;
    for (const entry of queue) folders.set(entry.url, entry.label);
    const options = document.createDocumentFragment();
    for (const [url,label] of folders) options.append(new Option(label, url));
    folder.append(options);
    if (folders.has(selected)) folder.value = selected;
    snapshots = next;
    revision = missed || changed ? null : stamp;
    lastFullCheck = Date.now();
    skipped = !!(stats.failed || missed);
    truncated = !!(stats.limited || cached.limited);
    scanning = false;
    items.sort(newest);
    const unchanged = sameUser && !force && selected === folder.value && items.length === library.length &&
      items.every((item,i) => item.url === library[i].url && item.modified === library[i].modified &&
        item.size === library[i].size);
    if (!unchanged) {
      library.length = 0;
      for (const item of items) library.push(item);
      if (tubeApp) groupChannels();
    }
    if (playing) {
      const current = library.find(entry => entry.url === playing.url);
      if (!current || current.modified !== playing.modified) {
        history.replaceState({channel:history.state?.channel}, '', location.pathname);
        watch(null);
      }
    }
    if (musicApp) music.sync(library);
    renderLibrary(unchanged, published > 0);
    if (tubeApp && !playing) watchFromHistory();
  }
  search.oninput = folder.onchange = kind.onchange = renderLibrary;
  $('photo-refresh').onclick = () => refresh(true);
  function checkUpdates() {
    if (!document.hidden && !scanning && Date.now() - lastCheck >= 5000) refresh();
  }
  setInterval(checkUpdates, 15000);
  document.addEventListener('visibilitychange', checkUpdates);
  window.addEventListener('focus', checkUpdates);
  status.textContent = 'Checking shared folders…';
  refresh();
}

if (photosApp || tubeApp || musicApp) startMediaLibrary();
else startDrive();
