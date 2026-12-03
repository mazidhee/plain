/* Plain prototype kit: the behaviour the design directions share.
   It owns no look. Every element it creates carries a kit-* class that each direction styles:
   .kit-toast, .kit-menu/.kit-mi, .kit-pop, .kit-scrim/.kit-sheet, .kit-ph, .kit-ghost(.lift), .kit-over,
   .kit-tip, .kit-table, and the chart's .kc-* classes. Colours come from CSS variables the page defines:
   chart series --s1 --s2 --s3; label hues --hue-1 --hue-2 --hue-3 --hue-accent --hue-ochre --hue-slate --hue-green.
   Load after shared/plain-data.js. */
(() => {
const P = window.PLAIN;
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const params = new URLSearchParams(location.search);
const Kit = { P, $, $$, esc, params };
const agentOf = id => P.agents.find(a => a.id === id);
Kit.agentName = id => id === 'me' ? 'You' : id === 'tide' ? 'Tide' : (agentOf(id) || { name: id }).name;
Kit.initial = id => id === 'me' ? P.owner.initials : Kit.agentName(id)[0];
Kit.isAgent = id => !!agentOf(id);

/* ── Icons: one 16px stroke set; stroke width follows --icon-stroke ── */
const I = {
  search: '<circle cx="7" cy="7" r="4.25"/><path d="M10.2 10.2l3.3 3.3"/>',
  chat: '<path d="M4.5 2.75h7a2 2 0 0 1 2 2v4.5a2 2 0 0 1-2 2H7.75L4.5 13.75v-2.5a2 2 0 0 1-2-2v-4.5a2 2 0 0 1 2-2z"/>',
  today: '<circle cx="8" cy="8" r="3"/><path d="M8 1.75v1.5M8 12.75v1.5M1.75 8h1.5M12.75 8h1.5M3.6 3.6l1.05 1.05M11.35 11.35l1.05 1.05M3.6 12.4l1.05-1.05M11.35 4.65l1.05-1.05"/>',
  calendar: '<rect x="2.5" y="3.25" width="11" height="10.25" rx="2"/><path d="M2.5 6.75h11M5.5 1.75v3M10.5 1.75v3"/>',
  tasks: '<rect x="2.5" y="2.5" width="11" height="11" rx="2.5"/><path d="M5.5 8.25l1.75 1.75 3.5-4"/>',
  board: '<rect x="2" y="2.75" width="3.5" height="10.5" rx="1"/><rect x="6.25" y="2.75" width="3.5" height="7" rx="1"/><rect x="10.5" y="2.75" width="3.5" height="8.75" rx="1"/>',
  list: '<path d="M5.5 4h8M5.5 8h8M5.5 12h8"/><circle cx="2.75" cy="4" r=".6"/><circle cx="2.75" cy="8" r=".6"/><circle cx="2.75" cy="12" r=".6"/>',
  inbox: '<path d="M2.5 9l1.6-5a1 1 0 0 1 .95-.7h5.9a1 1 0 0 1 .95.7l1.6 5v3.5a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1zM2.5 9h3l1 1.5h3l1-1.5h3"/>',
  settings: '<path d="M2.5 5h6.5M12 5h1.5M2.5 11H4M7 11h6.5"/><circle cx="10.5" cy="5" r="1.5"/><circle cx="5.5" cy="11" r="1.5"/>',
  plus: '<path d="M8 3v10M3 8h10"/>',
  check: '<path d="M3.5 8.5l3 3 6-7"/>',
  x: '<path d="M4 4l8 8M12 4l-8 8"/>',
  chevd: '<path d="M4.5 6.5L8 10l3.5-3.5"/>',
  chevr: '<path d="M6.5 4.5L10 8l-3.5 3.5"/>',
  more: '<circle cx="3.75" cy="8" r=".9"/><circle cx="8" cy="8" r=".9"/><circle cx="12.25" cy="8" r=".9"/>',
  mail: '<rect x="2.25" y="3.5" width="11.5" height="9" rx="1.75"/><path d="M2.75 4.75L8 8.75l5.25-4"/>',
  whatsapp: '<path d="M8 2.25a5.75 5.75 0 0 0-4.98 8.62L2.25 13.75l2.95-.75A5.75 5.75 0 1 0 8 2.25z"/><path d="M6.1 5.6c.2-.3.5-.3.7 0l.5.95c.1.2 0 .45-.15.6l-.3.3c.35.75.95 1.35 1.7 1.7l.3-.3c.15-.15.4-.25.6-.15l.95.5c.3.2.3.5 0 .7-.5.45-1.15.6-1.75.3A5.3 5.3 0 0 1 5.8 7.35c-.3-.6-.15-1.25.3-1.75z"/>',
  teams: '<rect x="2.25" y="4" width="8" height="8" rx="1.5"/><path d="M4.75 6.5h3M6.25 6.5v3.5M10.25 6h2.25a1.25 1.25 0 0 1 1.25 1.25V10a2 2 0 0 1-2 2h-1.5"/><circle cx="11.75" cy="3.75" r="1.25"/>',
  tide: '<path d="M1.5 7.5c1.6 0 1.6-1.5 3.25-1.5S6.4 7.5 8 7.5s1.6-1.5 3.25-1.5S12.9 7.5 14.5 7.5M1.5 11c1.6 0 1.6-1.5 3.25-1.5S6.4 11 8 11s1.6-1.5 3.25-1.5S12.9 11 14.5 11"/>',
  things: '<rect x="2.5" y="2.5" width="11" height="11" rx="3"/><path d="M5.25 8l2 2 3.5-4.25"/>',
  clock: '<circle cx="8" cy="8" r="5.75"/><path d="M8 4.75V8l2.25 1.5"/>',
  flag: '<path d="M3.5 14V2.75M3.5 3h8l-1.75 3 1.75 3h-8"/>',
  play: '<path d="M5 3.25v9.5l7.5-4.75z"/>',
  pause: '<path d="M5.5 3.5v9M10.5 3.5v9"/>',
  ext: '<path d="M9 2.75h4.25V7M13.25 2.75L7.5 8.5M11.25 9.5v3.75H2.75V4.75H6.5"/>',
  undo: '<path d="M5.5 4L3 6.5 5.5 9M3 6.5h6.5a3.5 3.5 0 0 1 0 7H7"/>',
  send: '<path d="M8 13V3M4 7l4-4 4 4"/>',
  attach: '<path d="M13 7.5l-5 5a3 3 0 0 1-4.25-4.25l5.5-5.5a2 2 0 0 1 2.8 2.8L6.6 11a1 1 0 0 1-1.4-1.4l4.6-4.6"/>',
  mic: '<rect x="6" y="2" width="4" height="7.5" rx="2"/><path d="M3.5 8a4.5 4.5 0 0 0 9 0M8 12.5V14"/>',
  filter: '<path d="M2.5 4h11M4.75 8h6.5M7 12h2"/>',
  sun: '<circle cx="8" cy="8" r="2.75"/><path d="M8 1.75v1.5M8 12.75v1.5M1.75 8h1.5M12.75 8h1.5M3.6 3.6l1 1M11.4 11.4l1 1M3.6 12.4l1-1M11.4 4.6l1-1"/>',
  moon: '<path d="M13 9.6A5.5 5.5 0 1 1 6.4 3a4.4 4.4 0 0 0 6.6 6.6z"/>',
  bell: '<path d="M4 11V7a4 4 0 0 1 8 0v4l1 1.5H3zM6.5 14h3"/>',
  user: '<circle cx="8" cy="5.5" r="2.75"/><path d="M2.75 13.75a5.25 5.25 0 0 1 10.5 0"/>',
  hand: '<path d="M2.5 8h7.5M7 4.75L10.25 8 7 11.25M13.25 3v10"/>',
  plan: '<rect x="2.5" y="3.25" width="11" height="10.25" rx="2"/><path d="M2.5 6.75h11M5.5 1.75v3M10.5 1.75v3M6 10.25h4M8 8.25v4"/>',
  focus: '<circle cx="8" cy="8" r="5.75"/><circle cx="8" cy="8" r="2.25"/>',
  chart: '<path d="M2.5 13.5h11M4.5 11V7M8 11V3.5M11.5 11V6"/>',
  table: '<rect x="2.5" y="3.5" width="11" height="9" rx="1.5"/><path d="M2.5 6.5h11M2.5 9.5h11M6.5 6.5v6"/>',
  share: '<path d="M8 2.5v8M5 5.5l3-3 3 3M3.5 8.5v4a1 1 0 0 0 1 1h7a1 1 0 0 0 1-1v-4"/>',
  link: '<path d="M6.75 9.25a2.5 2.5 0 0 0 3.5 0l2.25-2.25a2.5 2.5 0 0 0-3.5-3.5l-.75.75M9.25 6.75a2.5 2.5 0 0 0-3.5 0L3.5 9a2.5 2.5 0 0 0 3.5 3.5l.75-.75"/>',
  trash: '<path d="M3 4.5h10M6.5 4.5V3h3v1.5M4.5 4.5l.6 8.25a1 1 0 0 0 1 .95h3.8a1 1 0 0 0 1-.95l.6-8.25"/>',
  sidebar: '<rect x="2" y="3" width="12" height="10" rx="2"/><path d="M6 3v10"/>',
  edit: '<path d="M11 2.5l2.5 2.5L7 11.5H4.5V9zM3 14h10"/>',
  arrow: '<path d="M3 8h10M9 4l4 4-4 4"/>',
};
Kit.icon = (name, cls = '') => `<svg class="i ${cls}" viewBox="0 0 16 16" aria-hidden="true" style="width:var(--icon,16px);height:var(--icon,16px);flex:none;fill:none;stroke:currentColor;stroke-width:var(--icon-stroke,1.4);stroke-linecap:round;stroke-linejoin:round">${I[name] || ''}</svg>`;
/* Plain's ghost, filled (the menu-bar template shape) */
Kit.ghost = (size = 18) => `<svg viewBox="0 0 18 18" width="${size}" height="${size}" aria-hidden="true" style="flex:none"><path fill="currentColor" fill-rule="evenodd" d="M9 2c3.5 0 5.4 2.75 5.75 6.35.2 2.05.75 3.45 1.6 4.6.85 1.15.55 3.05-1.2 3.05H2.85c-1.75 0-2.05-1.9-1.2-3.05.85-1.15 1.4-2.55 1.6-4.6C3.6 4.75 5.5 2 9 2zM7 6.4c-.6 0-1 .72-1 1.6s.4 1.6 1 1.6 1-.72 1-1.6-.4-1.6-1-1.6zm4 0c-.6 0-1 .72-1 1.6s.4 1.6 1 1.6 1-.72 1-1.6-.4-1.6-1-1.6zM4.15 16c-.05-1.1.25-2.05.95-2.75l-.55-.5c-.85.85-1.25 2-1.2 3.25zm9.7 0c.05-1.1-.25-2.05-.95-2.75l.55-.5c.85.85 1.25 2 1.2 3.25z"/></svg>`;
Kit.sourceIcon = kind => Kit.icon({ mail: 'mail', whatsapp: 'whatsapp', teams: 'teams', tide: 'tide', things: 'things', plain: 'chat' }[kind] || 'things');
Kit.sourceName = s => s ? ({ mail: 'Mail', whatsapp: 'WhatsApp', teams: 'Teams', tide: 'Tide', things: 'Things', plain: 'Plain' }[s.kind] + (s.from ? ` · ${s.from}` : '')) : '';

/* ── Theme ── */
const root = document.documentElement;
const themeFns = [];
if (params.get('theme') === 'light' || params.get('theme') === 'dark') root.dataset.theme = params.get('theme');
Kit.theme = {
  isDark: () => root.dataset.theme ? root.dataset.theme === 'dark' : matchMedia('(prefers-color-scheme: dark)').matches,
  toggle() { root.dataset.theme = Kit.theme.isDark() ? 'light' : 'dark'; themeFns.forEach(f => f()); },
  onChange(f) { themeFns.push(f); },
};
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => themeFns.forEach(f => f()));

/* ── Router: #view or #view/arg; ?view=…&card=… seed the first route ── */
let routeFn = () => {};
const parse = h => { const [v, ...rest] = h.replace(/^#\/?/, '').split('/'); return { view: v || '', arg: rest.join('/') || '' }; };
Kit.route = {
  current: { view: '', arg: '' },
  start(fn, fallback = 'today') {
    routeFn = fn;
    let r = parse(location.hash);
    if (!r.view) {
      const v = params.get('view');
      r = { view: v || fallback, arg: params.get('card') ? params.get('card') : (params.get('arg') || '') };
      if (r.arg && r.view === 'tasks' && params.get('card')) r.arg = 'card/' + r.arg;
      history.replaceState(null, '', location.pathname + location.search + '#' + r.view + (r.arg ? '/' + r.arg : ''));
    }
    Kit.route.current = r; fn(r.view, r.arg);
    addEventListener('hashchange', () => { const n = parse(location.hash); Kit.route.current = n; routeFn(n.view, n.arg); });
  },
  go(view, arg = '') { const h = '#' + view + (arg ? '/' + arg : ''); if (location.hash === h) routeFn(view, arg); else location.hash = h; },
};
/* any element with data-go="view" or "view/arg" navigates */
document.addEventListener('click', e => {
  const g = e.target.closest('[data-go]'); if (!g) return;
  e.preventDefault(); Kit.closeAll(); const [v, ...a] = g.dataset.go.split('/'); Kit.route.go(v, a.join('/'));
});

/* ── Toast ── */
let toastEl, toastT;
Kit.toast = (msg, { undo, action, icon } = {}) => {
  if (!toastEl) { toastEl = document.createElement('div'); toastEl.className = 'kit-toast'; toastEl.setAttribute('role', 'status'); document.body.append(toastEl); }
  toastEl.innerHTML = `${icon ? Kit.icon(icon) : ''}<span class="kit-toast-msg">${msg}</span>` +
    (undo ? `<button class="kit-toast-act" data-k="undo">${Kit.icon('undo')}Undo</button>` : '') +
    (action ? `<button class="kit-toast-act" data-k="act">${esc(action.label)}</button>` : '');
  const b = toastEl.querySelector('[data-k="undo"]'); if (b) b.onclick = () => { undo(); hide(); };
  const a = toastEl.querySelector('[data-k="act"]'); if (a) a.onclick = () => { action.run(); hide(); };
  const hide = () => toastEl.classList.remove('on');
  requestAnimationFrame(() => toastEl.classList.add('on'));
  clearTimeout(toastT); toastT = setTimeout(hide, undo || action ? 6000 : 3800);
};

/* ── Menus ── items: {label, hint, kbd, checked, swatch, icon, run, disabled} | {sep:true} | {header:'…'} */
let openMenuEl = null;
Kit.closeAll = () => { if (openMenuEl) { openMenuEl.remove(); openMenuEl = null; } $$('.kit-pop').forEach(p => p.remove()); $$('[aria-expanded="true"][data-kit-anchor]').forEach(a => a.setAttribute('aria-expanded', 'false')); };
function place(el, anchor, align = 'start') {
  const r = anchor.getBoundingClientRect(), w = el.offsetWidth, h = el.offsetHeight;
  let x = align === 'end' ? r.right - w : r.left, y = r.bottom + 6;
  if (x + w > innerWidth - 8) x = innerWidth - w - 8; if (x < 8) x = 8;
  if (y + h > innerHeight - 8) y = Math.max(8, r.top - h - 6);
  el.style.left = x + 'px'; el.style.top = y + 'px';
}
Kit.menu = (anchor, items, { align = 'start', cls = '' } = {}) => {
  const wasOpen = openMenuEl && openMenuEl._anchor === anchor; Kit.closeAll(); if (wasOpen) return;
  const m = document.createElement('div'); m.className = 'kit-menu ' + cls; m.setAttribute('role', 'menu'); m._anchor = anchor;
  m.innerHTML = items.map((it, i) => it.sep ? '<hr>' : it.header ? `<div class="kit-mh">${esc(it.header)}</div>` :
    `<button class="kit-mi" role="menuitem" data-i="${i}" ${it.disabled ? 'disabled' : ''}>` +
    `<span class="kit-ck">${it.checked ? Kit.icon('check') : it.swatch ? `<i class="kit-sw" style="background:${it.swatch}"></i>` : it.icon ? Kit.icon(it.icon) : ''}</span>` +
    `<span class="kit-ml">${esc(it.label)}${it.sub ? `<small>${esc(it.sub)}</small>` : ''}</span>` +
    (it.kbd ? `<kbd>${esc(it.kbd)}</kbd>` : it.hint ? `<small class="kit-hint">${esc(it.hint)}</small>` : '') + '</button>').join('');
  document.body.append(m); place(m, anchor, align); requestAnimationFrame(() => m.classList.add('on'));
  anchor.setAttribute('aria-expanded', 'true'); anchor.dataset.kitAnchor = '';
  m.addEventListener('click', e => { const b = e.target.closest('.kit-mi'); if (!b) return; e.stopPropagation(); const it = items[+b.dataset.i]; Kit.closeAll(); it.run && it.run(); });
  const btns = $$('.kit-mi', m); let k = -1;
  m._key = e => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); k = (k + (e.key === 'ArrowDown' ? 1 : -1) + btns.length) % btns.length; btns.forEach((b, j) => b.classList.toggle('kb', j === k)); btns[k].focus(); }
  };
  openMenuEl = m; return m;
};
Kit.pop = (anchor, html, { align = 'start', cls = '' } = {}) => {
  Kit.closeAll();
  const p = document.createElement('div'); p.className = 'kit-pop ' + cls; p.innerHTML = html; p.setAttribute('role', 'dialog');
  document.body.append(p); place(p, anchor, align); requestAnimationFrame(() => p.classList.add('on'));
  return p;
};
document.addEventListener('pointerdown', e => {
  if (openMenuEl && !openMenuEl.contains(e.target) && !openMenuEl._anchor.contains(e.target)) Kit.closeAll();
  $$('.kit-pop').forEach(p => { if (!p.contains(e.target) && !e.target.closest('[data-kit-pop-anchor]')) p.remove(); });
});
document.addEventListener('keydown', e => {
  if (openMenuEl && openMenuEl._key) openMenuEl._key(e);
  if (e.key === 'Escape') { if (openMenuEl || $('.kit-pop')) { Kit.closeAll(); return; } if ($('.kit-sheet.on')) Kit.closeSheet(); }
});

