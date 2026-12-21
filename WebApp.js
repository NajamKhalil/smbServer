'use strict';
const $ = id => document.getElementById(id);
const paths = {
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
  open: 'm9 5 7 7-7 7'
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
let view = 'list';
try { view = localStorage.getItem('lan-drive-view') === 'grid' ? 'grid' : 'list'; } catch (_) {}
const text = (tag, value, cls) => { const el = document.createElement(tag); el.textContent = value; if (cls) el.className = cls; return el; };
function notify(message) { $('toast').textContent = message; $('toast').hidden = false; clearTimeout(toastTimer); toastTimer = setTimeout(() => $('toast').hidden = true, 6500); }
function size(value) { if (value == null) return '—'; if (value < 1024) return value + ' B'; const units = ['KB','MB','GB']; let i = -1; do { value /= 1024; i++; } while (value >= 1024 && i < 2); return value.toFixed(value < 10 ? 1 : 0) + ' ' + units[i]; }
function controls() {
  const writable = !!data?.canWrite && !busy && !loading;
  $('upload').disabled = $('new-folder').disabled = !writable;
  $('rename').disabled = $('delete').disabled = !writable || !selected;
  $('download').disabled = !selected || selected.directory || busy || loading;
  $('permission').hidden = !data?.share;
  $('permission').textContent = data?.canWrite ? 'Read / write share' : 'Read-only share';
  $('permission').classList.toggle('read-only', !data?.canWrite);
  $('permission').title = 'Your Windows folder permissions also apply.';
}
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
  $('list-view').classList.toggle('selected', view === 'list'); $('grid-view').classList.toggle('selected', view === 'grid');
  $('list-view').setAttribute('aria-pressed', view === 'list'); $('grid-view').setAttribute('aria-pressed', view === 'grid');
  const header = text('div', '', 'list-header');
  header.append(text('span','Name'), text('span','Date modified','modified'), text('span','Size','size'), text('span',''));
  container.append(header);
  for (const item of entries) {
    const row = text('div', '', 'file-row'); row.tabIndex = 0; row.setAttribute('role','button'); row.setAttribute('aria-label', item.name);
    row.classList.toggle('is-selected', selected?.url === item.url); row.setAttribute('aria-pressed', selected?.url === item.url);
    const filename = text('div', '', 'filename');
    const category = item.directory ? 'folder' : /\.(png|jpg|jpeg|gif|webp|svg|heic)$/i.test(item.name) ? 'image' : /\.(txt|pdf|docx?|xlsx?|csv|md)$/i.test(item.name) ? 'document' : '';
    const fileIcon = text('span', '', 'file-icon ' + category); fileIcon.append(icon(item.directory ? 'folder' : 'file'));
    const name = text('span', item.name, 'name'); name.title = item.name;
    filename.append(fileIcon, name);
    const date = item.modified ? new Date(item.modified).toLocaleDateString(undefined, {month:'short', day:'numeric', year:'numeric'}) : 'Shared folder';
    const open = text('button', '', 'row-open'); open.append(icon(item.directory ? 'open' : 'download'));
    open.title = item.directory ? 'Open folder' : 'Download file'; open.setAttribute('aria-label', open.title + ': ' + item.name);
    open.addEventListener('click', e => { e.stopPropagation(); openItem(item); });
    row.append(filename, text('span', date, 'modified'), text('span', item.directory ? 'Folder' : size(item.size), 'size'), open);
    row.addEventListener('click', () => {
      selected = item;
      container.querySelectorAll('.file-row').forEach(el => { el.classList.toggle('is-selected', el === row); el.setAttribute('aria-pressed', el === row); });
      controls();
    });
    row.addEventListener('dblclick', () => openItem(item));
    row.addEventListener('keydown', e => { if (e.target !== row) return; if (e.key === 'Enter') { e.preventDefault(); openItem(item); } if (e.key === ' ') { e.preventDefault(); row.click(); } });
    container.append(row);
  }
  $('empty').hidden = entries.length !== 0;
  $('empty-title').textContent = query ? 'No matching files' : data.share ? 'This folder is empty' : 'No shared folders yet';
  $('empty-message').textContent = query ? 'Try another name.' : data.canWrite ? 'Drop files here, or use Upload files to get started.' : data.share ? 'Your account has read-only access to this share.' : 'Enable browser access for a share in the Windows app.';
  $('count').textContent = entries.length + (entries.length === 1 ? ' item' : ' items') + (selected ? ' · 1 selected' : '');
  controls();
}
function breadcrumbs() {
  const root = $('breadcrumbs'); root.replaceChildren();
  const button = text('button','Shared folders'); button.addEventListener('click', () => navigate('/')); root.append(button);
  const parts = data.path.split('/').filter(Boolean); let url = '/';
  parts.forEach((part, index) => {
    root.append(text('span','›')); url += part + '/';
    if (index === parts.length - 1) root.append(text('span', decodeURIComponent(part), 'current'));
    else { const crumb = text('button', decodeURIComponent(part)); const target = url; crumb.addEventListener('click', () => navigate(target)); root.append(crumb); }
  });
}
async function load(path) {
  const id = ++requestId; loading = true; selected = null; data = null; controls();
  $('loading').hidden = false; $('files').replaceChildren(); $('empty').hidden = true; $('notice').hidden = true;
  try {
    const response = await fetch(path + '?list=1', {credentials:'same-origin', cache:'no-store'});
    const result = await response.json(); if (!response.ok) throw new Error(result.error || 'Could not open folder.');
    if (id !== requestId) return;
    data = result; $('title').textContent = data.name; document.title = data.name + ' · LAN Drive';
    $('user').textContent = data.user; $('avatar').textContent = data.user.split('\\').pop().charAt(0).toUpperCase(); $('avatar').title = data.user;
    breadcrumbs(); $('notice').hidden = !data.truncated; $('notice').textContent = 'Showing the first 5,000 items in this folder.';
  } catch (error) {
    if (id !== requestId) return;
    $('notice').textContent = error.message; $('notice').hidden = false;
  } finally {
    if (id === requestId) { loading = false; $('loading').hidden = true; render(); controls(); }
  }
}
function navigate(path) { if (busy) { notify('Wait for the current operation to finish.'); return; } history.pushState(null,'',path); $('search').value = ''; load(path); }
function openItem(item) { if (busy) return; if (item.directory) navigate(item.url); else if (isPreviewable(item.name)) openPreview(item); else { const a = document.createElement('a'); a.href = item.url; a.download = item.name; a.click(); } }
function isPreviewable(name) { return /\.(png|jpe?g|gif|webp|svg|bmp|ico|pdf)$/i.test(name); }
function openPreview(item) {
  const dialog = $('preview'); const image = $('preview-image'); const pdf = $('preview-pdf');
  const name = $('preview-name'); const download = $('preview-download');
  image.hidden = true; pdf.hidden = true;
  name.textContent = item.name; download.href = item.url; download.download = item.name;
  if (/\.pdf$/i.test(item.name)) { pdf.hidden = false; pdf.src = item.url + '?preview=1'; }
  else { image.hidden = false; image.src = item.url + '?preview=1'; image.alt = item.name; }
  dialog.showModal(); $('preview-close').focus();
}
function closePreview() { $('preview').close(); $('preview-image').src = ''; $('preview-pdf').src = ''; }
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
$('preview-close').addEventListener('click', closePreview);
$('preview').addEventListener('close', () => { $('preview-image').src = ''; $('preview-pdf').src = ''; });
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
$('download').addEventListener('click', () => { if (selected) openItem(selected); });
$('home').addEventListener('click', () => navigate('/'));
document.querySelector('.brand').addEventListener('click', e => { e.preventDefault(); navigate('/'); });
$('refresh').addEventListener('click', () => { if (!busy) load(location.pathname); });
$('search').addEventListener('input', () => { selected = null; render(); });
$('sort').addEventListener('change', render);
for (const mode of ['list','grid']) $(mode + '-view').addEventListener('click', () => { view = mode; try { localStorage.setItem('lan-drive-view',mode); } catch (_) {} render(); });
window.addEventListener('popstate', () => load(location.pathname));
document.addEventListener('keydown', e => { if (e.key === '/' && !['INPUT','TEXTAREA'].includes(e.target.tagName) && !$('dialog').open) { e.preventDefault(); $('search').focus(); } });
let dragging = 0;
window.addEventListener('dragenter', e => { if (Array.from(e.dataTransfer?.types || []).includes('Files')) { e.preventDefault(); dragging++; if (data?.canWrite && !busy) { $('drop-overlay').hidden = false; $('drop-folder').textContent = 'Into ' + data.name; } } });
window.addEventListener('dragover', e => { e.preventDefault(); });
window.addEventListener('dragleave', e => { e.preventDefault(); if (--dragging <= 0) { dragging = 0; $('drop-overlay').hidden = true; } });
window.addEventListener('drop', e => { e.preventDefault(); dragging = 0; $('drop-overlay').hidden = true; upload(e.dataTransfer.files); });
load(location.pathname);
