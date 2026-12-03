/* Plain, faithful prototype. One script for both layouts:
   <body data-layout="claude"> (plain.html) and <body data-layout="notion"> (plain-notion.html).
   Thursday 3 December 2026, now 14:40. */
(() => {
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const LAYOUT = document.body.dataset.layout || 'claude';
const NOTION = LAYOUT === 'notion';

/* ── Icons: authored 24px line icons, 1.5 stroke ── */
const P = {
  plus: 'M12 5v14M5 12h14',
  search: 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4',
  sidebar: 'M4 5h16v14H4zM9 5v14',
  today: 'M6 3h9l4 4v14H6zM15 3v4h4M9 12h7M9 16h5',
  calendar: 'M4 6h16v14H4zM4 10h16M8 3v4M16 3v4',
  board: 'M4 4h5v16H4zM10.5 4h5v10h-5zM17 4h3v7h-3z',
  chevD: 'M6 9l6 6 6-6', chevR: 'M9 6l6 6-6 6', chevL: 'M15 6l-6 6 6 6',
  up: 'M12 19V5M6 11l6-6 6 6',
  mic: 'M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3zM5 11a7 7 0 0 0 14 0M12 18v3',
  copy: 'M9 9h11v11H9zM5 15H4V4h11v1',
  check: 'M5 12.5l4.5 4.5L19 7.5',
  retry: 'M4 12a8 8 0 1 0 2.4-5.7M4 4v4.5h4.5',
  x: 'M6 6l12 12M18 6L6 18',
  expand: 'M14 4h6v6M10 20H4v-6M20 4l-7 7M4 20l7-7',
  doc: 'M7 3h7l4 4v14H7zM14 3v4h4',
  tool: 'M14.5 6.5a4 4 0 0 0-5.3 5.3L4 17v3h3l5.2-5.2a4 4 0 0 0 5.3-5.3l-2.3 2.3-2.5-.5-.5-2.5z',
  people: 'M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM3 20c0-3.3 2.7-5.5 6-5.5s6 2.2 6 5.5M16 4.5a3.5 3.5 0 0 1 0 6.5M18 14.8c2 .7 3 2.5 3 5.2',
  sun: 'M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4',
  moon: 'M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z',
  status: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  clock: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  tag: 'M3 12V4h8l9 9-8 8zM7.5 7.5h.01',
  user: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21c0-4 3.6-6.5 8-6.5s8 2.5 8 6.5',
  filter: 'M4 6h16M7 12h10M10 18h4',
  sort: 'M7 4v16M3 16l4 4 4-4M17 20V4M13 8l4-4 4 4',
  dots: 'M5 12h.01M12 12h.01M19 12h.01',
  paperclip: 'M20 11.5l-8.2 8.2a5 5 0 0 1-7-7l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7l-8.5 8.5a1.7 1.7 0 0 1-2.4-2.4l7.8-7.8',
  mail: 'M3 6h18v12H3zM3 7l9 6 9-6',
  link: 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
  pen: 'M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4',
  book: 'M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2zM4 19V5',
  arrowR: 'M5 12h14M13 6l6 6-6 6',
  newchat: 'M12 20H5a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v7M16 19h6M19 16v6',
  home: 'M4 10l8-6 8 6v10H4zM10 20v-6h4v6',
};
const ic = (n, cls = '') => `<svg class="i ${cls}" viewBox="0 0 24 24" aria-hidden="true"><path d="${P[n]}"/></svg>`;

/* ── Data ── */
const AGENTS = [
  { id: 'plain', name: 'Plain', ini: 'P', thread: 'next4', state: 'idle' },
  { id: 'school', name: 'School', ini: 'S', thread: 'school', state: 'unread' },
  { id: 'work', name: 'Work', ini: 'W', thread: 'work', state: 'idle' },
  { id: 'career', name: 'Career', ini: 'C', thread: 'career', state: 'working' },
];
const RECENTS = [
  { id: 'remita', title: 'UNILAG registration fee' },
  { id: 'bridge', title: 'Bridge baseline assessment' },
  { id: 'brief', title: 'Morning brief' },
];

const THREADS = {
  next4: { agent: 'plain', title: 'Next four days', msgs: [
    { u: 'Plan the next four days around Monday’s ECN 459 test. The UNILAG fee is due Friday.' },
    { tool: { line: 'Read your calendar, Tide’s week and 9 to-dos', rows: [['Calendar', '14 events, Thu 3 to Mon 7 Dec'], ['Tide', 'ECN 459: 4 topics left · ECN 451 PS6 due Fri 17:00'], ['Things', '9 open to-dos, 2 due this week']] } },
    { ask: { agent: 'School', line: 'Asked School · done', quote: 'Revision plan ready: six blocks, 7.5 hours, weighted to instrumental variables because Tuesday’s block was missed. Sunday ends with the 2023 paper, timed.', go: 'c/school' } },
    { ai: [
      'Here’s the plan. Most of the weight goes on <b>instrumental variables</b>, since Tuesday’s block didn’t happen, and Sunday ends with a full timed paper so Monday morning is only a short review.',
      'Two things stay fixed. The registration fee goes first on Friday at 09:00, before anything else, because Remita closes at 23:59. The Rank sync at 11:00 stays where it is.',
    ] },
    { artifact: true },
    { ai: ['Nothing is on your calendar yet. Shall I add the six blocks?'] },
    { approve: true },
  ] },
  school: { agent: 'school', title: 'ECN 459 revision plan', msgs: [
    { u: 'Plain asked: build an ECN 459 plan for the test on Monday 7 December.' },
    { tool: { line: 'Read Tide: ECN 459 progress and missed blocks', rows: [['Done', 'OLS, heteroskedasticity'], ['Missed', 'Instrumental variables (Tue)'], ['Left', 'IV, panel data, past papers']] } },
    { ai: ['Revision plan ready: six blocks, 7.5 hours, weighted to instrumental variables. The 2023 paper goes on Sunday afternoon, timed, so you know where you stand before Monday.', 'I’ve handed it to Plain to place around your week.'] },
  ] },
  work: { agent: 'work', title: 'Rank onboarding notes', msgs: [
    { tool: { line: 'Transcribed the onboarding recording (52 min)', rows: [['Source', 'Teams recording, Tue 1 Dec'], ['Output', 'Notes, 6 action items']] } },
    { ai: ['Notes from Tuesday’s onboarding are ready. Three action items are yours: the metrics glossary, access to the Recon dashboard, and reviewing Kehinde’s PR #2 by 22:00 today.', 'Have a read when you can; I haven’t sent anything.'] },
  ] },
  career: { agent: 'career', title: 'BofA onboarding', working: true, msgs: [
    { u: 'Get the BofA onboarding approvals moving. Start date is Mon 14 Jun.' },
    { tool: { line: 'Read Veronica’s email and the onboarding portal', rows: [['Portal', '3 of 7 steps done'], ['Next', 'Right-to-work documents, background check']] } },
    { ai: ['Three of seven onboarding steps are done. I’m drafting the note to UNILAG asking for the exam exemption in writing, as Veronica advised.'] },
  ] },
  remita: { agent: 'plain', title: 'UNILAG registration fee', msgs: [
    { u: 'When does the registration fee close?' },
    { tool: { line: 'Searched Mail for “Remita”', rows: [['Found', 'UNILAG Bursary, Mon 30 Nov'], ['Deadline', 'Fri 4 Dec, 23:59']] } },
    { ai: ['Friday 4 December at 23:59. You need an RRR from the student portal first; I can’t generate it for you, so I’ve put it first on Friday at 09:00.'] },
  ] },
  bridge: { agent: 'plain', title: 'Bridge baseline assessment', msgs: [
    { ai: ['The Bridge Winter 26 baseline assessment is overdue since Tuesday. It takes about 40 minutes. Want it tonight after the gym, or Saturday morning?'] },
  ] },
  brief: { agent: 'plain', title: 'Morning brief', msgs: [
    { ai: ['Good morning. Today is lighter than it looks: one lecture, the stand-up and two study blocks. The brief is on Today.'] },
  ] },
};

const PLAN = [
  { day: 'Thursday 3 December', items: [['14:30 – 15:20', 'ECN 459 · Past paper 2024, Q1–4', 'Tide'], ['20:00 – 21:00', 'ECN 451 · Problem set 6', 'Tide · due Fri 17:00']] },
  { day: 'Friday 4 December', items: [['09:00 – 09:30', 'Pay the UNILAG fee on Remita', 'Closes 23:59', true], ['09:30 – 11:00', 'ECN 459 · Instrumental variables', 'Moved from Tuesday'], ['11:00 – 12:00', 'Rank sync', 'Teams', true]] },
  { day: 'Saturday 5 December', items: [['10:00 – 11:30', 'ECN 459 · Panel data', 'Tide']] },
  { day: 'Sunday 6 December', items: [['14:00 – 16:00', 'ECN 459 · 2023 paper, timed', 'Tide · full conditions']] },
  { day: 'Monday 7 December', items: [['08:00 – 08:30', 'ECN 459 · Short review', 'Formula sheet only'], ['10:00', 'ECN 459 test', 'Faculty Hall 2', true]] },
];

const TODAY = [
  ['07:30', 'Run, 5 km easy', true],
  ['09:00', 'ECN 451 lecture', true],
  ['10:45', 'ECN 459 · Heteroskedasticity', true, 'Tide'],
  ['12:00', 'Rank stand-up', true],
  ['14:30', 'ECN 459 · Past paper 2024, Q1–4', false, 'Tide · now', true],
  ['17:00', 'BofA onboarding forms', false, 'with Career'],
  ['18:30', 'Gym · Push', false],
  ['20:00', 'ECN 451 · Problem set 6', false, 'Tide'],
  ['21:15', 'Review Kehinde’s Recon PR #2', false, 'Rank'],
];

const STATUSES = [
  { id: 'todo', name: 'To do', tone: 'grey' },
  { id: 'doing', name: 'Plain is on it', tone: 'blue' },
  { id: 'you', name: 'Needs you', tone: 'orange' },
  { id: 'done', name: 'Done', tone: 'green' },
];
let CARDS = [
  { id: 'c1', t: 'ECN 451 · Problem set 6', s: 'todo', due: 'Fri 4 Dec', area: 'School' },
  { id: 'c2', t: 'ECN 459 · Panel data notes', s: 'todo', due: 'Sat 5 Dec', area: 'School' },
  { id: 'c3', t: 'Metrics glossary for Rank', s: 'todo', due: 'Tue 8 Dec', area: 'Rank' },
  { id: 'c4', t: 'Gym · Push', s: 'todo', due: 'Today', area: 'Health' },
  { id: 'c15', t: 'Pay the UNILAG registration fee', s: 'you', due: 'Fri 4 Dec', area: 'School', agent: 'P', why: 'Needs the RRR from the student portal' },
  { id: 'c6', t: 'Read the Rank onboarding notes', s: 'you', due: 'Today', area: 'Rank', agent: 'W' },
  { id: 'c7', t: 'Bridge baseline assessment', s: 'you', due: 'Overdue', area: 'Bridge' },
  { id: 'c8', t: 'BofA onboarding approvals', s: 'doing', due: '3 of 7', area: 'Career', agent: 'C' },
  { id: 'c9', t: 'ECN 459 revision plan', s: 'doing', due: 'Placing blocks', area: 'School', agent: 'P' },
  { id: 'c10', t: 'Rank onboarding notes', s: 'done', due: 'Thu 3 Dec', area: 'Rank', agent: 'W' },
  { id: 'c11', t: 'ECN 459 · Heteroskedasticity', s: 'done', due: 'Thu 3 Dec', area: 'School' },
];
const CHECKS = {
  c15: [['Generate the RRR on the student portal', false], ['Pay the fee on Remita', false], ['Save the receipt to Documents/UNILAG', false], ['Confirm registration shows as paid', false]],
};
const LOGS = {
  c15: [['Mon', 'Found the Bursary email: closes Fri 4 Dec, 23:59'], ['Tue', 'Tried the portal: RRR needs your login'], ['14:38', 'Placed on Friday 09:00 in the plan']],
};

/* Calendar: Mon 30 Nov → Sun 6 Dec. d=0..6, s/e hours. */
const WEEK = [
  { d: 0, s: 9, e: 10.5, t: 'ECN 459 lecture', k: 'blue', done: 1 }, { d: 0, s: 14, e: 17, t: 'Rank · Metrics deck', k: 'grey', done: 1 },
  { d: 1, s: 9, e: 10.5, t: 'ECN 451 lecture', k: 'blue', done: 1 }, { d: 1, s: 13, e: 17, t: 'Rank · Recon v1', k: 'grey', done: 1 }, { d: 1, s: 19, e: 20, t: 'Bridge cohort call', k: 'orange', done: 1 },
  { d: 2, s: 9, e: 10.5, t: 'ECN 459 lecture', k: 'blue', done: 1 }, { d: 2, s: 11, e: 12.5, t: 'ECN 451 · PS6 Q1–3', k: 'blue', done: 1 }, { d: 2, s: 14, e: 17, t: 'Rank · Analytics', k: 'grey', done: 1 },
  { d: 3, s: 7.5, e: 8.17, t: 'Run', k: 'green', done: 1 }, { d: 3, s: 9, e: 10.5, t: 'ECN 451 lecture', k: 'blue', done: 1 }, { d: 3, s: 10.75, e: 11.75, t: 'ECN 459 · Heterosk.', k: 'blue', done: 1 }, { d: 3, s: 12, e: 12.25, t: 'Rank stand-up', k: 'grey', done: 1 },
  { d: 3, s: 14.5, e: 15.33, t: 'ECN 459 · Past paper', k: 'blue' }, { d: 3, s: 17, e: 17.75, t: 'BofA forms', k: 'orange' }, { d: 3, s: 18.5, e: 19.5, t: 'Gym · Push', k: 'green' }, { d: 3, s: 20, e: 21, t: 'ECN 451 · PS6', k: 'blue' }, { d: 3, s: 21.25, e: 22, t: 'Review PR #2', k: 'grey' },
  { d: 4, s: 9, e: 9.5, t: 'Pay UNILAG fee', k: 'orange' }, { d: 4, s: 9.5, e: 11, t: 'ECN 459 · IV', k: 'blue', prop: 1 }, { d: 4, s: 11, e: 12, t: 'Rank sync', k: 'grey' },
  { d: 5, s: 10, e: 11.5, t: 'ECN 459 · Panel data', k: 'blue', prop: 1 }, { d: 5, s: 16, e: 17, t: 'Long run', k: 'green' },
  { d: 6, s: 14, e: 16, t: 'ECN 459 · 2023 paper', k: 'blue', prop: 1 },
];
const ALLDAY = [{ d: 4, t: 'Remita closes 23:59', k: 'orange' }];
const NOW_H = 14 + 40 / 60;

/* ── State ── */
const qs = new URLSearchParams(location.search);
const state = {
  thread: 'next4', page: 'today', panelOpen: false, collapsed: false, approved: false,
  model: 'Opus 5.5', listening: false, draft: '', open: {}, weekOff: 0, peekFull: false,
  todayDone: TODAY.map(t => t[2]), checks: JSON.parse(JSON.stringify(CHECKS)), asideOpen: true, copied: '', retrying: false,
};
const theme = qs.get('theme') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
document.documentElement.dataset.theme = theme;

/* ── Sidebar ── */
function navRow(go, icon, label, cur, extra = '') {
  const inner = `${icon}<span class="lbl">${label}</span>${extra}`;
  return cur ? `<div class="row on" aria-current="page">${inner}</div>` : `<a class="row" href="#${go}">${inner}</a>`;
}
function sidebar(route) {
  const activeThread = route.startsWith('c/') ? route.split('/')[1] : (NOTION ? state.thread : '');
  const isPage = p => route === p || (p === 'tasks' && route.startsWith('tasks'));
  const agentRows = AGENTS.map(a => {
    const st = a.state === 'working' ? '<span class="spin" aria-label="Working"></span>' : a.state === 'unread' && activeThread !== a.thread ? '<span class="dot" aria-label="Unread"></span>' : '';
    return navRow('c/' + a.thread, `<span class="ini">${a.ini}</span>`, a.name, activeThread === a.thread && (!NOTION || state.asideOpen), st);
  }).join('');
  const recents = RECENTS.map(r => navRow('c/' + r.id, '', `<span class="rec">${esc(r.title)}</span>`, activeThread === r.id && (!NOTION || state.asideOpen))).join('');
  const themeBtn = `<button class="iconbtn" data-act="theme" aria-label="Switch to ${theme === 'dark' ? 'light' : 'dark'}">${ic(document.documentElement.dataset.theme === 'dark' ? 'sun' : 'moon')}</button>`;
  if (NOTION) {
    return `<div class="side-top"><div class="ws"><span class="ws-ic">D</span><span class="lbl">Divine’s Plain</span></div><button class="iconbtn" data-act="collapse" aria-label="Collapse sidebar">${ic('sidebar')}</button></div>
    <div class="side-scroll">
      <button class="row" data-act="search">${ic('search')}<span class="lbl">Search</span></button>
      ${navRow('today', ic('home'), 'Today', isPage('today'))}
      ${navRow('calendar', ic('calendar'), 'Calendar', isPage('calendar'))}
      ${navRow('tasks', ic('board'), 'Tasks', isPage('tasks'))}
      <div class="sec">Agents</div>${agentRows}
      <div class="sec">Recents</div>${recents}
    </div>
    <button class="newchat-pill" data-act="newchat">${ic('newchat')}<span class="lbl">New chat</span><kbd class="lbl">⌘N</kbd></button>
    <div class="side-foot"><span class="acct-av">D</span><span class="acct-name"><b>Divine</b><span>Mac, Mail, Tide</span></span>${themeBtn}</div>`;
  }
  return `<div class="side-top"><span class="word">Plain</span><button class="iconbtn" data-act="collapse" aria-label="Collapse sidebar">${ic('sidebar')}</button></div>
  <div class="side-scroll">
    ${route === 'new' ? `<div class="row" aria-current="page"><span class="new-ic">${ic('plus')}</span><span class="lbl">New chat</span></div>` : navRow('new', `<span class="new-ic">${ic('plus')}</span>`, 'New chat', false)}
    <button class="row" data-act="search">${ic('search')}<span class="lbl">Search</span></button>
    <div style="height:8px"></div>
    ${navRow('today', ic('today'), 'Today', isPage('today'))}
    ${navRow('calendar', ic('calendar'), 'Calendar', isPage('calendar'))}
    ${navRow('tasks', ic('board'), 'Tasks', isPage('tasks'))}
    <div class="sec">Agents</div>${agentRows}
    <div class="sec">Recents</div>${recents}
  </div>
  <div class="side-foot"><span class="acct-av">D</span><span class="acct-name"><b>Divine</b><span>Claude plan</span></span>${themeBtn}</div>`;
}

/* ── Composer ── */
function composer(ph) {
  const hasText = state.draft.trim().length > 0;
  return `<div class="composer">
    <textarea rows="1" placeholder="${esc(ph)}" aria-label="Message">${esc(state.draft)}</textarea>
    <div class="comp-row">
      <button class="cbtn" data-act="attach" aria-label="Add files and context">${ic('plus')}</button>
      ${state.listening ? '<span class="listening">Listening…</span>' : ''}
      <span class="sp"></span>
      <button class="model" data-act="model">${esc(state.model)} ${NOTION ? '' : '<span>Adaptive</span>'}${ic('chevD')}</button>
      ${hasText ? `<button class="send" data-act="send" aria-label="Send">${ic('up')}</button>` : `<button class="cbtn mic ${state.listening ? 'on' : ''}" data-act="mic" aria-label="Dictate">${ic('mic')}</button>`}
    </div>
  </div>`;
}

/* ── Thread ── */
function threadHTML(id) {
  const th = THREADS[id];
  let h = '';
  th.msgs.forEach((m, i) => {
    const key = id + i;
    if (m.u) h += `<div class="msg-user"><div>${esc(m.u)}</div></div>`;
    if (m.tool) h += `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('tool')}<span>${esc(m.tool.line)}</span>${ic('chevR', 'chev')}</button>
      <div class="tool-body"><ul>${m.tool.rows.map(r => `<li><span>${esc(r[0])}</span><span>${esc(r[1])}</span></li>`).join('')}</ul></div></div>`;
    if (m.ask) h += `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('people')}<span>${esc(m.ask.line)}</span>${ic('chevR', 'chev')}</button>
      <div class="tool-body"><div class="quote">“${esc(m.ask.quote)}”</div><a class="lnk" href="#${m.ask.go}">Open the School chat</a></div></div>`;
    if (m.ai) h += `<div class="msg-ai">${m.ai.map(p => `<p>${p}</p>`).join('')}</div>`;
    if (m.artifact) { const shown = NOTION ? route === 'plan' : state.panelOpen; const inner = `<span class="tile">${ic('doc')}</span><span><b>Revision plan · Thu 3 – Mon 7 Dec</b><span>Plan · 6 blocks · ${shown ? 'open' : 'click to open'}</span></span>`; h += shown ? `<div class="artifact" aria-current="true">${inner}</div>` : `<button class="artifact" data-act="artifact">${inner}</button>`; }
    if (m.approve) h += state.approved
      ? `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('check', 'ok')}<span>Added 6 events to Calendar</span>${ic('chevR', 'chev')}</button><div class="tool-body"><ul>${PLAN.flatMap(d => d.items.filter(x => !x[3]).map(x => `<li><span>${d.day.split(' ')[0].slice(0, 3)}</span><span>${esc(x[0])} · ${esc(x[1])}</span></li>`)).join('')}</ul></div></div>`
      : `<div class="acts"><button class="btn-ink" data-act="approve">Add to calendar</button><button class="btn-line" data-act="change">Change something</button></div>`;
  });
  if (th.working) h += `<div class="typing" aria-label="Writing"><i></i><i></i><i></i></div>`;
  else if (state.retrying) h += `<div class="typing" aria-label="Writing"><i></i><i></i><i></i></div>`;
  else h += `<div class="msg-tools"><button class="iconbtn" data-act="copy" aria-label="${state.copied === id ? 'Copied' : 'Copy'}">${ic(state.copied === id ? 'check' : 'copy')}</button><button class="iconbtn" data-act="retry" aria-label="Retry">${ic('retry')}</button></div>`;
  return h;
}
function planHTML() {
  return `<h2 class="plan-title">Revision plan · Thu 3 – Mon 7 Dec</h2>
  <p class="plan-sum">Six blocks, 7.5 hours of ECN 459, weighted to instrumental variables. The fee and the Rank sync are fixed; greyed rows are already on your calendar.</p>
  ${PLAN.map(d => `<div class="plan-day"><h4>${d.day}</h4>${d.items.map(x => `<div class="plan-item ${x[3] ? 'fixed' : ''}"><span class="t">${x[0]}</span><span class="w">${esc(x[1])}<small>${esc(x[2])}</small></span></div>`).join('')}</div>`).join('')}`;
}

/* ── Screens ── */
function viewNew() {
  const h = new Date().getHours();
  return `<div class="topbar"><span class="sp"></span></div>
  <div class="home"><h1 class="greet">Good afternoon, Divine</h1>${composer('How can I help you today?')}
    <div class="chips">
      <button class="chip" data-act="chip" data-t="Plan tomorrow around the Rank sync">${ic('calendar')}Plan tomorrow</button>
      <button class="chip" data-act="chip" data-t="What needs me in my work mail?">${ic('mail')}Check mail</button>
      <button class="chip" data-act="chip" data-t="Quiz me on instrumental variables for ECN 459">${ic('book')}Revise ECN 459</button>
    </div></div>`;
}
function viewChat(id) {
  const th = THREADS[id];
  const panel = state.panelOpen && id === 'next4';
  return `<div class="topbar"><span class="crumb"><b>${esc(th.title)}</b>${ic('chevD')}</span><span class="sp"></span></div>
  <div class="chat-wrap"><div class="chat">
    <div class="thread"><div class="col">${threadHTML(id)}</div></div>
    <div class="dock"><div class="col">${composer('Reply to ' + AGENTS.find(a => a.id === th.agent).name + '…')}<div class="disclaim">Plain asks before it sends, pays or moves anything.</div></div></div>
  </div>
  ${panel ? `<section class="panel" aria-label="Revision plan"><div class="panel-head"><b>Revision plan</b><span>Plan</span>
    <button class="iconbtn" data-act="copyplan" aria-label="${state.copied === 'plan' ? 'Copied' : 'Copy plan'}">${ic(state.copied === 'plan' ? 'check' : 'copy')}</button>
    <button class="iconbtn" data-act="closepanel" aria-label="Close">${ic('x')}</button></div>
    <div class="panel-body">${planHTML()}</div></section>` : ''}
  </div>`;
}
function viewToday() {
  const rows = TODAY.map((t, i) => `<div class="todo ${state.todayDone[i] ? 'done' : ''} ${t[4] ? 'now' : ''}" role="checkbox" aria-checked="${state.todayDone[i]}" tabindex="0" data-act="tick" data-i="${i}">
    <span class="tm">${t[0]}</span><span class="cb">${ic('check')}</span><span class="tx">${esc(t[1])}${t[3] ? ` <small>· ${esc(t[3])}</small>` : ''}</span></div>`).join('');
  return `<div class="topbar"><span class="crumb">${ic('today')}<b>Today</b></span><span class="sp"></span><span class="meta">Written by Plain at 07:30 · updated 14:38</span>
    ${NOTION ? '' : `<button class="ghost" data-act="askplain">Ask Plain</button>`}</div>
  <div class="scroll">
    <div class="cover" role="img" aria-label="Théodore Rousseau, A River Landscape" style="background-image:url(../assets/paintings/437519.jpg)"></div>
    <div class="page-pad"><div class="page">
      <h1>Thursday, 3 December</h1>
      <div class="byline">Four days to the ECN 459 test · fee due tomorrow</div>
      <div class="prose">
        <p>The morning went to plan. You ran, sat the 451 lecture and got through heteroskedasticity in Tide, so the hard part of today is done.</p>
        <p>What’s left is one past paper now, the BofA forms at five, and Kehinde’s PR before ten. Tomorrow starts with the registration fee; it closes at midnight and needs the RRR first.</p>
      </div>
      <h2>The day</h2>
      ${rows}
      <h2>Needs you</h2>
      <div class="need"><span>Generate the RRR for the UNILAG fee. I can’t log in for you. <a class="lnk" href="#c/remita">Open</a></span></div>
      <div class="need"><span>Rank onboarding notes are ready to read. <a class="lnk" href="#c/work">Read</a></span></div>
      <div class="need"><span>The Bridge baseline assessment is two days overdue. <a class="lnk" href="#c/bridge">Pick a time</a></span></div>
      <div class="caption">Théodore Rousseau, A River Landscape, about 1845–50. The Met, public domain.</div>
    </div></div>
  </div>`;
}
function viewPlanPage() {
  return `<div class="topbar"><span class="crumb">${ic('doc')}<b>Revision plan</b></span><span class="sp"></span><span class="meta">Made by Plain with School · 14:38</span></div>
  <div class="scroll"><div class="page-pad"><div class="page" style="padding-top:40px">${planHTML()}
    ${state.approved ? `<p class="byline">${ic('check')} Added 6 events to Calendar</p>` : `<div class="acts"><button class="btn-ink" data-act="approve">Add to calendar</button><button class="btn-line" data-act="change">Change something</button></div>`}
  </div></div></div>`;
}
function viewTasks() {
  const q = (state.q || '').toLowerCase();
  const cols = STATUSES.map(s => {
    const cs = CARDS.filter(c => c.s === s.id && (!q || c.t.toLowerCase().includes(q)));
    return `<div class="colm" data-tone="${s.tone}" data-col="${s.id}">
      <div class="colm-h"><span class="pill" data-tone="${s.tone}">${s.name}</span><span class="n">${cs.length}</span></div>
      ${cs.map(c => `<div class="card ${s.id === 'doing' ? 'working' : ''}" draggable="true" data-card="${c.id}" tabindex="0" role="button">
        <b>${esc(c.t)}</b><span>${c.agent ? `<span class="ini">${c.agent}</span>` : ''}${esc(c.due)} · ${esc(c.area)}</span></div>`).join('')}
      <button class="add-row" data-act="addcard" data-col="${s.id}">${ic('plus')}New page</button>
    </div>`;
  }).join('');
  return `<div class="topbar"><span class="crumb">${ic('board')}<b>Tasks</b></span><span class="sp"></span><span class="meta">Synced with Things · 14:40</span></div>
  <div class="scroll" style="display:flex;flex-direction:column">
    <div class="db-head"><h1>Tasks</h1>
      <div class="db-bar"><span class="tab">${ic('board')}Board</span><span class="sp"></span>
        ${state.searching ? `<input class="db-search" placeholder="Type to search…" aria-label="Search tasks" value="${esc(state.q || '')}">` : `<button class="iconbtn" data-act="dbsearch" aria-label="Search">${ic('search')}</button>`}
        <button class="iconbtn" data-act="sort" aria-label="Sort">${ic('sort')}</button>
        <button class="btn-new" data-act="addcard" data-col="todo">${ic('plus')}New</button></div></div>
    <div class="board">${cols}</div>
  </div>`;
}
function peekHTML(id) {
  const c = CARDS.find(x => x.id === id); if (!c) return '';
  const s = STATUSES.find(x => x.id === c.s);
  const agent = c.agent ? AGENTS.find(a => a.ini === c.agent) : null;
  const checks = state.checks[id] || [];
  const log = LOGS[id] || [];
  return `<div class="scrim" data-act="closepeek"></div><aside class="peek ${state.peekFull ? 'full' : ''}" aria-label="${esc(c.t)}">
    <div class="peek-bar"><button class="iconbtn" data-act="closepeek" aria-label="Close">${ic('x')}</button>
      <button class="iconbtn" data-act="peekfull" aria-label="${state.peekFull ? 'Side peek' : 'Open wider'}">${ic('expand')}</button><span class="sp"></span>
      <button class="iconbtn" data-act="cardmenu" aria-label="More">${ic('dots')}</button></div>
    <div class="peek-body">
      <h1>${esc(c.t)}</h1>
      <div class="props">
        <div class="prop"><span class="k">${ic('status')}Status</span><button class="v" data-act="status" data-id="${c.id}"><span class="pill" data-tone="${s.tone}">${s.name}</span></button></div>
        <div class="prop"><span class="k">${ic('calendar')}Due</span><span class="v">${esc(c.due)}${c.id === 'c15' ? ', 23:59' : ''}</span></div>
        <div class="prop"><span class="k">${ic('user')}Agent</span><span class="v">${agent ? `<span class="ini">${agent.ini}</span>${agent.name}` : '<span style="color:var(--text-3)">Empty</span>'}</span></div>
        <div class="prop"><span class="k">${ic('tag')}Area</span><span class="v">${esc(c.area)}</span></div>
      </div>
      <div class="hr"></div>
      ${checks.length ? `<h3>Steps</h3>${checks.map((k, i) => `<div class="todo ${k[1] ? 'done' : ''}" role="checkbox" aria-checked="${k[1]}" tabindex="0" data-act="check" data-id="${id}" data-i="${i}"><span class="cb">${ic('check')}</span><span class="tx">${esc(k[0])}</span></div>`).join('')}` : `<p style="color:var(--text-3)">No steps yet.</p>`}
      ${log.length ? `<h3>What Plain did</h3><div class="log">${log.map(l => `<div><span>${l[0]}</span><span>${esc(l[1])}</span></div>`).join('')}</div>` : ''}
      <div class="peek-ask"><button class="btn-line" data-act="askcard" data-id="${id}">Ask Plain about this</button></div>
    </div></aside>`;
}
function viewCalendar() {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const base = 30 + state.weekOff * 7;
  const dateOf = i => { const n = base + i; return n > 30 ? n - 30 : n; };
  const monthOf = () => base + 6 > 30 ? 'December' : 'November';
  const cur = state.weekOff === 0;
  const H0 = 7, H1 = 24, HH = 48;
  const evs = cur ? WEEK : state.weekOff === 1 ? [{ d: 0, s: 8, e: 8.5, t: 'ECN 459 · Review', k: 'blue', prop: 1 }, { d: 0, s: 10, e: 12, t: 'ECN 459 test', k: 'blue' }, { d: 1, s: 11, e: 12, t: 'Rank sync', k: 'grey' }] : [];
  const cols = days.map((_, d) => `<div class="cal-col ${cur && d === 3 ? 'today' : ''}" style="height:${(H1 - H0) * HH}px">
    ${evs.filter(e => e.d === d).map(e => `<button class="ev ${(e.e - e.s) < 1 ? 'short' : ''} ${e.done ? 'done' : ''} ${e.prop ? 'proposed' : ''}" data-tone="${e.k}" data-act="ev" data-t="${esc(e.t)}" data-w="${fmt(e.s)}–${fmt(e.e)}" data-p="${e.prop ? 1 : ''}" style="top:${(e.s - H0) * HH + 1}px;height:${Math.max((e.e - e.s) * HH - 2, 18)}px"><b>${esc(e.t)}</b>${(e.e - e.s) >= 1 ? `<span>${fmt(e.s)}</span>` : ''}</button>`).join('')}
    ${cur && d === 3 ? `<div class="now-line" style="top:${(NOW_H - H0) * HH}px"></div>` : ''}
  </div>`).join('');
  return `<div class="cal">
    <div class="cal-head"><h1>${monthOf()} <span>2026</span></h1>
      ${cur ? `<span class="seg off">Today</span>` : `<button class="seg" data-act="weekto" data-v="0">Today</button>`}
      <button class="iconbtn" data-act="weekto" data-v="${state.weekOff - 1}" aria-label="Previous week">${ic('chevL')}</button>
      <button class="iconbtn" data-act="weekto" data-v="${state.weekOff + 1}" aria-label="Next week">${ic('chevR')}</button>
      <span class="sp"></span><span class="meta" style="font-size:13px;color:var(--text-3);margin-right:8px">Dashed: Plain’s proposals</span>
      <button class="seg" data-act="calview">Week ${ic('chevD')}</button></div>
    <div class="cal-days"><div></div>${days.map((d, i) => `<div class="${cur && i === 3 ? 'today' : ''}">${d} <em>${dateOf(i)}</em></div>`).join('')}</div>
    <div class="cal-allday"><div>all-day</div>${days.map((_, d) => `<div>${cur ? ALLDAY.filter(a => a.d === d).map(a => `<button class="ev allday" data-tone="${a.k}" data-act="ev" data-t="${esc(a.t)}" data-w="All day"><b>${esc(a.t)}</b></button>`).join('') : ''}</div>`).join('')}</div>
    <div class="cal-grid-wrap"><div class="cal-grid"><div class="cal-gut">${Array.from({ length: H1 - H0 }, (_, i) => `<div>${i === 0 ? '' : (H0 + i) + ':00'}</div>`).join('')}</div>${cols}</div></div>
  </div>`;
}
const fmt = h => { const hh = Math.floor(h), mm = Math.round((h - hh) * 60); return `${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}`; };

/* ── Notion-first: chat docked on the right ── */
function asideChat() {
  if (!state.asideOpen) return '';
  const th = THREADS[state.thread];
  return `<aside class="aside-chat" aria-label="Chat"><div class="ac-head"><b>${esc(th.title)}</b><span class="sp"></span>
    <button class="iconbtn" data-act="newchat" aria-label="New chat">${ic('newchat')}</button>
    <button class="iconbtn" data-act="closeaside" aria-label="Close chat">${ic('x')}</button></div>
    <div class="thread">${threadHTML(state.thread)}</div>
    <div class="dock">${composer('Ask Plain anything…')}</div></aside>`;
}

/* ── Render ── */
let route = '';
function render() {
  route = location.hash.replace(/^#\/?/, '') || (NOTION ? 'today' : 'new');
  const app = $('#app');
  app.classList.toggle('collapsed', state.collapsed);
  let main = '', peek = '';
  if (route.startsWith('c/')) {
    const id = route.split('/')[1];
    if (THREADS[id]) {
      state.thread = id;
      if (NOTION) { state.asideOpen = true; main = pageFor(state.page); }
      else main = viewChat(id);
    }
  } else if (route === 'new') {
    if (NOTION) { state.thread = 'next4'; state.asideOpen = true; main = pageFor(state.page); }
    else main = viewNew();
  } else if (route === 'chat') { location.replace('#c/next4'); return; }
  else if (route.startsWith('tasks')) {
    state.page = 'tasks'; main = viewTasks();
    const m = route.match(/^tasks\/card\/(\w+)/); if (m) peek = peekHTML(m[1]);
  } else { state.page = route; main = pageFor(route); }
  $('#side').innerHTML = sidebar(route);
  $('#main').innerHTML = main;
  $('#aside').innerHTML = NOTION ? asideChat() : '';
  $('#peek').innerHTML = peek;
  const ta = $('.composer textarea');
  if (ta) { autosize(ta); }
  const t = $('.thread'); if (t) t.scrollTop = t.scrollHeight;
  const g = $('.cal-grid-wrap'); if (g) g.scrollTop = 48 * 0.5;
  wireBoard();
}
function pageFor(p) {
  if (p === 'calendar') return viewCalendar();
  if (p === 'tasks') return viewTasks();
  if (p === 'plan') return viewPlanPage();
  return viewToday();
}
const autosize = ta => { ta.style.height = 'auto'; ta.style.height = Math.min(ta.scrollHeight, 200) + 'px'; };

/* ── Popover menus ── */
function closePop() { $$('.pop').forEach(p => p.remove()); }
function menu(anchor, items, cls = '') {
  closePop();
  const r = anchor.getBoundingClientRect();
  const el = document.createElement('div'); el.className = 'pop ' + cls; el.setAttribute('role', 'menu');
  el.innerHTML = typeof items === 'string' ? items : items.map((it, i) => it.head ? `<div class="ph">${it.head}</div>` : `<button class="mi" role="menuitem" data-i="${i}">${it.icon ? ic(it.icon) : ''}<span>${esc(it.label)}</span><span class="sp"></span>${it.hint ? `<small>${esc(it.hint)}</small>` : ''}${it.on ? ic('check', 'chk') : ''}</button>`).join('');
  document.body.append(el);
  const w = el.offsetWidth, h = el.offsetHeight;
  let x = Math.min(r.left, innerWidth - w - 8), y = r.bottom + 6;
  if (y + h > innerHeight - 8) y = r.top - h - 6;
  el.style.left = x + 'px'; el.style.top = y + 'px';
  el.addEventListener('click', e => { const b = e.target.closest('.mi'); if (!b) return; const it = items[+b.dataset.i]; closePop(); it.run && it.run(); });
  return el;
}

/* ── Command bar (Arc) ── */
function openCmd() {
  const all = [
    { head: 'Go to' }, { label: 'Today', icon: 'today', go: 'today' }, { label: 'Calendar', icon: 'calendar', go: 'calendar' }, { label: 'Tasks', icon: 'board', go: 'tasks' },
    { head: 'Chats' }, ...Object.entries(THREADS).map(([k, t]) => ({ label: t.title, icon: 'newchat', go: 'c/' + k, hint: AGENTS.find(a => a.id === t.agent).name })),
    { head: 'Tasks' }, ...CARDS.slice(0, 6).map(c => ({ label: c.t, icon: 'board', go: 'tasks/card/' + c.id, hint: c.due })),
  ];
  const wrap = document.createElement('div'); wrap.id = 'cmdwrap';
  wrap.innerHTML = `<div class="cmd-scrim" data-act="closecmd"></div><div class="cmd" role="dialog" aria-label="Search"><div class="cmd-in">${ic('search')}<input placeholder="Search or ask Plain…" aria-label="Search"></div><div class="cmd-list"></div></div>`;
  document.body.append(wrap);
  const list = $('.cmd-list', wrap), inp = $('input', wrap);
  const draw = () => {
    const q = inp.value.toLowerCase();
    const items = all.filter(i => i.head || !q || i.label.toLowerCase().includes(q));
    const clean = items.filter((it, i) => !(it.head && (!items[i + 1] || items[i + 1].head)));
    list.innerHTML = clean.map(it => it.head ? `<div class="ph">${it.head}</div>` : `<button class="mi" data-go="${it.go}">${ic(it.icon)}<span>${esc(it.label)}</span>${it.hint ? `<small>${esc(it.hint)}</small>` : ''}</button>`).join('')
      + (q ? `<div class="ph">Ask</div><button class="mi" data-ask="1">${ic('newchat')}<span>Ask Plain: “${esc(inp.value)}”</span></button>` : '');
    const f = $('.mi', list); if (f) f.classList.add('sel');
  };
  draw(); inp.focus();
  inp.addEventListener('input', draw);
  inp.addEventListener('keydown', e => { if (e.key === 'Enter') { const s = $('.mi.sel', list); if (s) s.click(); } });
  list.addEventListener('click', e => {
    const b = e.target.closest('.mi'); if (!b) return;
    if (b.dataset.ask) { state.draft = inp.value; closeCmd(); location.hash = NOTION ? 'c/next4' : 'new'; render(); return; }
    closeCmd(); location.hash = b.dataset.go;
  });
}
const closeCmd = () => { const w = $('#cmdwrap'); if (w) w.remove(); };

/* ── Board drag and drop ── */
function wireBoard() {
  $$('.card[draggable]').forEach(c => {
    c.addEventListener('dragstart', e => { e.dataTransfer.setData('text/plain', c.dataset.card); c.classList.add('dragging'); });
    c.addEventListener('dragend', () => c.classList.remove('dragging'));
  });
  $$('.colm').forEach(col => {
    col.addEventListener('dragover', e => { e.preventDefault(); col.classList.add('over'); });
    col.addEventListener('dragleave', () => col.classList.remove('over'));
    col.addEventListener('drop', e => {
      e.preventDefault(); col.classList.remove('over');
      const id = e.dataTransfer.getData('text/plain'); const c = CARDS.find(x => x.id === id);
      if (c && c.s !== col.dataset.col) {
        c.s = col.dataset.col;
        const after = [...col.querySelectorAll('.card')].find(el => el.getBoundingClientRect().top + el.offsetHeight / 2 > e.clientY);
        CARDS = CARDS.filter(x => x !== c);
        const idx = after ? CARDS.findIndex(x => x.id === after.dataset.card) : CARDS.length;
        CARDS.splice(idx < 0 ? CARDS.length : idx, 0, c);
        render();
      }
    });
  });
}

/* ── Events ── */
let newN = 20;
document.addEventListener('click', e => {
  if (!e.target.closest('.pop') && !e.target.closest('[data-act="model"],[data-act="attach"],[data-act="status"],[data-act="ev"],[data-act="sort"],[data-act="calview"],[data-act="cardmenu"]')) closePop();
  const card = e.target.closest('[data-card]');
  if (card) { const h = 'tasks/card/' + card.dataset.card; location.hash = route === h ? 'tasks' : h; return; }
  const a = e.target.closest('[data-act]'); if (!a) return;
  const act = a.dataset.act;
  switch (act) {
    case 'theme': document.documentElement.dataset.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'; render(); break;
    case 'collapse': state.collapsed = !state.collapsed; render(); break;
    case 'search': openCmd(); break;
    case 'closecmd': closeCmd(); break;
    case 'newchat': state.draft = ''; if (NOTION) { state.thread = 'next4'; state.asideOpen = true; render(); $('.aside-chat textarea')?.focus(); } else location.hash = 'new'; break;
    case 'closeaside': state.asideOpen = false; if (route.startsWith('c/') || route === 'new') location.hash = state.page; else render(); break;
    case 'askplain': location.hash = 'new'; break;
    case 'toggle': state.open[a.dataset.k] = !state.open[a.dataset.k]; a.closest('.tool').classList.toggle('open'); break;
    case 'artifact': if (NOTION) location.hash = 'plan'; else { state.panelOpen = true; render(); } break;
    case 'closepanel': state.panelOpen = false; render(); break;
    case 'approve': state.approved = true; state.panelOpen = false; render(); break;
    case 'change': state.draft = 'Move the Saturday block to the afternoon'; render(); { const t = $('.composer textarea'); t.focus(); t.setSelectionRange(t.value.length, t.value.length); } break;
    case 'copy': state.copied = route.split('/')[1] || state.thread; render(); setTimeout(() => { state.copied = ''; render(); }, 1600); break;
    case 'copyplan': state.copied = 'plan'; render(); setTimeout(() => { state.copied = ''; render(); }, 1600); break;
    case 'retry': state.retrying = true; render(); setTimeout(() => { state.retrying = false; render(); }, 1200); break;
    case 'mic': state.listening = !state.listening; render(); break;
    case 'send': sendDraft(); break;
    case 'chip': state.draft = a.dataset.t; render(); $('.composer textarea').focus(); break;
    case 'attach': menu(a, [{ label: 'Upload a file', icon: 'paperclip', run: () => toastDraft('Attached: ECN 459 formula sheet.pdf') }, { label: 'Add from Mail', icon: 'mail', run: () => toastDraft('Attached: UNILAG Bursary email') }, { label: 'Add a task', icon: 'board', run: () => toastDraft('Attached: Pay the UNILAG registration fee') }]); break;
    case 'model': menu(a, [{ head: 'Model' }, ...['Opus 5.5', 'Sonnet 4.6', 'Haiku 4.5'].map(m => ({ label: m, hint: m.startsWith('Opus') ? 'Most capable' : m.startsWith('Sonnet') ? 'Everyday' : 'Fastest', on: state.model === m, run: () => { state.model = m; render(); } }))]); break;
    case 'tick': state.todayDone[+a.dataset.i] = !state.todayDone[+a.dataset.i]; render(); break;
    case 'check': { const k = state.checks[a.dataset.id][+a.dataset.i]; k[1] = !k[1]; render(); break; }
    case 'closepeek': state.peekFull = false; location.hash = 'tasks'; break;
    case 'peekfull': state.peekFull = !state.peekFull; render(); break;
    case 'cardmenu': menu(a, [{ label: 'Copy link', icon: 'link', run: () => {} }, { label: 'Ask Plain about this', icon: 'newchat', run: () => askCard(route.split('/')[2]) }]); break;
    case 'status': { const c = CARDS.find(x => x.id === a.dataset.id); menu(a, STATUSES.map(s => ({ label: s.name, on: c.s === s.id, run: () => { c.s = s.id; render(); } }))); break; }
    case 'askcard': askCard(a.dataset.id); break;
    case 'addcard': { const id = 'n' + (++newN); CARDS.push({ id, t: 'Untitled', s: a.dataset.col, due: 'No date', area: 'Inbox' }); location.hash = 'tasks/card/' + id; break; }
    case 'dbsearch': state.searching = true; render(); $('.db-search').focus(); break;
    case 'sort': menu(a, [{ head: 'Sort by' }, { label: 'Manual', on: !state.sortDue, run: () => { state.sortDue = false; render(); } }, { label: 'Due date', on: !!state.sortDue, run: () => { state.sortDue = true; CARDS.sort((x, y) => (x.due === 'Today' ? -1 : 0) - (y.due === 'Today' ? -1 : 0)); render(); } }]); break;
    case 'weekto': state.weekOff = +a.dataset.v; render(); break;
    case 'calview': menu(a, [{ label: 'Day', hint: 'D', run: () => {} }, { label: 'Week', hint: 'W', on: true }]); break;
    case 'ev': menu(a, `<h4>${esc(a.dataset.t)}</h4><p>${esc(a.dataset.w)}${a.dataset.p ? ' · proposed by Plain' : ''}</p><button class="btn-line" data-act="askev" data-t="${esc(a.dataset.t)}">Ask Plain to move it</button>`, 'ev-pop'); break;
    case 'askev': closePop(); state.draft = `Move “${a.dataset.t}” to another time`; location.hash = NOTION ? 'c/next4' : 'new'; render(); break;
  }
});
function askCard(id) { const c = CARDS.find(x => x.id === id); state.draft = `About “${c ? c.t : ''}”: `; state.peekFull = false; location.hash = NOTION ? 'c/next4' : 'new'; }
function toastDraft(s) { state.draft = (state.draft ? state.draft + '\n' : '') + '[' + s + '] '; render(); }
function sendDraft() {
  const text = state.draft.trim(); if (!text) return;
  state.draft = ''; state.listening = false;
  const id = (route.startsWith('c/') && THREADS[route.split('/')[1]]) ? route.split('/')[1] : (NOTION ? state.thread : null);
  if (id) { THREADS[id].msgs.push({ u: text }, { ai: ['On it. I’ll show you before anything changes.'] }); render(); }
  else { THREADS.draft = { agent: 'plain', title: text.slice(0, 40), msgs: [{ u: text }, { ai: ['On it. I’ll show you before anything changes.'] }] }; location.hash = 'c/draft'; }
}
document.addEventListener('input', e => {
  if (e.target.matches('.composer textarea')) {
    const had = !!state.draft.trim(); state.draft = e.target.value; autosize(e.target);
    if (had !== !!state.draft.trim()) { const pos = e.target.selectionStart; render(); const t = $('.composer textarea'); t.focus(); t.setSelectionRange(pos, pos); }
  }
  if (e.target.matches('.db-search')) { state.q = e.target.value; const pos = e.target.selectionStart; render(); const s = $('.db-search'); s.focus(); s.setSelectionRange(pos, pos); }
});
document.addEventListener('keydown', e => {
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); $('#cmdwrap') ? closeCmd() : openCmd(); }
  if (e.key === 'Escape') { closePop(); closeCmd(); if (route.includes('/card/')) location.hash = 'tasks'; }
  if (e.key === 'Enter' && !e.shiftKey && e.target.matches('.composer textarea')) { e.preventDefault(); sendDraft(); }
  if ((e.key === ' ' || e.key === 'Enter') && e.target.matches('[role=checkbox],[data-card]')) { e.preventDefault(); e.target.click(); }
});
addEventListener('hashchange', render);
render();
})();