/* ── Sheets: side panel or centred dialog over a scrim ── */
let sheetClose = null;
Kit.sheet = (html, { side = 'right', cls = '', onClose } = {}) => {
  Kit.closeSheet(true);
  const s = document.createElement('div'); s.className = 'kit-scrim'; document.body.append(s);
  const el = document.createElement('div'); el.className = `kit-sheet kit-${side} ${cls}`; el.setAttribute('role', 'dialog'); el.setAttribute('aria-modal', 'true');
  el.innerHTML = html; document.body.append(el);
  requestAnimationFrame(() => { s.classList.add('on'); el.classList.add('on'); });
  s.addEventListener('click', () => Kit.closeSheet());
  sheetClose = () => { onClose && onClose(); };
  return el;
};
Kit.closeSheet = (instant) => {
  const els = $$('.kit-scrim, .kit-sheet'); if (!els.length) return;
  const f = sheetClose; sheetClose = null;
  els.forEach(el => { el.classList.remove('on'); if (instant) el.remove(); else setTimeout(() => el.remove(), 380); });
  f && f();
};

/* ── Keyboard shortcuts: {'mod+k': fn, 'n': fn} ignoring typing ── */
Kit.keys = map => document.addEventListener('keydown', e => {
  const typing = e.target.closest('input, textarea, [contenteditable="true"], select');
  const k = (e.metaKey || e.ctrlKey ? 'mod+' : '') + (e.shiftKey && e.key.length > 1 ? 'shift+' : '') + e.key.toLowerCase();
  if (map[k] && (!typing || k.startsWith('mod+'))) { e.preventDefault(); map[k](e); }
});

