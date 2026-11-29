// BuzzBingo admin page (spec §3, §8.2). Vanilla ES2020, no build step.
// Authentication is Apache's job (Basic Auth on this directory). User text via textContent only.
'use strict';

(() => {
  const API = 'api.cgi';
  const $ = (id) => document.getElementById(id);

  async function api(action, { method = 'GET', body, query = {} } = {}) {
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
      res = await fetch(`${API}?${new URLSearchParams({ action, ...query })}`, opts);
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
      else if (k.startsWith('aria-') || k === 'role') node.setAttribute(k, v);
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

  // Copy a text field's value: Clipboard API, else select it and try execCommand (R-ADM-4).
  async function copyField(field, status, okText) {
    try {
      await navigator.clipboard.writeText(field.value);
      status.textContent = okText;
    } catch (e) {
      field.focus();
      field.select();
      let ok = false;
      try { ok = document.execCommand('copy'); } catch (e2) { /* ignore */ }
      status.textContent = ok ? 'Copied!' : 'Press Ctrl+C (⌘C) to copy the selected text.';
    }
  }

  $('copy').addEventListener('click', () => copyField($('url'), $('copy-status'), 'Copied! Now go spread the buzz. 🐝'));

  // ---- presets (R-PRESET-4/6) -----------------------------------------------------

  let presets = [];

  async function loadPresets() {
    $('preset-error').textContent = '';
    try {
      presets = await api('presets');
    } catch (e) {
      $('preset-error').textContent = `Couldn't load presets: ${e.message}`;
      return;
    }
    $('preset').replaceChildren(el('option', { value: '', text: '— pick a preset —' }),
      ...presets.map((p, i) => el('option', { value: String(i), text: p.name })));
    $('preset').hidden = presets.length === 0;
    $('preset-none').hidden = presets.length > 0;
  }

  // Picking a preset overwrites the form; nothing is created until "Create session".
  $('preset').addEventListener('change', () => {
    const v = $('preset').value;
    $('preset').value = '';    // back to the placeholder: the menu is an action, not a state
    const p = v === '' ? null : presets[Number(v)];
    if (!p) return;
    $('title').value = p.title;
    const size = String(p.size);
    if (![...$('size').options].some((o) => o.value === size)) {
      $('size').append(el('option', { value: size, text: `${p.size}×${p.size}` }));
    }
    $('size').value = size;
    syncCenterFree();
    $('center-free').checked = !!p.center_free;
    $('targets').value = p.targets.join('\n');
    $('sound').checked = !!p.sound;
    $('create-error').textContent = '';
  });

  // "presets/<slug>.json": lowercase title, runs of non-alphanumerics -> "-".
  function presetFileName(title) {
    const slug = title.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-+|-+$/g, '');
    return `presets/${slug || 'preset'}.json`;
  }

  // Toggle the export row below a session row.
  async function togglePresetExport(s, tr, button) {
    const next = tr.nextElementSibling;
    if (next && next.classList.contains('export')) { next.remove(); button.setAttribute('aria-expanded', 'false'); return; }
    button.disabled = true;
    try {
      const p = await api('preset', { query: { id: s.id } });
      const json = JSON.stringify({ title: p.title, size: p.size, targets: p.targets, sound: p.sound,
                                    center_free: p.center_free }, null, 2);
      const area = el('textarea', { readOnly: true, spellcheck: false, value: json });
      area.setAttribute('aria-label', `Preset JSON for ${s.title}`);
      const status = el('span', { class: 'hint', role: 'status' });
      const copy = el('button', { type: 'button', text: 'Copy' });
      copy.addEventListener('click', () => copyField(area, status, 'Copied! Save it as a file to make a preset. 🍯'));
      const hint = el('p', { class: 'hint' }, 'Save as ', el('code', { text: presetFileName(p.title) }),
                      ' in the preset directory, and it shows up in the Preset menu after a reload.');
      tr.after(el('tr', { class: 'export' }, el('td', { colSpan: 6 }, area, el('div', { class: 'row' }, copy, status), hint)));
      button.setAttribute('aria-expanded', 'true');
    } catch (e) {
      $('list-error').textContent = e.message;
    } finally {
      button.disabled = false;
    }
  }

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
      const exp = el('button', { type: 'button', class: 'secondary', text: 'Preset', title: 'Show this session as preset JSON' });
      exp.setAttribute('aria-expanded', 'false');
      const tr = el('tr', {},
        el('td', { text: s.title }),
        el('td', { class: 'size', text: `${s.size}×${s.size}` + (s.center_free ? ' 🐝' : ''),
                   title: s.center_free ? 'center cell always FREE' : '' }),
        el('td', { class: 'created', text: isoLocal(s.created) }),
        el('td', { class: 'num', text: String(s.players) }),
        el('td', {}, el('a', { href: s.url, target: '_blank', rel: 'noopener', text: s.id })),
        el('td', { class: 'actions' }, exp, ' ', del));
      exp.addEventListener('click', () => togglePresetExport(s, tr, exp));
      return tr;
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

  loadInfo().then(loadPresets);    // sizes first, so a preset's size option exists
  refresh();
})();
