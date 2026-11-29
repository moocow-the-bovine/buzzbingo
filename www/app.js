// BuzzBingo player page (spec §4–§7). Vanilla ES2020, no build step (R-STACK-2/5).
// All user-supplied text goes through textContent, never innerHTML (R-NF-2).
'use strict';

(() => {
  const API = 'api.cgi';                       // relative URL (R-DEPLOY-1)
  const TOAST_MS = 6000;
  const BINGO_TOAST_MS = 12000;
  const BANNER_MS = 4000;
  const CALL_HILITE_MS = 4000;                 // R-HILITE-1
  const MAX_BACKOFF_MS = 30000;
  const FETCH_TIMEOUT_MS = 15000;
  const MUTE_KEY = 'buzzbingo:mute';

  const sid = new URLSearchParams(location.search).get('s') || '';
  const NAME_KEY = 'buzzbingo:' + sid;         // R-LOGIN-6

  const $ = (id) => document.getElementById(id);

  const state = {
    session: null,      // {title, size, sound, poll_ms}
    name: null,         // display name as returned by the server
    cells: [],          // [{text, free, called}]
    lines: 0,           // complete lines in the last server-confirmed board
    since: 0,           // poll cursor (D-35)
    inflight: 0,        // pending cell requests (of the current login)
    pending: new Map(), // index -> desired called state (optimistic)
    queue: Promise.resolve(),
    loginGen: 0,        // bumped on login/logout: stale queued requests are dropped
    boardSeq: 0,        // bumped on every local board change: stale poll boards are dropped
    newBoardBusy: false, // a "New board" request is queued or in flight (R-NEWB-5)
    hilite: new Map(),  // cell index -> timer of a running CALL highlight (R-HILITE)
    pollTimer: null,
    pollDelay: 2000,
    pollGen: 0,         // invalidates stale poll loops after switching players
    offlineToast: false,
  };

  // ---- small helpers --------------------------------------------------------

  class ApiError extends Error {
    constructor(status, message) { super(message); this.status = status; }
  }

  async function api(action, { method = 'GET', query = {}, body } = {}) {
    const params = new URLSearchParams({ action, ...query });
    // A stalled request must not stall polling or the cell queue forever: time it out.
    const abort = new AbortController();
    const timer = setTimeout(() => abort.abort(), FETCH_TIMEOUT_MS);
    const opts = { method, headers: {}, cache: 'no-store', signal: abort.signal };
    if (body !== undefined) {
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(body);
    }
    let res;
    let data = null;
    try {
      res = await fetch(`${API}?${params}`, opts);
      try { data = await res.json(); } catch (e) { /* not JSON */ }
    } catch (e) {
      throw new ApiError(0, abort.signal.aborted ? 'The hive is not answering (timeout).'
                                                 : 'The hive is unreachable (network error).');
    } finally {
      clearTimeout(timer);
    }
    if (res.ok && data === null) throw new ApiError(0, 'Bzzz, the hive mumbled (bad or truncated response).');
    if (!res.ok) throw new ApiError(res.status, (data && data.error) || `HTTP ${res.status}`);
    return data;
  }

  function el(tag, props = {}, ...children) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(props)) {
      if (k === 'class') node.className = v;
      else if (k === 'text') node.textContent = v;
      else if (k.startsWith('aria-') || k === 'role' || k === 'title') node.setAttribute(k, v);
      else node[k] = v;
    }
    for (const c of children) node.append(c);
    return node;
  }

  function show(view) {
    for (const v of ['view-loading', 'view-error', 'view-login', 'view-board']) $(v).hidden = v !== view;
    $('me').hidden = view !== 'view-board';
  }

  function showVersion(version) {    // R-VER-5
    if (!version) return;
    $('version').textContent = `BuzzBingo v${version}`;
    $('version').hidden = false;
  }

  function showError(text, retry = false) {
    stopPolling();
    $('error-text').textContent = text;
    $('retry').hidden = !retry;
    show('view-error');
  }

  // ---- toasts & banner -----------------------------------------------------

  function toast(text, kind = '') {
    const t = el('div', { class: 'toast' + (kind ? ' ' + kind : ''), text, role: 'status' });
    const close = () => t.remove();
    t.addEventListener('click', close);
    setTimeout(close, kind === 'bingo' ? BINGO_TOAST_MS : TOAST_MS);
    $('toasts').append(t);
    return t;
  }

  let bannerTimer = null;
  function celebrate() {
    const b = $('banner');
    b.hidden = false;
    clearTimeout(bannerTimer);
    bannerTimer = setTimeout(() => { b.hidden = true; }, BANNER_MS);
    playBuzz();
  }

  // ---- sound: the "spiralling buzz" (R-NOTIF-6, D-40) -----------------------

  const audio = { ctx: null };
  const isMuted = () => localStorage.getItem(MUTE_KEY) === '1';

  // Must be called from a user gesture (Play click, board click, mute toggle).
  function unlockAudio() {
    if (!state.session || !state.session.sound) return;
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    if (!audio.ctx) audio.ctx = new AC();
    if (audio.ctx.state === 'suspended') audio.ctx.resume().catch(() => {});
  }

  function playBuzz() {
    const ctx = audio.ctx;
    if (!state.session || !state.session.sound || isMuted() || !ctx || ctx.state !== 'running') return;
    const t0 = ctx.currentTime + 0.02;
    const dur = 1.6;
    const end = t0 + dur;

    // sawtooth sweeping up: the bee takes off
    const osc = ctx.createOscillator();
    osc.type = 'sawtooth';
    osc.frequency.setValueAtTime(110, t0);
    osc.frequency.exponentialRampToValueAtTime(880, end);

    // fast amplitude wobble: the buzz
    const buzz = ctx.createOscillator();
    buzz.frequency.setValueAtTime(28, t0);
    buzz.frequency.linearRampToValueAtTime(40, end);
    const buzzDepth = ctx.createGain();
    buzzDepth.gain.value = 0.35;
    const amp = ctx.createGain();
    amp.gain.value = 0.65;
    buzz.connect(buzzDepth).connect(amp.gain);

    // tame the sawtooth's harshness
    const lp = ctx.createBiquadFilter();
    lp.type = 'lowpass';
    lp.frequency.setValueAtTime(900, t0);
    lp.frequency.exponentialRampToValueAtTime(4200, end);

    // envelope: quick attack, hold, fade out
    const env = ctx.createGain();
    env.gain.setValueAtTime(0.0001, t0);
    env.gain.exponentialRampToValueAtTime(0.22, t0 + 0.08);
    env.gain.setValueAtTime(0.22, end - 0.35);
    env.gain.exponentialRampToValueAtTime(0.0001, end);

    osc.connect(lp).connect(amp).connect(env);
    const nodes = [osc, buzz];                     // sources: started and stopped
    const wires = [buzzDepth, amp, lp, env];       // everything else: disconnected at the end

    // the spiral: stereo panning that swirls faster as the pitch rises
    if (ctx.createStereoPanner) {
      const pan = ctx.createStereoPanner();
      const swirl = ctx.createOscillator();
      swirl.frequency.setValueAtTime(1.2, t0);
      swirl.frequency.exponentialRampToValueAtTime(11, end);
      const swirlDepth = ctx.createGain();
      swirlDepth.gain.value = 0.9;
      swirl.connect(swirlDepth).connect(pan.pan);
      env.connect(pan).connect(ctx.destination);
      nodes.push(swirl);
      wires.push(swirlDepth, pan);
    } else {
      env.connect(ctx.destination);
    }
    for (const n of nodes) { n.start(t0); n.stop(end + 0.05); }
    osc.onended = () => { for (const n of [...nodes, ...wires]) n.disconnect(); };
  }

  function renderMute() {
    const b = $('mute');
    b.hidden = !(state.session && state.session.sound);
    b.textContent = isMuted() ? '🔇' : '🔊';
    b.setAttribute('aria-pressed', String(!isMuted()));
  }

  // ---- board ----------------------------------------------------------------

  function countLines(cells, n) {
    const on = (r, c) => !!cells[r * n + c].called;
    const idx = [...Array(n).keys()];
    let lines = 0;
    for (const i of idx) {
      if (idx.every((j) => on(i, j))) lines++;   // row
      if (idx.every((j) => on(j, i))) lines++;   // column
    }
    if (idx.every((i) => on(i, i))) lines++;
    if (idx.every((i) => on(i, n - 1 - i))) lines++;
    return lines;
  }

  // The board keeps its cell buttons and updates them in place (R-RENDER-2), so markers
  // that were already there don't re-run their "dab" animation (W-1). The buttons are only
  // rebuilt when the board itself changes (other texts/FREE cells, other size).
  const boardKey = () => JSON.stringify([state.session.size, state.cells.map((c) => [c.text, !!c.free])]);
  let builtKey = null;

  function renderBoard() {
    if (boardKey() !== builtKey) buildBoard();
    else updateBoard();
  }

  function buildBoard() {
    clearHighlights();    // highlights belong to the old buttons (R-HILITE-4)
    const board = $('board');
    const focused = [...board.children].indexOf(document.activeElement);   // keep keyboard focus (D-41)
    board.style.setProperty('--n', state.session.size);
    board.replaceChildren(...state.cells.map((c, i) => {
      const btn = el('button', { type: 'button', class: 'cell' + (c.free ? ' free' : '') },
                     el('span', { class: 'label', text: c.free ? '🐝' : c.text }));
      if (c.free) {
        btn.disabled = true;
        btn.setAttribute('aria-label', 'FREE');
        btn.title = 'FREE';
      } else {
        btn.addEventListener('click', () => onCellClick(i));
        btn.addEventListener('animationend', (ev) => { if (ev.animationName === 'dab') btn.classList.remove('dab'); });
      }
      return btn;
    }));
    if (focused >= 0 && board.children[focused]) board.children[focused].focus();
    builtKey = boardKey();
    updateBoard(false);
    fitText();
  }

  // animate: play the dab on cells that become called now (never on a fresh build).
  function updateBoard(animate = true) {
    const buttons = $('board').children;
    state.cells.forEach((c, i) => {
      const btn = buttons[i];
      const called = state.pending.has(i) ? state.pending.get(i) : !!c.called;
      const was = btn.classList.contains('called');
      btn.classList.toggle('called', called);
      btn.classList.toggle('pending', state.pending.has(i));
      if (!c.free) btn.setAttribute('aria-pressed', String(called));
      if (!called) btn.classList.remove('dab');
      // (with reduced motion no animationend fires and `dab` lingers until un-call: harmless)
      else if (animate && !was && !c.free) btn.classList.add('dab');
    });
  }

  // ---- CALL highlight (R-HILITE-*, D-46) -----------------------------------------

  // Another player called `text`: if it's on our board, make that cell buzz for a while.
  // Each cell has its own timer, so quick CALLs stack; a repeat CALL restarts the buzz.
  function highlightTarget(text) {
    const i = state.cells.findIndex((c) => !c.free && c.text === text);
    const btn = i >= 0 ? $('board').children[i] : null;
    if (!btn) return;
    clearTimeout(state.hilite.get(i));
    btn.classList.remove('buzzed');
    void btn.offsetWidth;    // reflow, so re-adding the class restarts the animation
    btn.classList.add('buzzed');
    state.hilite.set(i, setTimeout(() => {
      btn.classList.remove('buzzed');
      state.hilite.delete(i);
    }, CALL_HILITE_MS));
  }

  function clearHighlights() {
    for (const timer of state.hilite.values()) clearTimeout(timer);
    state.hilite.clear();
    for (const btn of $('board').children) btn.classList.remove('buzzed');
  }

  // Shrink the font of cells whose text doesn't fit (long TARGETS). The longest word is
  // measured unbroken (width: min-content), so a long word shrinks the font instead of
  // being split mid-word; `overflow-wrap: anywhere` stays the last resort below 8 px.
  function fitText() {
    for (const cell of $('board').querySelectorAll('.cell:not(.free)')) {
      const label = cell.firstChild;
      const cs = getComputedStyle(cell);
      const inner = cell.getBoundingClientRect().width - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight);
      const longestWord = () => {
        label.style.width = 'min-content';
        label.style.overflowWrap = 'normal';    // `anywhere` would shrink min-content to one letter
        label.style.hyphens = 'manual';         // whole words, not hyphenated pieces
        const w = label.getBoundingClientRect().width;
        label.style.width = label.style.overflowWrap = label.style.hyphens = '';
        return w;
      };
      label.style.fontSize = '';
      let size = parseFloat(cs.fontSize);
      while ((label.scrollHeight > cell.clientHeight * 0.9 || longestWord() > inner) && size > 8) {
        size -= 0.5;
        label.style.fontSize = size + 'px';
      }
    }
  }

  function renderPlayers(players) {
    $('players').replaceChildren(...players.map((p) => el('li', {
      class: (p.name === state.name ? 'me' : '') + (p.bingo ? ' bingo' : ''),
      text: p.name + (p.bingo ? ' 🎉' : ''),
    })));
  }

  // Optimistic toggle (R-PLAY-4); requests are serialized so they reach the server in order.
  function onCellClick(i) {
    unlockAudio();
    if (state.newBoardBusy) return;    // the board is about to be replaced
    const cur = state.pending.has(i) ? state.pending.get(i) : state.cells[i].called;
    const want = !cur;
    const gen = state.loginGen;      // the player who clicked, not whoever is logged in later
    const name = state.name;
    state.pending.set(i, want);
    state.boardSeq++;
    renderBoard();
    state.inflight++;
    state.queue = state.queue.then(async () => {
      if (gen !== state.loginGen) return;   // player switched before this request was sent
      try {
        const res = await api('cell', {
          method: 'POST',
          body: { s: sid, name, index: i, called: want },
        });
        if (gen !== state.loginGen) return;
        if (state.pending.get(i) === want) state.pending.delete(i);
        state.cells = res.cells;
        state.boardSeq++;
        if (res.bingo_lines > state.lines) celebrate();   // own BINGO (R-BINGO-5)
        state.lines = res.bingo_lines;
      } catch (e) {
        if (gen !== state.loginGen) return;
        if (state.pending.get(i) === want) state.pending.delete(i);
        state.boardSeq++;
        // Only a 404 (session or player gone) ends the game; a 400 here is a
        // rejected click (e.g. FREE cell): revert and toast (R-PLAY-4).
        if (e.status === 404) return handleGone(e);
        toast(`Bzzzt, that didn't stick: ${e.message}`, 'error');
      } finally {
        if (gen === state.loginGen) {
          state.inflight--;
          if (state.name) renderBoard();
        }
      }
    });
  }

  // ---- new board (R-NEWB-*) -------------------------------------------------------

  function setNewBoardBusy(busy) {
    state.newBoardBusy = busy;
    $('newboard').disabled = busy;
  }

  // Queued behind pending cell requests, so earlier clicks reach the server first.
  function requestNewBoard() {
    const gen = state.loginGen;
    const name = state.name;
    setNewBoardBusy(true);
    state.inflight++;
    state.queue = state.queue.then(async () => {
      try {
        if (gen !== state.loginGen) return;    // inside try: the finally must reset the busy flag
        const res = await api('newboard', { method: 'POST', body: { s: sid, name } });
        if (gen !== state.loginGen) return;
        state.pending.clear();
        state.cells = res.board.cells;
        state.lines = res.bingo_lines;    // no celebration for a fresh board (R-NEWB-4)
        state.boardSeq++;
        renderBoard();
        toast('Fresh honeycomb! 🐝');
      } catch (e) {
        if (gen !== state.loginGen) return;
        if (e.status === 404) return handleGone(e);
        toast(`Bzzzt, no new board: ${e.message}`, 'error');
      } finally {
        if (gen === state.loginGen) state.inflight--;
        setNewBoardBusy(false);
      }
    });
  }

  // ---- polling (R-NOTIF-1, R-NOTIF-7) ------------------------------------------

  function stopPolling() {
    state.pollGen++;
    clearTimeout(state.pollTimer);
    state.pollTimer = null;
  }

  function startPolling() {
    stopPolling();
    state.pollDelay = state.session.poll_ms || 2000;
    const gen = state.pollGen;
    const tick = async () => {
      try {
        const seq = state.boardSeq;   // board state this poll's answer may overwrite
        const data = await api('poll', { query: { s: sid, name: state.name, since: state.since } });
        if (gen !== state.pollGen) return;
        state.since = data.now;
        state.pollDelay = state.session.poll_ms || 2000;
        if (state.offlineToast) { state.offlineToast = false; toast('Back in the hive. 🐝'); }
        renderPlayers(data.players);
        // Multi-tab sync, unless a local change happened meanwhile (the poll's board may predate it).
        if (state.inflight === 0 && state.pending.size === 0 && seq === state.boardSeq) {
          // compare texts and FREE flags too: another tab may have got a new board (R-NEWB-6)
          const changed = data.cells.length !== state.cells.length
            || data.cells.some((c, i) => c.called !== state.cells[i].called
                                      || c.text !== state.cells[i].text || c.free !== state.cells[i].free);
          state.cells = data.cells;
          state.lines = countLines(state.cells, state.session.size);
          if (changed) renderBoard();
        }
        for (const ev of data.events) handleEvent(ev);
      } catch (e) {
        if (gen !== state.pollGen) return;
        if (e.status === 404 || e.status === 400) return handleGone(e);
        state.pollDelay = Math.min(state.pollDelay * 2, MAX_BACKOFF_MS);
        if (!state.offlineToast) { state.offlineToast = true; toast(`Connection trouble, retrying… (${e.message})`, 'error'); }
      }
      if (gen === state.pollGen) state.pollTimer = setTimeout(tick, state.pollDelay);
    };
    state.pollTimer = setTimeout(tick, state.pollDelay);
  }

  // Own CALL/JOIN/BINGO events are skipped (R-NOTIF-2): the own BINGO is
  // celebrated straight from the cell response, including the sound.
  function handleEvent(ev) {
    if (ev.user === state.name) return;
    if (ev.type === 'join') toast(`${ev.user} joined the hive`);
    else if (ev.type === 'call') { toast(`${ev.user} called: ${ev.text}`); highlightTarget(ev.text); }
    else if (ev.type === 'bingo') { toast(`${ev.user}: BINGO!`, 'bingo'); playBuzz(); }
  }

  // 404/400 from the API: session deleted, or our player/name is no longer valid.
  function handleGone(e) {
    stopPolling();
    // Session-404 vs player-404 by message text: see lib/BuzzBingo/App.pm (_session_row).
    if (/No such session/i.test(e.message)) return showError(e.message);
    forgetPlayer(e.message);
  }

  // ---- login (R-LOGIN-*) -----------------------------------------------------

  function forgetPlayer(message = '') {
    stopPolling();
    localStorage.removeItem(NAME_KEY);
    state.name = null;
    state.loginGen++;          // drop queued/in-flight cell requests of the old player
    state.inflight = 0;
    state.pending.clear();
    setNewBoardBusy(false);
    clearHighlights();
    $('login-error').textContent = message;
    show('view-login');
    $('name').focus();
  }

  async function login(name, auto) {
    $('play').disabled = true;
    try {
      const data = await api('login', { method: 'POST', body: { s: sid, name } });
      state.name = data.name;
      state.cells = data.board.cells;
      state.lines = countLines(state.cells, data.board.size);
      state.since = data.now;
      state.loginGen++;
      state.inflight = 0;
      state.boardSeq++;
      builtKey = null;           // a fresh login always rebuilds (no dab animations)
      state.pending.clear();
      localStorage.setItem(NAME_KEY, data.name);
      $('me-name').textContent = data.name;
      $('login-error').textContent = '';
      show('view-board');
      renderMute();
      renderBoard();
      renderPlayers([{ name: data.name, bingo: state.lines > 0 }]);
      startPolling();
    } catch (e) {
      if (e.status === 404 && /No such session/i.test(e.message)) return showError(e.message);
      if (auto && (e.status === 400 || e.status === 404)) return forgetPlayer('');
      if (auto) return showError(e.message, true);
      $('login-error').textContent = e.message;
      show('view-login');
    } finally {
      $('play').disabled = false;
    }
  }

  // ---- bootstrap ----------------------------------------------------------------

  async function boot() {
    show('view-loading');
    if (!/^[a-z0-9]{1,64}$/.test(sid)) {
      return showError('This link has no (valid) session in it. Ask your admin for a fresh link.');
    }
    try {
      state.session = await api('session', { query: { s: sid } });
    } catch (e) {
      return showError(e.message, e.status !== 404);
    }
    $('title').textContent = state.session.title;
    showVersion(state.session.version);
    document.title = `${state.session.title} · BuzzBingo`;
    const stored = localStorage.getItem(NAME_KEY);
    if (stored) {
      login(stored, true);
    } else {
      show('view-login');
      $('name').focus();
    }
  }

  $('login-form').addEventListener('submit', (ev) => {
    ev.preventDefault();
    unlockAudio();
    const name = $('name').value.trim();
    if (!name) { $('login-error').textContent = 'Please enter a name. Even bees have names.'; return; }
    login(name, false);
  });

  $('switch').addEventListener('click', (ev) => {
    ev.preventDefault();
    $('name').value = '';
    forgetPlayer('');
  });

  $('newboard').addEventListener('click', () => {
    unlockAudio();
    if (state.newBoardBusy || !state.name) return;
    if (!confirm('Swap your board for a fresh one?\nAll your marks will be lost. Bzzz.')) return;
    requestNewBoard();
  });

  $('mute').addEventListener('click', () => {
    localStorage.setItem(MUTE_KEY, isMuted() ? '0' : '1');
    unlockAudio();
    renderMute();
  });

  $('banner').addEventListener('click', () => { $('banner').hidden = true; });
  $('retry').addEventListener('click', boot);

  let resizeTimer = null;
  window.addEventListener('resize', () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => { if (state.name) fitText(); }, 150);
  });

  boot();
})();