/* ── Board data ── */
const B = P.board, subs = [];
const emit = () => subs.forEach(f => f());
const hueVar = h => `var(--hue-${h})`;
Kit.board = {
  lists: B.lists, areas: B.areas, cards: B.cards,
  on(f) { subs.push(f); }, emit,
  byId: id => B.cards.find(c => c.id === id),
  label: id => ({ id, name: (B.labels[id] || { name: id }).name, color: hueVar((B.labels[id] || { hue: 'slate' }).hue) }),
  labels: () => Object.keys(B.labels).map(id => Kit.board.label(id)),
  progress: c => c.checklist ? [c.checklist.filter(x => x[1]).length, c.checklist.length] : null,
  dueState: c => !c.due || c.done ? '' : c.due.urgent || c.due.days <= 0 ? 'urgent' : c.due.days <= 2 ? 'soon' : '',
  /* area: 'all' or an area id; filter: all | mine | agents | soon; q: text */
  visible({ area = 'all', filter = 'all', q = '' } = {}) {
    return B.cards.filter(c => (area === 'all' || c.area === area) &&
      (filter === 'all' || (filter === 'mine' && c.assignee === 'me') || (filter === 'agents' && Kit.isAgent(c.assignee)) ||
       (filter === 'soon' && c.due && !c.done && c.due.days <= 2)) &&
      (!q || c.title.toLowerCase().includes(q.toLowerCase())));
  },
  inList: (listId, opts) => Kit.board.visible(opts).filter(c => c.list === listId),
  move(id, list, beforeId) {
    const c = Kit.board.byId(id); if (!c) return;
    const from = c.list, i = B.cards.indexOf(c); B.cards.splice(i, 1);
    c.list = list; c.done = list === 'done';
    let j = beforeId ? B.cards.findIndex(x => x.id === beforeId) : -1;
    if (j < 0) { j = B.cards.length; for (let k = B.cards.length - 1; k >= 0; k--) if (B.cards[k].list === list) { j = k + 1; break; } }
    B.cards.splice(j, 0, c);
    if (from !== list) Kit.board.log(id, 'me', `Moved from ${listName(from)} to ${listName(list)}`);
    emit(); return { from, index: i };
  },
  restore(id, from, index) { const c = Kit.board.byId(id); B.cards.splice(B.cards.indexOf(c), 1); c.list = from; c.done = from === 'done'; B.cards.splice(index, 0, c); emit(); },
  complete(id, on = true) {
    const c = Kit.board.byId(id); const prev = { list: c.list, index: B.cards.indexOf(c) };
    if (on) { c._was = c.list; Kit.board.move(id, 'done'); } else Kit.board.move(id, c._was && c._was !== 'done' ? c._was : 'week');
    return prev;
  },
  /* "Pay Remita fri @school #money !" → title, due, assignee, labels, urgent */
  parse(text) {
    const out = { title: text, labels: [], assignee: 'me', due: null };
    out.title = text.replace(/@(\w+)/g, (m, a) => { if (Kit.isAgent(a.toLowerCase())) { out.assignee = a.toLowerCase(); return ''; } return m; })
      .replace(/#([\w-]+)/g, (m, l) => { const k = Object.keys(B.labels).find(id => id === l.toLowerCase() || B.labels[id].name.toLowerCase().replace(/\s/g, '') === l.toLowerCase()); if (k) { out.labels.push(k); return ''; } return m; })
      .replace(/\b(today|tonight|tomorrow|fri|friday|sat|saturday|sun|sunday|mon|monday|tue|tuesday)\b/i, m => {
        const d = { today: ['Today', 0], tonight: ['Today', 0], tomorrow: ['Fri 4 Dec', 1], fri: ['Fri 4 Dec', 1], friday: ['Fri 4 Dec', 1], sat: ['Sat 5 Dec', 2], saturday: ['Sat 5 Dec', 2], sun: ['Sun 6 Dec', 3], sunday: ['Sun 6 Dec', 3], mon: ['Mon 7 Dec', 4], monday: ['Mon 7 Dec', 4], tue: ['Tue 8 Dec', 5], tuesday: ['Tue 8 Dec', 5] }[m.toLowerCase()];
        out.due = { label: d[0], days: d[1] }; return ''; })
      .replace(/\s!(\s|$)/, () => { if (out.due) out.due.urgent = true; else out.due = { label: 'Today', days: 0, urgent: true }; return ' '; })
      .replace(/\s{2,}/g, ' ').trim();
    return out;
  },
  add(text, list = 'inbox', area) {
    const p = Kit.board.parse(text); if (!p.title) return null;
    const c = { id: 'n' + Date.now().toString(36), list, area: area && area !== 'all' ? area : (p.labels[0] && ['e459', 'e451', 'exam', 'money'].includes(p.labels[0]) ? 'school' : 'life'),
      title: p.title, labels: p.labels, assignee: p.assignee, due: p.due, source: { kind: 'plain' }, activity: [['me', 'Added it', P.now.time]] };
    let j = -1; for (let k = B.cards.length - 1; k >= 0; k--) if (B.cards[k].list === list) { j = k + 1; break; }
    B.cards.splice(j < 0 ? B.cards.length : j, 0, c);
    if (Kit.isAgent(c.assignee)) Kit.board.handTo(c.id, c.assignee); else emit();
    return c;
  },
  remove(id) { const c = Kit.board.byId(id), i = B.cards.indexOf(c); B.cards.splice(i, 1); emit(); return () => { B.cards.splice(i, 0, c); emit(); }; },
  log(id, who, text, extra = {}) { const c = Kit.board.byId(id); if (!c) return; (c.activity ||= []).push([who, text, P.now.time, extra]); },
  /* an agent works the card: steps arrive over a few seconds, then it needs your read */
  handTo(id, agent, onStep) {
    const c = Kit.board.byId(id); const prev = { assignee: c.assignee, agent: c.agent };
    c.assignee = agent; c.agent = { state: 'working', note: 'Reading the card and its checklist', progress: 0.12 };
    if (c.list === 'inbox' || c.list === 'week') c.list = 'doing';
    Kit.board.log(id, 'plain', `Handed this to ${Kit.agentName(agent)}`); emit(); onStep && onStep();
    const steps = {
      school: ['Opened the course in Tide and read the topics', 'Checked your calendar for free time', 'Drafted a study plan for this'],
      work: ['Searched Teams and Mail for the thread', 'Read the linked files in Drive', 'Drafted a reply for your read'],
      career: ['Read your CV and recent work', 'Looked up what the role asks for', 'Drafted a first pass'],
      plain: ['Read the card and where it came from', 'Checked what else is due this week', 'Drafted the next step'],
    }[agent] || ['Working on it'];
    steps.forEach((s, i) => setTimeout(() => {
      if (c.assignee !== agent) return;
      const last = i === steps.length - 1;
      Kit.board.log(id, agent, s, { live: !last });
      c.agent = last ? { state: 'needs', note: s.replace(/^Drafted/, 'Draft ready:').replace(/:? for your read$/, '') + ' · needs your read' } : { state: 'working', note: steps[i + 1] || s, progress: (i + 1) / steps.length };
      emit(); onStep && onStep();
    }, 1400 * (i + 1)));
    return () => { c.assignee = prev.assignee; c.agent = prev.agent; emit(); };
  },
  /* free slots for "Plan it", with the busy blocks that day for a mini timeline (hours as decimals) */
  slots(c) {
    const dur = c.checklist && c.checklist.length > 4 ? 1.5 : 0.75;
    const fmt = h => `${String(Math.floor(h)).padStart(2, '0')}:${String(Math.round((h % 1) * 60)).padStart(2, '0')}`;
    return [[4, 'Fri 4 Dec', 12.25], [4, 'Fri 4 Dec', 15.75], [5, 'Sat 5 Dec', 16.25], [6, 'Sun 6 Dec', 11]].map(([d, day, s]) => ({
      day, start: s, end: s + dur, label: `${day} · ${fmt(s)}–${fmt(s + dur)}`,
      why: { 4: s < 13 ? 'Between Rank sync and the past paper' : 'After the past paper, before mock interview 1', 5: 'After mock interview 2, nothing until 18:00', 6: 'Free morning before the weak-spots block' }[d],
      busy: P.week.blocks.filter(b => b.d === d).map(b => ({ s: b.s, e: b.e, t: b.t })),
    }));
  },
  plan(id, slot) { const c = Kit.board.byId(id); const prev = c.planned; c.planned = slot.label.replace(' Dec', ''); Kit.board.log(id, 'plain', 'Added to Calendar · Personal', { tool: `calendar.create_event · ${slot.label}` }); emit(); return () => { c.planned = prev; emit(); }; },
};
const listName = id => (B.lists.find(l => l.id === id) || { name: id }).name;
Kit.board.listName = listName;

/* ── Drag and drop for boards ──
   root: the scrolling board. Lists: [data-list="id"], each with a [data-cards] container of [data-card="id"].
   onDrop(cardId, listId, beforeId) after the drop animation; onOpen(cardId) on a plain click or Enter. */
Kit.dnd = (root, opts) => {
  /* safe to call on every render: the same root keeps one set of listeners and takes the newest callbacks */
  if (root._kitDnd) { root._kitDnd.opts = opts; return; }
  root._kitDnd = { opts };
  const onDrop = (...a) => root._kitDnd.opts.onDrop && root._kitDnd.opts.onDrop(...a);
  const onOpen = (...a) => root._kitDnd.opts.onOpen && root._kitDnd.opts.onOpen(...a);
  const ignore = opts.ignore || 'button, input, textarea, a, select, [data-nodrag]';
  let st = null;
  const cardsOf = l => l.matches('[data-cards]') ? l : l.querySelector('[data-cards]');
  const flip = (containers, mutate) => {
    const els = containers.flatMap(c => [...c.querySelectorAll(':scope > [data-card]')]);
    const before = new Map(els.map(e => [e, e.getBoundingClientRect().top]));
    mutate();
    els.forEach(e => { const d = before.get(e) - e.getBoundingClientRect().top; if (!d) return;
      e.style.transition = 'none'; e.style.transform = `translateY(${d}px)`;
      requestAnimationFrame(() => { e.style.transition = 'transform .18s cubic-bezier(.16,1,.3,1)'; e.style.transform = ''; }); });
  };
  root.addEventListener('pointerdown', e => {
    if (e.button !== 0) return;
    const card = e.target.closest('[data-card]'); if (!card || !root.contains(card) || e.target.closest(ignore)) return;
    st = { card, x0: e.clientX, y0: e.clientY, drag: false, id: card.dataset.card };
  });
  addEventListener('pointermove', e => {
    if (!st) return;
    if (!st.drag) {
      if (Math.hypot(e.clientX - st.x0, e.clientY - st.y0) < 5) return;
      const r = st.card.getBoundingClientRect();
      st.drag = true; st.dx = st.x0 - r.left; st.dy = st.y0 - r.top;
      const g = st.card.cloneNode(true); g.classList.add('kit-ghost'); g.removeAttribute('data-card');
      Object.assign(g.style, { width: r.width + 'px', left: '0px', top: '0px', transform: `translate(${r.left}px, ${r.top}px)` });
      document.body.append(g); requestAnimationFrame(() => g.classList.add('lift')); st.ghost = g;
      const ph = document.createElement('div'); ph.className = 'kit-ph'; ph.style.height = r.height + 'px'; st.ph = ph;
      st.card.after(ph); st.card.style.display = 'none'; document.body.classList.add('kit-dragging');
    }
    e.preventDefault();
    st.ghost.style.transform = `translate(${e.clientX - st.dx}px, ${e.clientY - st.dy}px)`;
    const under = document.elementFromPoint(e.clientX, e.clientY);
    const list = under && under.closest('[data-list]');
    $$('[data-list].kit-over', root).forEach(l => l !== list && l.classList.remove('kit-over'));
    if (list && root.contains(list)) {
      list.classList.add('kit-over');
      const box = cardsOf(list); if (box) {
        const sibs = [...box.querySelectorAll(':scope > [data-card]')].filter(c => c.style.display !== 'none');
        const next = sibs.find(c => { const r = c.getBoundingClientRect(); return e.clientY < r.top + r.height / 2; });
        if (st.ph.parentNode !== box || st.ph.nextElementSibling !== (next || null)) {
          const affected = [box, st.ph.parentNode].filter((v, i, a) => v && a.indexOf(v) === i);
          flip(affected, () => next ? box.insertBefore(st.ph, next) : box.append(st.ph));
        }
        const br = box.getBoundingClientRect();
        if (e.clientY > br.bottom - 40) box.scrollTop += 10; else if (e.clientY < br.top + 30) box.scrollTop -= 10;
      }
    }
    const rr = root.getBoundingClientRect();
    if (e.clientX > rr.right - 70) root.scrollLeft += 14; else if (e.clientX < rr.left + 50) root.scrollLeft -= 14;
  });
  const end = (cancel) => {
    if (!st) return; const s = st; st = null;
    if (!s.drag) return;
    const list = s.ph.closest('[data-list]');
    const nextCard = s.ph.nextElementSibling && s.ph.nextElementSibling.closest('[data-card]');
    const r = s.ph.getBoundingClientRect();
    s.ghost.classList.remove('lift');
    s.ghost.style.transition = 'transform .2s cubic-bezier(.16,1,.3,1), rotate .2s, scale .2s';
    s.ghost.style.transform = cancel ? s.ghost.style.transform : `translate(${r.left}px, ${r.top}px)`;
    $$('[data-list].kit-over').forEach(l => l.classList.remove('kit-over'));
    setTimeout(() => {
      s.ghost.remove(); document.body.classList.remove('kit-dragging');
      s.card.style.display = ''; s.ph.remove();
      if (!cancel && list) onDrop && onDrop(s.id, list.dataset.list, nextCard ? nextCard.dataset.card : null);
    }, 190);
  };
  addEventListener('pointerup', () => end(false));
  addEventListener('keydown', e => { if (e.key === 'Escape' && st && st.drag) end(true); });
  root.addEventListener('click', e => {
    const card = e.target.closest('[data-card]'); if (!card || e.target.closest(ignore)) return;
    onOpen && onOpen(card.dataset.card);
  });
  root.addEventListener('keydown', e => {
    const card = e.target.closest('[data-card]'); if (!card || e.target !== card) return;
    if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onOpen && onOpen(card.dataset.card); }
  });
};

