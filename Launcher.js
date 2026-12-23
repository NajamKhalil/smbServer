// SMB Share Manager | Launcher.js
// Author: Najam Khalil
// Shared folder traversal and progress for the launcher and library views.

'use strict';

const ScanProgress = (() => {
  const count = (n, unit) => n.toLocaleString() + ' ' + unit + (n === 1 ? '' : 's');

  function meter(host, label) {
    const title = document.createElement('strong'), detail = document.createElement('span');
    const bar = document.createElement('progress');
    bar.setAttribute('aria-label', label);
    host.classList.add('scan-progress');
    host.replaceChildren(title, bar, detail);
    function show(message, info, done, total, warning = false) {
      title.textContent = message;
      detail.textContent = info;
      host.classList.toggle('warning', warning);
      if (done == null) bar.removeAttribute('value');
      else {
        bar.max = total || 1;
        bar.value = total ? done : 1;
      }
      bar.setAttribute('aria-valuetext', message + ' · ' + info);
    }
    function pending() { show('Checking folders…', ''); }
    pending();
    return {
      pending,
      error() { show('Check failed', 'Shared folders unavailable', 0, 1, true); },
      drive(data) {
        show(count(data.entries.length, data.share ? 'item' : 'shared folder'),
          data.truncated ? 'Live · Listing limited' : 'Live · Loaded on demand', 1, 1, data.truncated);
      },
      update(s, n, unit) {
        const partial = s.failed || s.limited;
        const state = s.done < s.total ? 'Scanning' : partial ? 'Partial scan' : s.total ? 'Complete' : 'No shared folders';
        const info = [s.done + ' of ' + count(s.total, 'folder'), s.saved + ' saved', s.reused + ' reused'];
        if (s.failed) info.push(s.failed + ' skipped');
        if (s.limited) info.push(s.limited + ' limited');
        if (s.saved < s.done - s.failed) info.push((s.done - s.failed - s.saved) + ' unsaved');
        show(state + ' · ' + count(n, unit), info.join(' · '), s.done, s.total, !!partial);
      }
    };
  }

  // Counts come from the signed-in user's server index, across devices.
  // A partial share still needs traversal, so never add its counts twice.
  function indexed(entries) {
    const totals = {done:0, total:0, saved:0, limited:0, files:0, videos:0, failed:0};
    for (const {scan} of entries) {
      if (!scan) { totals.total++; continue; }
      for (const key of ['done','total','saved','limited','files','videos']) totals[key] += scan[key];
    }
    totals.reused = totals.done;
    return totals;
  }

  // Only the folders discovered so far are known. Cached descendants can
  // arrive with a parent and count as work without another HTTP request.
  async function walk(root, signal, get, accept, progress, afterBatch, concurrency = 3) {
    const queue = root.entries.map(entry => ({url:entry.url, label:entry.name}));
    const bundled = new Map();
    const stats = {done:0, total:queue.length, failed:0, limited:0, saved:0, reused:0};
    progress(stats);
    async function visit(parent) {
      try {
        const listing = bundled.get(parent.url) || await get(parent.url);
        if (signal.aborted) return;
        bundled.delete(parent.url);
        if (listing.folders) {
          for (const child of listing.folders) bundled.set(child.url, child);
          delete listing.folders;
        }
        for (const item of listing.entries) {
          if (item.directory) queue.push({url:item.url, label:parent.label + ' / ' + item.name});
        }
        accept(listing, parent);
        if (listing.saved) stats.saved++;
        if (listing.reused) stats.reused++;
        if (listing.truncated) stats.limited++;
      } catch {
        if (signal.aborted) return;
        stats.failed++;
      }
      stats.done++;
      stats.total = queue.length;
      progress(stats);
    }
    for (let i = 0; i < queue.length;) {
      const batch = queue.slice(i, i + concurrency);
      i += batch.length;
      await Promise.all(batch.map(visit));
      if (signal.aborted) break;
      if (i < queue.length) afterBatch?.();
    }
    return {queue, stats};
  }

  function launch() {
    const cards = {};
    for (const key of ['drive','photos','tube','music']) {
      const card = document.querySelector('.app-card.' + key);
      const host = document.createElement('div');
      card.append(host);
      cards[key] = meter(host, card.querySelector('h2').textContent + ' folder status');
    }
    function monitor(audio) {
      const headers = {'X-Library':'read'};
      if (audio) headers['X-Library-Type'] = 'audio';
      let revision, expires = 0, active, poll;
      async function check() {
        if (document.hidden || active) return;
        const controller = active = new AbortController();
        const {signal} = controller;
        async function get(url) {
          const response = await fetch(url + '?list=1&summary=1', {headers, signal, cache:'no-store'});
          if (!response.ok) throw new Error('Folder unavailable');
          return response.json();
        }
        try {
          const root = await get('/');
          if (signal.aborted) return;
          if (!audio) cards.drive.drive(root);
          const stamp = JSON.stringify([root.user, root.entries.map(e => [e.url,e.revision])]);
          function paint(s) {
            if (audio) cards.music.update(s, s.files, 'track');
            else {
              cards.photos.update(s, s.files, 'item');
              cards.tube.update(s, s.videos, 'video');
            }
          }
          const baseline = indexed(root.entries);
          if (root.entries.some(e => e.scanning)) {
            revision = null;
            paint(baseline);
            clearTimeout(poll);
            poll = setTimeout(check, 2000);
            return;
          }
          if (revision === stamp && Date.now() < expires) return;
          paint(baseline);
          const ready = e => e.scan && !e.scan.recheck && e.scan.done === e.scan.total;
          const entries = root.entries.filter(e => !ready(e));
          const cached = indexed(root.entries.filter(ready));
          const {stats} = await walk({entries}, signal, get, listing => {
            cached.files += listing.files;
            cached.videos += listing.videos;
          }, s => {
            const combined = {...cached};
            for (const key of Object.keys(s)) combined[key] += s[key];
            if (s.done === s.total || combined.done >= baseline.done) paint(combined);
          }, null, 1);
          if (signal.aborted) return;
          revision = stamp;
          expires = Date.now() + (!stats.failed && root.entries.every(e => e.revision) ? 600000 : 60000);
        } catch {
          if (signal.aborted) return;
          revision = null;
          for (const key of audio ? ['music'] : ['drive','photos','tube']) cards[key].error();
        } finally {
          if (active === controller) active = null;
        }
      }
      window.addEventListener('pagehide', () => { clearTimeout(poll); active?.abort(); active = null; });
      window.addEventListener('pageshow', e => { if (e.persisted) check(); });
      document.addEventListener('visibilitychange', check);
      check();
      setInterval(check, 15000);
    }
    monitor(false);
    monitor(true);
  }
  if (document.body.classList.contains('launcher')) launch();
  return {meter, walk, indexed};
})();
