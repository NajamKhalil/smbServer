// SMB Share Manager | Launcher.js
// Author: Najam Khalil
// Match launcher routes to app cards.

'use strict';

// Reuse the app's card artwork and name on its placeholder page.
const route = location.pathname.replace(/\/$/, '').toLowerCase();
const current = Array.from(document.querySelectorAll('.app-card'))
  .find(card => card.pathname.toLowerCase() === route);
if (current) {
  const name = current.querySelector('h2').textContent;
  document.title = name + ' · SMB Share Manager';
  const main = document.querySelector('main');
  main.className = 'placeholder';
  const heading = document.createElement('h1');
  heading.textContent = name;
  const message = document.createElement('p');
  message.textContent = 'Coming soon';
  const back = document.createElement('a');
  back.href = '/';
  back.textContent = '← All apps';
  main.replaceChildren(current.querySelector('.app-art'), heading, message, back);
}