/* ── Chart: study this week, stacked by course, planned as a dashed marker ──
   Marks follow the dataviz spec: 2px surface gap between stacked fills, 4px rounded top, dashed plan,
   one annotation, hover tooltip with every series, a table view. Series colours: --s1..--s3. */
Kit.chart = {
  legend() {
    return `<div class="kc-legend">${P.studyChart.series.map((s, i) => `<span><i style="background:var(--s${i + 1})"></i>${esc(s.name)}</span>`).join('')}<span><i class="kc-plan-key"></i>Planned</span></div>`;
  },
  table() {
    const C = P.studyChart, f = h => (Math.round(h * 10) / 10).toFixed(1).replace(/\.0$/, '') + ' h';
    return `<table class="kit-table"><thead><tr><th>Day</th>${C.series.map(s => `<th>${esc(s.name)}</th>`).join('')}<th>Done</th><th>Planned</th></tr></thead><tbody>` +
      C.rows.map((r, i) => { const t = C.series.reduce((a, s) => a + r[s.key], 0);
        return `<tr class="${r.future ? 'fut' : ''}"><td>${r.day}${r.partial ? ' (so far)' : ''}</td>${C.series.map(s => `<td>${r.future ? '–' : f(r[s.key])}</td>`).join('')}<td>${r.future ? '–' : f(t)}</td><td>${f(C.planned[i])}</td></tr>`; }).join('') + '</tbody></table>';
  },
  render(host, { width = 620, height = 220, bar = 34, annotate = true, gap = 2 } = {}) {
    const C = P.studyChart, keys = C.series.map(s => s.key);
    const W = width, H = height, L = 30, R = 8, T = 16, Bt = 26, max = 4;
    const iw = W - L - R, ih = H - T - Bt, step = iw / C.rows.length;
    const y = v => T + ih - v / max * ih, f = h => (Math.round(h * 10) / 10).toFixed(1).replace(/\.0$/, '') + ' h';
    let g = '';
    for (let v = 0; v <= max; v++) g += `<line class="${v ? 'kc-grid' : 'kc-base'}" x1="${L}" x2="${W - R}" y1="${y(v)}" y2="${y(v)}"/><text class="kc-axis" x="${L - 8}" y="${y(v) + 3.5}" text-anchor="end">${v}${v === max ? ' h' : ''}</text>`;
    let cols = '';
    C.rows.forEach((r, i) => {
      const cx = L + step * i + step / 2, x = cx - bar / 2; let acc = 0, segs = '';
      const present = keys.filter(k => r[k] > 0);
      keys.forEach((k, si) => {
        const v = r[k]; if (!v) return;
        const y0 = y(acc), y1 = y(acc + v); acc += v;
        const top = k === present[present.length - 1], hgt = Math.max(0, y0 - y1 - (acc - v > 0 ? gap : 0)), rr = top ? 4 : 0;
        segs += top ? `<path d="M${x},${y1 + hgt} V${y1 + rr} Q${x},${y1} ${x + rr},${y1} H${x + bar - rr} Q${x + bar},${y1} ${x + bar},${y1 + rr} V${y1 + hgt} Z" fill="var(--s${si + 1})"/>`
          : `<rect x="${x}" y="${y1}" width="${bar}" height="${hgt}" fill="var(--s${si + 1})"/>`;
      });
      const p = C.planned[i], today = i === 3;
      cols += `<g class="kc-col" data-i="${i}">${segs}<line class="kc-plan" x1="${x - 6}" x2="${x + bar + 6}" y1="${y(p)}" y2="${y(p)}"/>` +
        (r.future ? `<text class="kc-axis" x="${cx}" y="${y(p) - 6}" text-anchor="middle">${f(p)}</text>` : '') +
        (today ? `<text class="kc-lab" x="${cx}" y="${y(acc) - 6}" text-anchor="middle">${f(acc)}</text>` : '') +
        `<text class="kc-axis ${today ? 'kc-today' : ''}" x="${cx}" y="${H - 8}" text-anchor="middle">${r.day}</text>` +
        `<rect class="kc-hit" x="${cx - step / 2}" y="${T}" width="${step}" height="${ih + Bt}" fill="transparent"/></g>`;
    });
    const tx = L + step + step / 2;
    const ann = annotate ? `<text class="kc-ann" x="${tx}" y="${y(2.6)}" text-anchor="middle">IV block</text><text class="kc-ann" x="${tx}" y="${y(2.6) + 13}" text-anchor="middle">missed</text>` : '';
    host.classList.add('kc');
    host.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Study hours per day this week, stacked by course, with planned hours as dashes">${g}${cols}${ann}</svg><div class="kit-tip" role="tooltip"></div>`;
    host.style.position = 'relative';
    const tip = $('.kit-tip', host);
    $$('.kc-col', host).forEach(c => {
      c.addEventListener('mouseenter', () => {
        const i = +c.dataset.i, r = C.rows[i], tot = keys.reduce((a, k) => a + r[k], 0);
        $$('.kc-col', host).forEach(o => o.classList.toggle('kc-dim', o !== c));
        tip.innerHTML = `<b>${r.day}${r.partial ? ', so far' : ''}${r.future ? ', planned' : ''}</b>` +
          C.series.map((s, si) => `<div class="kt-r"><i style="background:var(--s${si + 1})"></i>${esc(s.name)}<span>${r.future ? '–' : f(r[s.key])}</span></div>`).join('') +
          `<div class="kt-r kt-tot">Done<span>${r.future ? '–' : f(tot)}</span></div><div class="kt-r">Planned<span>${f(C.planned[i])}</span></div>`;
        const hb = host.getBoundingClientRect(), cb = c.getBoundingClientRect();
        let left = cb.left - hb.left + cb.width / 2 + 22; if (left + 170 > hb.width) left = cb.left - hb.left + cb.width / 2 - 192;
        tip.style.left = left + 'px'; tip.style.top = '10px'; tip.classList.add('on');
      });
      c.addEventListener('mouseleave', () => { tip.classList.remove('on'); $$('.kc-col', host).forEach(o => o.classList.remove('kc-dim')); });
    });
  },
};

/* ── Small helpers ── */
Kit.timer = (el, start = 125) => { let s = start; const f = () => { s++; el.textContent = `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, '0')}s`; }; f(); return setInterval(f, 1000); };
Kit.fmtH = h => `${String(Math.floor(h)).padStart(2, '0')}:${String(Math.round((h % 1) * 60)).padStart(2, '0')}`;
Kit.toMin = t => { const [h, m] = t.split(':').map(Number); return h * 60 + m; };

window.Kit = Kit;
})();
