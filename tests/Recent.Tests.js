// SMB Share Manager | Recent.Tests.js
// Author: Najam Khalil
// Check recently opened items in MyDrive.

// Run on the WebPreview.py loopback fixture at /Project%20files/.
(async () => {
  const check = (ok, message) => { if (!ok) throw new Error(message); };
  check(location.origin === 'http://127.0.0.1:18765', 'Use the synthetic fixture.');
  const user = data.user, key = recentKey(user), original = localStorage.getItem(key);
  const wait = async condition => {
    for (let n = 0; n < 200; n++) {
      if (condition()) return;
      await new Promise(resolve => setTimeout(resolve, 15));
    }
    throw new Error('Timed out waiting for recent item.');
  };
  try {
    localStorage.removeItem(key);
    for (let n = 0; n < 25; n++) remember({name:String(n), url:'/' + n + '/', directory:true}, user);
    check(recentItems(user).length === 20 && recentItems(user)[0].name === '24', 'History limit/order');
    check(!recentItems('DEMO\\other').length, 'Account separation');
    localStorage.setItem(key, JSON.stringify([{url:'//example.org/', name:'unsafe', directory:true}]));
    check(!recentItems(user).length, 'External path accepted');
    await load('/Project%20files/');
    await load('/Project%20files/');
    const item = visibleEntries.find(entry => entry.name.endsWith('.txt'));
    openItem(item);
    await wait(() => document.querySelector('#preview-content pre'));
    $('preview').close();
    await wait(() => !$('preview-content').childElementCount);
    await load('/');
    $('recent').click();
    check(document.querySelectorAll('.recent-row').length === 2, 'Deduplication');
    document.querySelector('.recent-open').click();
    await wait(() => document.querySelector('#preview-content pre'));
    check($('preview-name').textContent === item.name, 'Wrong preview');
    $('preview').close();
    remember({...item, url:data.path + 'missing.txt'}, user);
    $('recent').click();
    document.querySelector('.recent-open').click();
    await wait(() => !loading);
    check(!$('preview').open, 'Missing file reopened');
    const fetchFolder = window.fetch;
    try {
      window.fetch = async (...args) => {
        const listing = await (await fetchFolder(...args)).json();
        return Response.json({...listing, user:'DEMO\\other'});
      };
      await load(data.path, item);
      check(data.user === 'DEMO\\other' && !$('preview').open, 'Reopened across accounts');
    } finally {
      window.fetch = fetchFolder;
      await load('/');
    }
    $('recent').click();
    document.querySelector('.recent-remove').click();
    check(recentItems(user).length === 2, 'Remove failed');
    document.querySelectorAll('.recent-open')[1].click();
    await wait(() => !loading);
    check(data.path === '/Project%20files/' && recentItems(user)[0].directory, 'Folder reopen');
    $('recent').click();
    $('recent-clear').click();
    check(!localStorage.getItem(key) && !document.querySelector('.recent-row'), 'Clear failed');
    return 'PASS recent items';
  } finally {
    $('recents').close();
    if (original === null) localStorage.removeItem(key);
    else localStorage.setItem(key, original);
  }
})();
