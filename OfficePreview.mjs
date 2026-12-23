// SMB Share Manager | OfficePreview.mjs
// Author: Najam Khalil
// Render read-only Office Open XML previews locally in the browser.

const MB = 1024 * 1024;
const invalid = 'This Office file is damaged, encrypted, or unsupported. Download it to open it in Office.';
const tooLarge = 'This document is too complex for a browser preview. Use Download to open it.';
function check(test, message = invalid) { if (!test) throw new Error(message); }
const all = (node, name) => node ? Array.from(node.getElementsByTagNameNS('*', name)) : [];
const first = (node, name) => node?.getElementsByTagNameNS('*', name)[0];
const attr = (node, name) => node?.getAttribute(name) ?? node?.getAttribute('w:' + name);
const val = (node, name) => attr(first(node, name), 'val');
const enabled = (node, name) => !!first(node, name) && !['0','false','none'].includes(val(node, name));
const color = value => /^[0-9a-f]{6}$/i.test(value) ? '#' + value : '';
const textOf = node => all(node, 't').map(t => t.textContent).join('');
function el(tag, cls = '', text = '') {
  const result = document.createElement(tag);
  result.className = cls;
  result.textContent = text;
  return result;
}

// Read only the requested parts of a standard, single-disk OOXML ZIP.
// Bound both declared sizes and actual decompression, including repeated reads.
function archive(buffer, signal) {
  const data = new DataView(buffer), files = new Map(), images = new Map();
  const u16 = n => data.getUint16(n, true), u32 = n => data.getUint32(n, true);
  const decoder = new TextDecoder();
  let end = buffer.byteLength - 22;
  while (end >= 0 && end >= buffer.byteLength - 65557 && u32(end) !== 0x06054b50) end--;
  check(end >= 0 && u32(end) === 0x06054b50 && !u16(end + 4) && !u16(end + 6));
  const count = u16(end + 10);
  check(count <= 10000, tooLarge);
  let offset = u32(end + 16), total = 0;
  for (let i = 0; i < count; i++) {
    check(offset < end && u32(offset) === 0x02014b50 && !(u16(offset + 8) & 1));
    const length = u16(offset + 28);
    const name = decoder.decode(new Uint8Array(buffer, offset + 46, length));
    const size = u32(offset + 24);
    total += size;
    check(total <= 150 * MB, tooLarge);
    check(!files.has(name));
    files.set(name, {size, method:u16(offset + 10), compressed:u32(offset + 20), start:u32(offset + 42)});
    offset += 46 + length + u16(offset + 30) + u16(offset + 32);
  }
  async function read(name) {
    signal.throwIfAborted();
    const file = files.get(name);
    check(file);
    const {size, method, compressed, start} = file;
    check(size <= 16 * MB, tooLarge);
    check(u32(start) === 0x04034b50 && (method === 0 || method === 8));
    const pos = start + 30 + u16(start + 26) + u16(start + 28);
    check(pos + compressed <= end);
    const bytes = new Uint8Array(buffer, pos, compressed);
    if (!method) { check(bytes.length === size); return bytes; }
    const output = new Uint8Array(size);
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
    const reader = stream.getReader();
    let written = 0;
    try {
      for (;;) {
        signal.throwIfAborted();
        const {done, value} = await reader.read();
        if (done) break;
        check(written + value.length <= size, tooLarge);
        output.set(value, written);
        written += value.length;
      }
    } finally { reader.cancel().catch(() => {}); }
    check(written === size);
    return output;
  }
  async function xml(name, optional = false) {
    if (optional && !files.has(name)) return null;
    const bytes = await read(name);
    const source = new TextDecoder(bytes[0] === 255 ? 'utf-16le' : bytes[0] === 254 ? 'utf-16be' : 'utf-8').decode(bytes);
    check(!/<!DOCTYPE|<!ENTITY/i.test(source));
    let tags = 0;
    for (let pos = source.indexOf('<'); pos !== -1; pos = source.indexOf('<',pos + 1)) {
      check(++tags <= 450000, tooLarge);
    }
    const doc = new DOMParser().parseFromString(source, 'application/xml');
    check(!first(doc, 'parsererror'));
    return doc;
  }
  async function relations(part) {
    const split = part.lastIndexOf('/') + 1;
    const doc = await xml(part.slice(0,split) + '_rels/' + part.slice(split) + '.rels', true);
    const links = new Map();
    for (const rel of all(doc, 'Relationship')) {
      const target = attr(rel, 'Target');
      if (!target || attr(rel, 'TargetMode') === 'External' || /[:\\?#]/.test(target)) continue;
      const path = new URL(target, 'https://package.invalid/' + part);
      const name = decodeURIComponent(path.pathname.slice(1));
      if (files.has(name)) links.set(attr(rel, 'Id'), name);
    }
    return links;
  }
  signal.addEventListener('abort', () => {
    for (const url of images.values()) URL.revokeObjectURL(url);
    images.clear();
  }, {once:true});
  async function picture(node, links) {
    const path = links.get(attr(first(node,'blip'),'r:embed'));
    const type = /\.(png|jpg|jpeg|gif|webp|bmp)$/i.exec(path)?.[1].toLowerCase();
    if (!type) return el('span','office-note','[Image unavailable]');
    if (!images.has(path)) {
      check(images.size < 300, tooLarge);
      const bytes = await read(path);
      signal.throwIfAborted();
      images.set(path, URL.createObjectURL(new Blob([bytes], {type:'image/' + (type === 'jpg' ? 'jpeg' : type)})));
    }
    const image = new Image();
    image.alt = attr(first(node,'docPr'),'descr') || '';
    image.src = images.get(path);
    return image;
  }
  return {xml, relations, picture};
}

async function word(pkg, page) {
  const path = 'word/document.xml', doc = await pkg.xml(path);
  const links = await pkg.relations(path);
  const body = first(doc,'body');
  check(body);
  const paper = el('article','office-paper');
  let runs = 0;
  async function blocks(parent, dest, depth = 0) {
    check(depth < 16, tooLarge);
    for (const node of parent.children) {
      if (node.localName === 'tbl') {
        const table = el('table');
        for (const row of Array.from(node.children).filter(x => x.localName === 'tr')) {
          const tr = table.insertRow();
          for (const cell of Array.from(row.children).filter(x => x.localName === 'tc')) {
            const td = tr.insertCell();
            td.colSpan = Math.min(100, Number(val(cell,'gridSpan')) || 1);
            td.style.backgroundColor = color(attr(first(cell,'shd'),'fill'));
            await blocks(cell, td, depth + 1);
          }
        }
        dest.append(table);
      } else if (node.localName === 'sdt') {
        const content = first(node,'sdtContent');
        if (content) await blocks(content,dest,depth + 1);
      } else if (node.localName === 'p') {
        const style = val(node,'pStyle') || '';
        const heading = /^Heading([1-6])$/i.exec(style);
        const p = el(heading ? 'h' + heading[1] : style === 'Title' ? 'h1' : 'p');
        const align = val(node,'jc');
        if (['center','right','left','both'].includes(align)) p.style.textAlign = align === 'both' ? 'justify' : align;
        if (first(node,'numPr') || /^List/.test(style)) p.append('•  ');
        for (const run of all(node,'r')) {
          check(++runs <= 50000, tooLarge);
          const props = first(run,'rPr'), span = el('span');
          if (enabled(props,'vanish')) continue;
          if (enabled(props,'b')) span.style.fontWeight = 'bold';
          if (enabled(props,'i')) span.style.fontStyle = 'italic';
          if (enabled(props,'u')) span.style.textDecoration = 'underline';
          if (enabled(props,'strike')) span.style.textDecoration = 'line-through';
          const size = Number(val(props,'sz')) / 2;
          if (size >= 5 && size <= 96) span.style.fontSize = size + 'pt';
          span.style.color = color(val(props,'color'));
          for (const part of run.children) {
            switch (part.localName) {
              case 't': span.append(part.textContent); break;
              case 'tab': span.append('\t'); break;
              case 'br': case 'cr': span.append(el('br')); break;
              case 'drawing': {
                const image = await pkg.picture(part,links);
                const width = Number(attr(first(part,'extent'),'cx')) / 9525;
                if (width > 0) image.style.width = Math.min(1000,width) + 'px';
                span.append(image);
                break;
              }
            }
          }
          p.append(span);
        }
        dest.append(p);
      }
    }
  }
  await blocks(body,paper);
  page.append(paper);
}

function columnName(index) {
  let name = '';
  for (let i = index; i > 0; i = Math.floor((i - 1) / 26)) name = String.fromCharCode(65 + (i - 1) % 26) + name;
  return name;
}
function columnIndex(ref) {
  let result = 0;
  for (const c of ref?.match(/^[A-Z]{1,3}/)?.[0] || '') result = result * 26 + c.charCodeAt(0) - 64;
  return result;
}

async function workbook(pkg) {
  const path = 'xl/workbook.xml', doc = await pkg.xml(path);
  const links = await pkg.relations(path);
  const strings = all(await pkg.xml('xl/sharedStrings.xml',true),'si').map(textOf);
  const styles = await pkg.xml('xl/styles.xml',true);
  const formats = new Map(all(styles,'numFmt').map(f => [attr(f,'numFmtId'),attr(f,'formatCode')]));
  const cells = all(first(styles,'cellXfs'),'xf');
  const fonts = all(first(styles,'fonts'),'font');
  const fills = all(first(styles,'fills'),'fill');
  const date1904 = ['1','true'].includes(attr(first(doc,'workbookPr'),'date1904'));
  const sheets = all(doc,'sheet').filter(s => !['hidden','veryHidden'].includes(attr(s,'state')));
  check(sheets.length && sheets.length <= 1000);
  function cellValue(cell, style) {
    const type = attr(cell,'t'), value = first(cell,'v')?.textContent;
    if (type === 'inlineStr') return textOf(cell);
    if (value == null || value === '') {
      const formula = first(cell,'f')?.textContent;
      return formula ? '=' + formula : '';
    }
    if (type === 's') return strings[Number(value)] || '';
    if (type === 'b') return value === '1' ? 'TRUE' : 'FALSE';
    if (type && type !== 'n') return value;
    const num = Number(value), id = attr(style,'numFmtId');
    if (!Number.isFinite(num)) return value;
    const code = (formats.get(id) || '').replace(/"[^"]*"|\\./g, '');
    if ((+id >= 14 && +id <= 22) || /yy|dd|h:mm/i.test(code)) {
      const date = new Date(Math.round((num - (date1904 ? 24107 : 25569)) * 86400000));
      if (!Number.isFinite(date.getTime())) return value;
      const iso = date.toISOString();
      if ((+id >= 18 && +id <= 21) || (/h:mm/i.test(code) && !/yy|dd/i.test(code))) return iso.slice(11,19);
      return iso.slice(0,10) + (iso.slice(11,19) === '00:00:00' ? '' : ' ' + iso.slice(11,19));
    }
    if (id === '9' || id === '10' || code.includes('%')) return Number((num * 100).toFixed(8)) + '%';
    return value;
  }
  return {
    names:sheets.map(s => attr(s,'name')),
    async render(i, page) {
      const worksheet = await pkg.xml(links.get(attr(sheets[i],'r:id')));
      const data = first(worksheet,'sheetData');
      check(data, 'This sheet cannot be previewed. Use Download.');
      const rows = [], columns = new Set();
      const hidden = all(worksheet,'col').filter(c => attr(c,'hidden') === '1');
      const hiddenColumns = new Set();
      let hiddenCount = 0;
      for (const range of hidden) {
        const start = +attr(range,'min'), end = +attr(range,'max');
        check(start >= 1 && end <= 16384 && end >= start);
        hiddenCount += end - start + 1;
        check(hiddenCount <= 16384, tooLarge);
        for (let col = start; col <= end; col++) hiddenColumns.add(col);
      }
      let chars = 0;
      for (const row of all(data,'row')) {
        if (attr(row,'hidden') === '1') continue;
        const values = new Map();
        let col = 0;
        for (const cell of row.children) {
          if (cell.localName !== 'c') continue;
          col = columnIndex(attr(cell,'r')) || col + 1;
          if (hiddenColumns.has(col)) continue;
          const style = cells[+attr(cell,'s') || 0];
          const value = cellValue(cell,style);
          if (!value) continue;
          chars += value.length;
          check(chars < 8 * MB, tooLarge);
          columns.add(col);
          values.set(col, {value,style});
        }
        if (values.size) rows.push({num:attr(row,'r') || rows.length + 1,values});
      }
      if (!rows.length) { page.append(el('p','office-note','This sheet is empty.')); return; }
      const order = [...columns].sort((a,b) => a-b);
      const table = el('table','office-grid'), thead = table.createTHead().insertRow();
      const tbody = table.createTBody();
      const pager = el('div','office-pager');
      const back = el('button','','Previous rows'), next = el('button','','Next rows'), label = el('span');
      let start = 0;
      check(order.length <= 1000, tooLarge);
      const step = Math.min(200, Math.floor(10000/order.length));
      thead.append(el('th'));
      for (const c of order) thead.append(el('th','',columnName(c)));
      function draw() {
        tbody.replaceChildren();
        const end = Math.min(start + step,rows.length);
        label.textContent = (start + 1) + '–' + end + ' of ' + rows.length + ' populated rows';
        back.disabled = !start;
        next.disabled = end === rows.length;
        for (const {num,values} of rows.slice(start,end)) {
          const tr = tbody.insertRow();
          tr.append(el('th','',num));
          for (const c of order) {
            const td = tr.insertCell(), entry = values.get(c);
            if (!entry) continue;
            td.textContent = entry.value;
            const font = fonts[+attr(entry.style,'fontId')];
            const fill = fills[+attr(entry.style,'fillId')];
            if (enabled(font,'b')) td.style.fontWeight = 'bold';
            if (enabled(font,'i')) td.style.fontStyle = 'italic';
            td.style.color = color(attr(first(font,'color'),'rgb')?.slice(-6));
            td.style.backgroundColor = color(attr(first(fill,'fgColor'),'rgb')?.slice(-6));
          }
        }
        page.scrollTop = 0;
      }
      back.onclick = () => { start -= step; draw(); };
      next.onclick = () => { start += step; draw(); };
      pager.append(back,label,next);
      if (rows.length > step) page.append(pager);
      page.append(table);
      draw();
    }
  };
}

async function presentation(pkg) {
  const path = 'ppt/presentation.xml', doc = await pkg.xml(path);
  const links = await pkg.relations(path);
  const slides = all(doc,'sldId').map(node => links.get(attr(node,'r:id')));
  check(slides.length && slides.length <= 2000);
  const size = first(doc,'sldSz');
  const width = +attr(size,'cx') || 12192000, height = +attr(size,'cy') || 6858000;
  check(width > 0 && height > 0 && width/height <= 10 && height/width <= 10);
  const fontSize = points => Math.min(18, points * 12700 * 100 / width) + 'cqw';
  const fillColor = node => color(val(first(node,'solidFill'),'srgbClr'));
  return {
    names:slides.map((_,i) => 'Slide ' + (i + 1) + ' of ' + slides.length),
    async render(i, page) {
      const slide = await pkg.xml(slides[i]), rels = await pkg.relations(slides[i]);
      const layoutName = [...rels.values()].find(path => path.startsWith('ppt/slideLayouts/'));
      const layout = layoutName ? await pkg.xml(layoutName) : null;
      const placeholders = all(layout,'sp');
      const surface = el('div','office-slide');
      surface.style.aspectRatio = width + '/' + height;
      surface.style.backgroundColor = fillColor(first(slide,'bg'));
      const tree = first(slide,'spTree');
      check(tree);
      const shapes = Array.from(tree.children).filter(x => ['sp','pic','graphicFrame'].includes(x.localName));
      check(shapes.length <= 1500 && placeholders.length <= 1500, tooLarge);
      let missing = false;
      for (const shape of shapes) {
        const ph = first(shape,'ph');
        const layoutShape = ph && placeholders.find(s => {
          const other = first(s,'ph');
          return other && (attr(other,'idx') || '0') === (attr(ph,'idx') || '0');
        });
        const title = /title/i.test(attr(ph,'type') || attr(first(layoutShape,'ph'),'type') || '');
        const transform = first(shape,'xfrm') || first(layoutShape,'xfrm');
        const off = first(transform,'off'), ext = first(transform,'ext');
        const box = el('div','office-shape');
        box.style.left = (off ? +attr(off,'x') / width * 100 : 5) + '%';
        box.style.top = (off ? +attr(off,'y') / height * 100 : title ? 5 : 25) + '%';
        box.style.width = (ext ? +attr(ext,'cx') / width * 100 : 90) + '%';
        box.style.height = (ext ? +attr(ext,'cy') / height * 100 : title ? 18 : 68) + '%';
        box.style.backgroundColor = fillColor(first(shape,'spPr'));
        box.style.fontSize = fontSize(title ? 32 : 19);
        if (title) box.style.fontWeight = '600';
        if (shape.localName === 'pic') {
          box.append(await pkg.picture(shape,rels));
        } else if (first(shape,'tbl')) {
          const table = el('table');
          for (const row of all(shape,'tr')) {
            const tr = table.insertRow();
            for (const cell of all(row,'tc')) tr.insertCell().textContent = textOf(cell);
          }
          box.append(table);
        } else if (first(shape,'txBody')) {
          const anchor = attr(first(shape,'bodyPr'),'anchor');
          if (anchor === 'ctr' || title) box.style.justifyContent = 'center';
          if (anchor === 'b') box.style.justifyContent = 'end';
          for (const para of all(shape,'p')) {
            const p = el('p');
            const align = attr(first(para,'pPr'),'algn');
            if (align === 'ctr' || (!align && title)) p.style.textAlign = 'center';
            if (align === 'r') p.style.textAlign = 'right';
            if (first(para,'buChar')) p.append('• ');
            for (const run of para.children) {
              if (run.localName === 'br') { p.append(el('br')); continue; }
              if (!['r','fld'].includes(run.localName)) continue;
              const props = first(run,'rPr'), span = el('span','',textOf(run));
              if (attr(props,'b') === '1') span.style.fontWeight = 'bold';
              if (attr(props,'i') === '1') span.style.fontStyle = 'italic';
              if (attr(props,'sz')) span.style.fontSize = fontSize(+attr(props,'sz')/100);
              span.style.color = fillColor(props);
              p.append(span);
            }
            box.append(p);
          }
        } else if (shape.localName === 'graphicFrame') missing = true;
        surface.append(box);
      }
      page.append(surface);
      if (missing || first(tree,'grpSp')) page.append(el('p','office-note','Some graphics are omitted. Download for the complete slide.'));
    }
  };
}

export async function openOffice(blob, extension, signal) {
  const viewer = el('section','office-preview office-' + extension);
  const bar = el('div','office-bar'), stage = el('div','office-stage');
  const type = {docx:'Word',pptx:'PowerPoint',xlsx:'Excel'}[extension];
  bar.append(el('strong','',type),el('span','office-mode','Read-only preview'));
  viewer.append(bar,stage);
  const message = e => e.message === tooLarge ? tooLarge : invalid;
  try {
    const pkg = archive(await blob.arrayBuffer(),signal);
    if (extension === 'docx') {
      await word(pkg,stage);
    } else {
      const book = extension === 'xlsx' ? await workbook(pkg) : await presentation(pkg);
      const select = el('select');
      select.setAttribute('aria-label',extension === 'xlsx' ? 'Worksheet' : 'Slide');
      book.names.forEach((name,i) => select.add(new Option(name,String(i))));
      const prev = el('button','','‹'), next = el('button','','›');
      const unit = extension === 'xlsx' ? 'worksheet' : 'slide';
      prev.setAttribute('aria-label','Previous ' + unit);
      next.setAttribute('aria-label','Next ' + unit);
      bar.append(prev,select,next);
      let generation = 0;
      async function show(i) {
        if (i < 0 || i >= book.names.length) return;
        const current = ++generation;
        select.selectedIndex = i;
        prev.disabled = i === 0;
        next.disabled = i === book.names.length - 1;
        const page = el('div','office-stage');
        try { await book.render(i,page); }
        catch (error) { page.replaceChildren(el('p','office-note',message(error))); }
        if (!signal.aborted && current === generation) viewer.lastElementChild.replaceWith(page);
      }
      prev.onclick = () => show(select.selectedIndex - 1);
      next.onclick = () => show(select.selectedIndex + 1);
      select.onchange = () => show(select.selectedIndex);
      document.addEventListener('keydown', event => {
        if (!viewer.isConnected || event.target === select || event.altKey || event.ctrlKey || event.metaKey) return;
        if (event.key !== 'PageUp' && event.key !== 'PageDown') return;
        event.preventDefault();
        show(select.selectedIndex + (event.key === 'PageDown' ? 1 : -1));
      }, {signal});
      await show(0);
    }
    signal.throwIfAborted();
    return viewer;
  } catch (error) {
    signal.throwIfAborted();
    throw new Error(message(error));
  }
}
