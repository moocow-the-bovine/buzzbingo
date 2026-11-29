// BuzzBingo admin page (spec §3, §8.2). Vanilla ES2020, no build step.
// Authentication is Apache's job (Basic Auth on this directory). User text via textContent only.
'use strict';

(() => {
  const API = 'api.cgi';
  const $ = (id) => document.getElementById(id);

  async function api(action, { method = 'GET', body } = {}) {
    const abort = new AbortController();
    const timer = setTimeout(() => abort.abort(), 15000);
    const opts = { method, headers: {}, cache: 'no-store', signal: abort.signal };
    if (method === 'POST') {
      opts.headers['X-Requested-With'] = 'buzzbingo';   // CSRF guard (R-API-1)
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(body || {});
    }
    let res;
    let data = null;
    try {
      res = await fetch(`${API}?action=${encodeURIComponent(action)}`, opts);
      try { data = await res.json(); } catch (e) { /* not JSON */ }
    } catch (e) {
      throw new Error(abort.signal.aborted ? 'The hive is not answering (timeout).'
                                           : 'Network error: the hive is unreachable.');
    } finally {
      clearTimeout(timer);
    }
    if (res.ok && data === null) throw new Error('Bzzz, the hive mumbled (bad or truncated response).');
    if (!res.ok) throw new Error((data && data.error) || `HTTP ${res.status}`);
    return data;
  }

  function el(tag, props = {}, ...children) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(props)) {
      if (k === 'class') node.className = v;
      else if (k === 'text') node.textContent = v;
      else node[k] = v;
    }
    for (const c of children) node.append(c);
    return node;
  }

  // Epoch seconds -> "YYYY-MM-DD HH:MM:SS+ZZZZ" in the browser's time zone (R-ADMTS-1/2).
  // Built by hand so it doesn't depend on the browser locale.
  function isoLocal(epochSeconds) {
    const d = new Date(epochSeconds * 1000);
    const p2 = (v) => String(v).padStart(2, '0');
    const off = -d.getTimezoneOffset();          // minutes east of UTC
    const sign = off < 0 ? '-' : '+';
    const abs = Math.abs(off);
    return `${d.getFullYear()}-${p2(d.getMonth() + 1)}-${p2(d.getDate())} `
         + `${p2(d.getHours())}:${p2(d.getMinutes())}:${p2(d.getSeconds())}`
         + `${sign}${p2(Math.floor(abs / 60))}${p2(abs % 60)}`;
  }

  // ---- board size & center FREE (R-SIZE-2, R-CFREE-1) --------------------------

  // The center-FREE option only exists for odd sizes.
  function syncCenterFree() {
    $('center-free-row').hidden = Number($('size').value) % 2 === 0;
  }
  $('size').addEventListener('change', syncCenterFree);
  syncCenterFree();

  function fillSizes(sizes, def) {
    $('size').replaceChildren(...sizes.map((n) => el('option', { value: String(n), text: `${n}×${n}` })));
    $('size').value = String(sizes.includes(def) ? def : sizes[0]);
    syncCenterFree();
  }

  // ---- create (R-ADM-2..4) ----------------------------------------------------

  $('create-form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    $('create-error').textContent = '';
    $('create').disabled = true;
    try {
      const data = await api('create', {
        method: 'POST',
        body: {
          title: $('title').value,
          size: Number($('size').value),
          targets: $('targets').value,
          sound: $('sound').checked,
          center_free: !$('center-free-row').hidden && $('center-free').checked,
        },
      });
      $('url').value = data.url;
      $('open').href = data.url;
      $('copy-status').textContent = '';
      $('result').hidden = false;
      $('result').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      $('url').select();
      refresh();
    } catch (e) {
      $('create-error').textContent = e.message;
    } finally {
      $('create').disabled = false;
    }
  });

  $('copy').addEventListener('click', async () => {
    const url = $('url').value;
    try {
      await navigator.clipboard.writeText(url);
      $('copy-status').textContent = 'Copied! Now go spread the buzz. 🐝';
    } catch (e) {
      $('url').focus();
      $('url').select();
      let ok = false;
      try { ok = document.execCommand('copy'); } catch (e2) { /* ignore */ }
      $('copy-status').textContent = ok ? 'Copied!' : 'Press Ctrl+C (⌘C) to copy the selected link.';
    }
  });

  // ---- list & delete (R-ADM-5) ------------------------------------------------

  async function refresh() {
    $('list-error').textContent = '';
    let sessions;
    try {
      sessions = await api('list');
    } catch (e) {
      $('list-error').textContent = e.message;
      return;
    }
    $('empty').hidden = sessions.length > 0;
    $('sessions').hidden = sessions.length === 0;
    $('session-rows').replaceChildren(...sessions.map((s) => {
      const del = el('button', { type: 'button', class: 'danger', text: 'Delete' });
      del.addEventListener('click', () => remove(s, del));
      return el('tr', {},
        el('td', { text: s.title }),
        el('td', { class: 'size', text: `${s.size}×${s.size}` + (s.center_free ? ' 🐝' : ''),
                   title: s.center_free ? 'center cell always FREE' : '' }),
        el('td', { class: 'created', text: isoLocal(s.created) }),
        el('td', { class: 'num', text: String(s.players) }),
        el('td', {}, el('a', { href: s.url, target: '_blank', rel: 'noopener', text: s.id })),
        el('td', {}, del));
    }));
  }

  async function remove(s, button) {
    if (!confirm(`Delete session "${s.title}" (${s.players} player${s.players === 1 ? '' : 's'})?\nThis cannot be undone.`)) return;
    button.disabled = true;
    try {
      await api('delete', { method: 'POST', body: { id: s.id } });
    } catch (e) {
      $('list-error').textContent = e.message;
    }
    refresh();
  }

  // ---- settings & version (R-VER-5) -------------------------------------------

  async function loadInfo() {
    try {
      const info = await api('info');
      if (Array.isArray(info.board_sizes) && info.board_sizes.length) fillSizes(info.board_sizes, info.size);
      if (!info.version) return;
      $('version').textContent = `BuzzBingo v${info.version}`;
      $('version').hidden = false;
    } catch (e) {
      // not fatal: the form keeps its static defaults
    }
  }

  loadInfo();
  refresh();
})();
