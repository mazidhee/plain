/* Plain, own: plain-blend.js with Plain's own icons, agent faces and dark-first theme (look in own.css).
   Plain, blend. plain.html's Claude look and layout, unchanged, plus Notion's chat management:
   chats organised per agent in the sidebar, pinning, renaming, moving, a history page, a chat docked on the
   right of Today, Calendar and Tasks that expands into the full chat, @-mentions, an inbox, settings and ⌘K.
   Routes: new[/agent] · c/<chat> · chats · today[/week] · calendar · tasks[/card/<id>] · settings/<tab>
   A docked chat rides on any page route as "~<chat>", e.g. #today~next4. Thursday 3 December 2026, 14:40. */
(() => {
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

/* ── Icons: authored 24px line icons, 1.5 stroke (same set as plain.js) ── */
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


Object.assign(P, {
  bell: 'M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15zM10 20.5a2 2 0 0 0 4 0',
  gear: 'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z',
  pin: 'M9 4h6l-1 6 3 3v1H7v-1l3-3zM12 14v6',
  dock: 'M4 5h16v14H4zM14 5v14',
  at: 'M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM16 12v1.5a2.5 2.5 0 0 0 5 0V12a9 9 0 1 0-3.5 7.1',
  trash: 'M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3',
  move: 'M5 12h14M15 8l4 4-4 4M4 5v14',
  list: 'M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01',
});


/* ── Plain's own icons: 24px, 1.7 stroke, round joins; drawn for Plain, not borrowed ── */
const I = {
  plus: '<path d="M12 5v14M5 12h14"/>',
  search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>',
  sidebar: '<rect x="3.5" y="4.5" width="17" height="15" rx="4"/><path d="M9.5 4.5v15"/>',
  today: '<path d="M4 18.5h16M7 18.5a5 5 0 0 1 10 0M12 6.5V9M5.8 10.8l1.7 1.2M18.2 10.8l-1.7 1.2"/>',
  calendar: '<rect x="4" y="5" width="16" height="15" rx="4"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/><circle cx="12" cy="15" r="1" fill="currentColor" stroke="none"/>',
  board: '<rect x="4" y="4.5" width="4.5" height="15" rx="2.25"/><rect x="10" y="4.5" width="4.5" height="10" rx="2.25"/><rect x="16" y="4.5" width="4.5" height="6.5" rx="2.25"/>',
  chevD: '<path d="M7 10l5 5 5-5"/>', chevR: '<path d="M10 7l5 5-5 5"/>', chevL: '<path d="M14 7l-5 5 5 5"/>',
  up: '<path d="M12 17.5V7M7.5 11.5L12 7l4.5 4.5"/>',
  send: '<path d="M12 15.5V5.5M7.8 9.7L12 5.5l4.2 4.2"/><path d="M7.5 19.5c1.5-1.2 3-1.2 4.5 0s3 1.2 4.5 0"/>',
  mic: '<rect x="9" y="3.5" width="6" height="11" rx="3"/><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v2.5"/>',
  copy: '<rect x="8.5" y="8.5" width="11" height="11" rx="3"/><path d="M15.5 8.5V7A2.5 2.5 0 0 0 13 4.5H7A2.5 2.5 0 0 0 4.5 7v6A2.5 2.5 0 0 0 7 15.5h1.5"/>',
  check: '<path d="M5.5 12.5l4 4L18.5 7.5"/>',
  retry: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3"/><path d="M19.5 4.5v4h-4"/>',
  x: '<path d="M7 7l10 10M17 7L7 17"/>',
  expand: '<path d="M14 4.5h5.5V10M10 19.5H4.5V14M19.5 4.5l-6 6M4.5 19.5l6-6"/>',
  doc: '<rect x="5.5" y="3.5" width="13" height="17" rx="3.5"/><path d="M9 9h6M9 12.5h6M9 16h3.5"/>',
  tool: '<circle cx="6" cy="6.5" r="2"/><circle cx="6" cy="17.5" r="2"/><path d="M6 8.5v7M10.5 6.5H19M10.5 12H16M10.5 17.5H19"/>',
  people: '<path d="M4 12h10.5M11 8l4 4-4 4"/><path d="M19.5 5.5v13"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 3v1.5M12 19.5V21M3 12h1.5M19.5 12H21M5.6 5.6l1.1 1.1M17.3 17.3l1.1 1.1M5.6 18.4l1.1-1.1M17.3 6.7l1.1-1.1"/>',
  moon: '<path d="M19 14.5A7.5 7.5 0 0 1 9.5 5a7.5 7.5 0 1 0 9.5 9.5z"/>',
  status: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="3" fill="currentColor" stroke="none"/>',
  tag: '<path d="M4 12.5v-7A1.5 1.5 0 0 1 5.5 4h7l7.5 7.5-8 8z"/><circle cx="8.5" cy="8.5" r="1.2"/>',
  user: '<circle cx="12" cy="8.5" r="3.5"/><path d="M5 20c.8-3.5 3.6-5.5 7-5.5s6.2 2 7 5.5"/>',
  sort: '<path d="M8 5v14M4.5 15.5L8 19l3.5-3.5M16 19V5M12.5 8.5L16 5l3.5 3.5"/>',
  dots: '<circle cx="6" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="18" cy="12" r="1.4" fill="currentColor" stroke="none"/>',
  paperclip: '<path d="M9 12.5l5.6-5.6a2.8 2.8 0 0 1 4 4l-7.4 7.4a4.6 4.6 0 0 1-6.5-6.5L11.3 5"/>',
  mail: '<rect x="3.5" y="5.5" width="17" height="13" rx="3.5"/><path d="M4.5 8l7.5 5 7.5-5"/>',
  link: '<path d="M10 14a4 4 0 0 0 5.7 0l2.8-2.8a4 4 0 0 0-5.7-5.7l-.8.8M14 10a4 4 0 0 0-5.7 0l-2.8 2.8a4 4 0 0 0 5.7 5.7l.8-.8"/>',
  pen: '<path d="M5 19l1-4 9.5-9.5a2.1 2.1 0 0 1 3 3L9 18z"/>',
  book: '<path d="M5 18.5V6a2.5 2.5 0 0 1 2.5-2.5H19v15H7.5A2.5 2.5 0 0 0 5 21a2.5 2.5 0 0 1 2.5-2.5H19"/>',
  newchat: '<path d="M20 12a8 8 0 0 1-11.6 7.1L4 20l1-4.2A8 8 0 1 1 20 12z"/><path d="M12 9v6M9 12h6"/>',
  bell: '<path d="M6.5 16.5V11a5.5 5.5 0 0 1 11 0v5.5l1.5 1.5H5z"/><path d="M10 20.5a2 2 0 0 0 4 0"/>',
  gear: '<path d="M4 7.5h9M17 7.5h3M4 16.5h3M11 16.5h9"/><circle cx="15" cy="7.5" r="2"/><circle cx="9" cy="16.5" r="2"/>',
  pin: '<path d="M14.5 4l5.5 5.5-3 1-3.5 3.5.5 4-1.5 1.5-9-9L5 9l4 .5L12.5 6z"/><path d="M8.5 15.5L4 20"/>',
  dock: '<rect x="3.5" y="4.5" width="17" height="15" rx="4"/><path d="M14.5 4.5v15"/>',
  at: '<circle cx="12" cy="12" r="3.5"/><path d="M15.5 12v1.3a2.6 2.6 0 0 0 5.2 0V12a8.7 8.7 0 1 0-3.4 6.9"/>',
  trash: '<path d="M4.5 7h15M10 11v5.5M14 11v5.5M6.5 7l.9 11.2A2 2 0 0 0 9.4 20h5.2a2 2 0 0 0 2-1.8L17.5 7M9.5 7V5.5A1.5 1.5 0 0 1 11 4h2a1.5 1.5 0 0 1 1.5 1.5V7"/>',
  move: '<path d="M4 12h14M14 7.5l4.5 4.5-4.5 4.5"/>',
  list: '<rect x="3.5" y="4.5" width="17" height="6" rx="3"/><rect x="3.5" y="13.5" width="17" height="6" rx="3"/>',
};
const ic = (n, cls = '') => `<svg class="i ${cls}" viewBox="0 0 24 24" aria-hidden="true">${I[n] || `<path d="${P[n]}"/>`}</svg>`;
/* Agent faces: the ghost characters (docs/prototypes/agents), each with its own accessory and hue */
const FACES = { P: ['default', 0], S: ['cap', 190], W: ['tie', 228], C: ['bow-tie', 105] };
const faces = root => root.querySelectorAll('.ini:not(.face)').forEach(el => { const f = FACES[el.textContent.trim()]; if (f) { el.classList.add('face'); el.innerHTML = `<img src="../agents/${f[0]}.webp" alt="" style="filter:hue-rotate(${f[1]}deg)">`; } });

/* ── Agents and chats (Notion-style: each agent owns its chats) ── */
const AGENTS = [
  { id: 'plain', name: 'Plain', ini: 'P', role: 'Chief of staff' },
  { id: 'school', name: 'School', ini: 'S', role: 'ECN 451, ECN 459, Bridge' },
  { id: 'work', name: 'Work', ini: 'W', role: 'Rank analytics' },
  { id: 'career', name: 'Career', ini: 'C', role: 'BofA internship, CV' },
];
const agentOf = id => AGENTS.find(a => a.id === id);
let THREADS = {
  next4: { agent: 'plain', title: 'Next four days', time: '14:38', pinned: true, msgs: [
    { u: 'Plan the next four days around Monday’s ECN 459 test. The UNILAG fee is due Friday.' },
    { tool: { line: 'Read your calendar, Tide’s week and 9 to-dos', rows: [['Calendar', '14 events, Thu 3 to Mon 7 Dec'], ['Tide', 'ECN 459: 4 topics left · ECN 451 PS6 due Fri 17:00'], ['Things', '9 open to-dos, 2 due this week']] } },
    { ask: { agent: 'school', line: 'Asked School · done', go: 'school', quote: 'Revision plan ready: six blocks, 7.5 hours, weighted to instrumental variables because Tuesday’s block was missed. Sunday ends with the 2023 paper, timed.' } },
    { ai: ['Here’s the plan. Most of the weight goes on <b>instrumental variables</b>, since Tuesday’s block didn’t happen, and Sunday ends with a full timed paper so Monday morning is only a short review.', 'Two things stay fixed. The registration fee goes first on Friday at 09:00, before anything else, because Remita closes at 23:59. The Rank sync at 11:00 stays where it is.'] },
    { artifact: true },
    { ai: ['Nothing is on your calendar yet. Shall I add the six blocks?'] },
    { approve: true },
  ] },
  remita: { agent: 'plain', title: 'UNILAG registration fee', time: 'Tue', msgs: [
    { u: 'When does the registration fee close?' },
    { tool: { line: 'Searched Mail for “Remita”', rows: [['Found', 'UNILAG Bursary, Mon 30 Nov'], ['Deadline', 'Fri 4 Dec, 23:59']] } },
    { ai: ['Friday 4 December at 23:59. You need an RRR from the student portal first; I can’t generate it for you, so I’ve put it first on Friday at 09:00.'] },
  ] },
  brief: { agent: 'plain', title: 'Morning brief', time: '07:30', msgs: [
    { ai: ['Good morning. Today is lighter than it looks: one lecture, the stand-up and two study blocks. The brief is on Today.'] },
  ] },
  bridge: { agent: 'school', title: 'Bridge baseline assessment', time: 'Mon', msgs: [
    { ai: ['The Bridge Winter 26 baseline assessment is overdue since Tuesday. It takes about 40 minutes. Want it tonight after the gym, or Saturday morning?'] },
  ] },
  school: { agent: 'school', title: 'ECN 459 revision plan', time: '14:39', unread: true, msgs: [
    { u: 'Plain asked: build an ECN 459 plan for the test on Monday 7 December.' },
    { tool: { line: 'Read Tide: ECN 459 progress and missed blocks', rows: [['Done', 'OLS, heteroskedasticity'], ['Missed', 'Instrumental variables (Tue)'], ['Left', 'IV, panel data, past papers']] } },
    { ai: ['Revision plan ready: six blocks, 7.5 hours, weighted to instrumental variables. The 2023 paper goes on Sunday afternoon, timed, so you know where you stand before Monday.', 'I’ve handed it to Plain to place around your week.'] },
  ] },
  ivq: { agent: 'school', title: 'IV practice questions', time: 'Wed', msgs: [
    { u: 'Give me three exam-style questions on instrumental variables.' },
    { ai: ['1. State the two conditions for a valid instrument and explain why each matters.', '2. Show that OLS is inconsistent when the regressor is correlated with the error.', '3. Interpret a first-stage F of 4.2. What would you do next?'] },
  ] },
  work: { agent: 'work', title: 'Rank onboarding notes', time: '14:36', msgs: [
    { tool: { line: 'Transcribed the onboarding recording (52 min)', rows: [['Source', 'Teams recording, Tue 1 Dec'], ['Output', 'Notes, 6 action items']] } },
    { ai: ['Notes from Tuesday’s onboarding are ready. Three action items are yours: the metrics glossary, access to the Recon dashboard, and reviewing Kehinde’s PR #2 by 22:00 today.', 'Have a read when you can; I haven’t sent anything.'] },
  ] },
  pr2: { agent: 'work', title: 'Recon PR #2 review', time: 'Wed', msgs: [
    { ai: ['Kehinde’s PR #2 changes the reconciliation join to a left join and adds two tests. I’d check the null handling in <b>match_rate</b> before approving.'] },
  ] },
  career: { agent: 'career', title: 'BofA onboarding', time: 'now', working: true, msgs: [
    { u: 'Get the BofA onboarding approvals moving. Start date is Mon 14 Jun.' },
    { tool: { line: 'Read Veronica’s email and the onboarding portal', rows: [['Portal', '3 of 7 steps done'], ['Next', 'Right-to-work documents, background check']] } },
    { ai: ['Three of seven onboarding steps are done. I’m drafting the note to UNILAG asking for the exam exemption in writing, as Veronica advised.'] },
  ] },
  star: { agent: 'career', title: 'STAR stories', time: 'Mon', msgs: [
    { ai: ['Five of eight STAR stories are drafted. The weakest is “a time you were wrong”; I’d use the Recon dashboard rollback.'] },
  ] },
};
const ORDER = ['next4', 'remita', 'brief', 'school', 'bridge', 'ivq', 'work', 'pr2', 'career', 'star'];
const INBOX = [
  { id: 1, agent: 'school', text: 'Revision plan ready: 6 blocks, 7.5 h', time: '14:39', go: 'c/school', unread: true },
  { id: 2, agent: 'work', text: 'Onboarding notes need your read', time: '14:36', go: 'c/work', unread: true },
  { id: 3, agent: 'plain', text: 'UNILAG fee closes tomorrow at 23:59', time: '09:00', go: 'tasks/card/c15', unread: true },
  { id: 4, agent: 'career', text: 'BofA onboarding: 3 of 7 steps done', time: 'Wed', go: 'c/career' },
];
const TODAY = [
  ['07:30', 'Run, 5 km easy', true], ['09:00', 'ECN 451 lecture', true], ['10:45', 'ECN 459 · Heteroskedasticity', true, 'Tide'], ['12:00', 'Rank stand-up', true],
  ['14:30', 'ECN 459 · Past paper 2024, Q1–4', false, 'Tide · now', true], ['17:00', 'BofA onboarding forms', false, 'with Career'], ['18:30', 'Gym · Push', false],
  ['20:00', 'ECN 451 · Problem set 6', false, 'Tide'], ['21:15', 'Review Kehinde’s Recon PR #2', false, 'Rank'],
];
const WEEKDAYS = [
  { d: 'Monday 30 November', items: [['ECN 459 lecture', 1], ['ECN 459 · OLS review', 1], ['Rank · Metrics deck', 1]] },
  { d: 'Tuesday 1 December', items: [['ECN 451 lecture', 1], ['ECN 459 · Instrumental variables', 0, 'missed, moved to Friday'], ['Rank · Recon v1', 1], ['Bridge cohort call', 1]] },
  { d: 'Wednesday 2 December', items: [['ECN 459 lecture', 1], ['ECN 451 · PS6 Q1–3', 1], ['Rank · Analytics', 1]] },
  { d: 'Thursday 3 December', today: true, items: [['ECN 459 · Past paper 2024', 0, 'now'], ['BofA onboarding forms', 0], ['ECN 451 · PS6', 0], ['Review PR #2', 0]] },
  { d: 'Friday 4 December', items: [['Pay the UNILAG fee', 0, '09:00, closes 23:59'], ['ECN 459 · Instrumental variables', 0, 'proposed'], ['Rank sync', 0]] },
  { d: 'Saturday 5 December', items: [['ECN 459 · Panel data', 0, 'proposed'], ['Long run', 0]] },
  { d: 'Sunday 6 December', items: [['ECN 459 · 2023 paper, timed', 0, 'proposed']] },
];

/* ── Shared data from plain.js: plan, board, calendar ── */
const PLAN = [
  { day: 'Thursday 3 December', items: [['14:30 – 15:20', 'ECN 459 · Past paper 2024, Q1–4', 'Tide'], ['20:00 – 21:00', 'ECN 451 · Problem set 6', 'Tide · due Fri 17:00']] },
  { day: 'Friday 4 December', items: [['09:00 – 09:30', 'Pay the UNILAG fee on Remita', 'Closes 23:59', true], ['09:30 – 11:00', 'ECN 459 · Instrumental variables', 'Moved from Tuesday'], ['11:00 – 12:00', 'Rank sync', 'Teams', true]] },
  { day: 'Saturday 5 December', items: [['10:00 – 11:30', 'ECN 459 · Panel data', 'Tide']] },
  { day: 'Sunday 6 December', items: [['14:00 – 16:00', 'ECN 459 · 2023 paper, timed', 'Tide · full conditions']] },
  { day: 'Monday 7 December', items: [['08:00 – 08:30', 'ECN 459 · Short review', 'Formula sheet only'], ['10:00', 'ECN 459 test', 'Faculty Hall 2', true]] },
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
document.documentElement.dataset.theme = qs.get('theme') || 'dark';
const state = {
  panelOpen: false, collapsed: false, approved: false, model: 'Opus 5.5', listening: false, drafts: {}, open: {},
  weekOff: 0, peekFull: false, todayDone: TODAY.map(t => t[2]), weekDone: {}, checks: JSON.parse(JSON.stringify(CHECKS)),
  copied: '', retrying: false, expanded: { plain: true, school: true, work: false, career: false }, renaming: null,
  inbox: false, histGroup: 'agent', histQ: '', lastPage: 'today', n: 0, toast: null,
  prefs: { ask: true, brief: true, evening: true, nudges: true, imessage: false, teams: false, serif: true, agents: { plain: true, school: true, work: true, career: true } },
};

/* ── Routing ── */
let R = { path: 'new', parts: ['new'], dock: null };
function parse() {
  const h = location.hash.replace(/^#\/?/, '') || 'new';
  const [path, dock] = h.split('~');
  return { path, parts: path.split('/'), dock: dock && (dock === 'new' || THREADS[dock]) ? dock : null };
}
const go = h => { if (location.hash === '#' + h) render(); else location.hash = h; };
const pageRoute = () => R.parts[0] === 'c' || R.parts[0] === 'new' ? state.lastPage : R.path.split('~')[0];

/* ── Sidebar: plain.html's, plus Inbox, Pinned, agents as folders of chats, All chats, Settings ── */
function navRow(href, icon, label, cur, extra = '') {
  const inner = `${icon}<span class="lbl">${label}</span>${extra}`;
  return cur ? `<div class="row on" aria-current="page">${inner}</div>` : `<a class="row" href="#${href}">${inner}</a>`;
}
function chatRow(id, indent) {
  const t = THREADS[id], cur = R.parts[0] === 'c' && R.parts[1] === id;
  if (state.renaming === id && !state.renamingElsewhere) return `<div class="chat-row ${indent ? 'in' : ''}"><input class="rename" data-id="${id}" value="${esc(t.title)}" aria-label="Rename chat"></div>`;
  const st = t.working ? '<span class="spin" aria-label="Working"></span>' : t.unread && !cur ? '<span class="dot" aria-label="Unread"></span>' : '';
  const ini = indent ? '' : `<span class="ini">${agentOf(t.agent).ini}</span>`;
  return `<div class="chat-row ${indent ? 'in' : ''}">${navRow('c/' + id, ini, `<span class="rec">${esc(t.title)}</span>`, cur, st)}<button class="more" data-act="chatmenu" data-id="${id}" aria-label="More for ${esc(t.title)}">${ic('dots')}</button></div>`;
}
function sidebar() {
  const p = R.parts[0];
  const isPage = x => !['c', 'new'].includes(p) && (p === x || (x === 'settings' && p === 'settings'));
  const unread = INBOX.some(i => i.unread);
  const pinned = ORDER.filter(id => THREADS[id] && THREADS[id].pinned);
  const agents = AGENTS.filter(a => state.prefs.agents[a.id]).map(a => {
    const chats = ORDER.filter(id => THREADS[id] && THREADS[id].agent === a.id);
    const open = state.expanded[a.id];
    const st = chats.some(id => THREADS[id].working) ? '<span class="spin" aria-label="Working"></span>' : !open && chats.some(id => THREADS[id].unread) ? '<span class="dot" aria-label="Unread"></span>' : '';
    const onNew = p === 'new' && R.parts[1] === a.id;
    return `<div class="row agent ${open ? '' : 'closed'}"><button class="tw" data-act="agent" data-a="${a.id}" aria-expanded="${open}"><span class="ini">${a.ini}</span>${ic('chevD', 'car')}<span class="lbl">${a.name}</span></button>${st}${onNew ? '' : `<button class="add" data-act="newwith" data-a="${a.id}" aria-label="New chat with ${a.name}">${ic('plus')}</button>`}</div>
      ${open ? (chats.length ? chats.map(id => chatRow(id, true)).join('') : '<div class="row empty-in">No chats yet</div>') : ''}`;
  }).join('');
  const themeBtn = `<button class="iconbtn" data-act="theme" aria-label="Switch theme">${ic(document.documentElement.dataset.theme === 'dark' ? 'sun' : 'moon')}</button>`;
  return `<div class="side-top"><span class="word"><img src="../agents/default.webp" alt="">Plain</span><button class="iconbtn" data-act="collapse" aria-label="Collapse sidebar">${ic('sidebar')}</button></div>
  <div class="side-scroll">
    ${p === 'new' && !R.parts[1] ? `<div class="row" aria-current="page"><span class="new-ic">${ic('plus')}</span><span class="lbl">New chat</span></div>` : navRow('new', `<span class="new-ic">${ic('plus')}</span>`, 'New chat', false)}
    <button class="row" data-act="search">${ic('search')}<span class="lbl">Search</span><kbd class="lbl kbd">⌘K</kbd></button>
    <button class="row ${state.inbox ? 'on' : ''}" data-act="inbox">${ic('bell')}<span class="lbl">Inbox</span>${unread ? '<span class="dot" aria-label="Unread"></span>' : ''}</button>
    <div style="height:8px"></div>
    ${navRow('today', ic('today'), 'Today', isPage('today'))}
    ${navRow('calendar', ic('calendar'), 'Calendar', isPage('calendar'))}
    ${navRow('tasks', ic('board'), 'Tasks', isPage('tasks'))}
    ${pinned.length ? `<div class="sec">Pinned</div>${pinned.map(id => chatRow(id, false)).join('')}` : ''}
    <div class="sec">Agents</div>${agents}
    ${navRow('chats', ic('list'), 'All chats', isPage('chats'))}
  </div>
  <div class="side-foot"><span class="acct-av">D</span><span class="acct-name"><b>Divine</b><span>Claude plan</span></span>
    ${isPage('settings') ? '' : `<a class="iconbtn" href="#settings/account" aria-label="Settings">${ic('gear')}</a>`}${themeBtn}</div>`;
}

/* ── Composer (plain.html's, plus @ to mention an agent) ── */
function composer(ph, key) {
  const d = state.drafts[key] || '';
  const has = d.trim().length > 0;
  return `<div class="composer" data-k="${key}">
    <textarea rows="1" placeholder="${esc(ph)}" aria-label="Message" data-k="${key}">${esc(d)}</textarea>
    <div class="comp-row">
      <button class="cbtn" data-act="attach" data-k="${key}" aria-label="Add files and context">${ic('plus')}</button>
      <button class="cbtn" data-act="mention" data-k="${key}" aria-label="Mention an agent">${ic('at')}</button>
      ${state.listening ? '<span class="listening">Listening…</span>' : ''}
      <span class="sp"></span>
      <button class="model" data-act="model">${esc(state.model)} ${key === 'dock' ? '' : '<span>Adaptive</span>'}${ic('chevD')}</button>
      ${has ? `<button class="send" data-act="send" data-k="${key}" aria-label="Send">${ic('send')}</button>` : `<button class="cbtn mic ${state.listening ? 'on' : ''}" data-act="mic" aria-label="Dictate">${ic('mic')}</button>`}
    </div></div>`;
}

/* ── Thread ── */
function threadHTML(id, where) {
  const th = THREADS[id]; let h = '';
  th.msgs.forEach((m, i) => {
    const key = id + i;
    if (m.u) h += `<div class="msg-user"><div>${esc(m.u).replace(/@(Plain|School|Work|Career)/g, '<span class="at">@$1</span>')}</div></div>`;
    if (m.tool) h += `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('tool')}<span>${esc(m.tool.line)}</span>${ic('chevR', 'chev')}</button>
      <div class="tool-body"><ul>${m.tool.rows.map(r => `<li><span>${esc(r[0])}</span><span>${esc(r[1])}</span></li>`).join('')}</ul></div></div>`;
    if (m.ask) h += m.ask.working
      ? `<div class="tool"><div class="tool-line">${ic('people')}<span>${esc(m.ask.line)}</span><span class="spin"></span></div></div>`
      : `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('people')}<span>${esc(m.ask.line)}</span>${ic('chevR', 'chev')}</button>
      <div class="tool-body"><div class="quote">“${esc(m.ask.quote)}”</div>${m.ask.go ? `<a class="lnk" href="#c/${m.ask.go}">Open the ${agentOf(m.ask.agent).name} chat</a>` : ''}</div></div>`;
    if (m.ai) h += `<div class="msg-ai">${m.ai.map(p => `<p>${p}</p>`).join('')}</div>`;
    if (m.artifact) {
      const shown = where === 'main' && state.panelOpen;
      const inner = `<span class="tile">${ic('doc')}</span><span><b>Revision plan · Thu 3 – Mon 7 Dec</b><span>Plan · 6 blocks · ${shown ? 'open' : 'click to open'}</span></span>`;
      h += shown ? `<div class="artifact" aria-current="true">${inner}</div>` : `<button class="artifact" data-act="artifact">${inner}</button>`;
    }
    if (m.approve) h += state.approved
      ? `<div class="tool ${state.open[key] ? 'open' : ''}"><button class="tool-line" data-act="toggle" data-k="${key}">${ic('check', 'ok')}<span>Added 6 events to Calendar</span>${ic('chevR', 'chev')}</button><div class="tool-body"><ul>${PLAN.flatMap(d => d.items.filter(x => !x[3]).map(x => `<li><span>${d.day.slice(0, 3)}</span><span>${esc(x[0])} · ${esc(x[1])}</span></li>`)).join('')}</ul></div></div>`
      : `<div class="acts"><button class="btn-ink" data-act="approve">Add to calendar</button><button class="btn-line" data-act="change" data-k="${where}">Change something</button></div>`;
  });
  if (th.working || th.pending || state.retrying) h += `<div class="typing" aria-label="Writing"><i></i><i></i><i></i></div>`;
  else if (th.msgs.length) h += `<div class="msg-tools"><button class="iconbtn" data-act="copy" data-id="${id}" aria-label="${state.copied === id ? 'Copied' : 'Copy'}">${ic(state.copied === id ? 'check' : 'copy')}</button><button class="iconbtn" data-act="retry" aria-label="Retry">${ic('retry')}</button></div>`;
  return h;
}
function planHTML() {
  return `<h2 class="plan-title">Revision plan · Thu 3 – Mon 7 Dec</h2>
  <p class="plan-sum">Six blocks, 7.5 hours of ECN 459, weighted to instrumental variables. The fee and the Rank sync are fixed; greyed rows are already on your calendar.</p>
  ${PLAN.map(d => `<div class="plan-day"><h4>${d.day}</h4>${d.items.map(x => `<div class="plan-item ${x[3] ? 'fixed' : ''}"><span class="t">${x[0]}</span><span class="w">${esc(x[1])}<small>${esc(x[2])}</small></span></div>`).join('')}</div>`).join('')}`;
}

/* ── New chat and full chat (Claude, as plain.html) ── */
function viewNew(agent) {
  const a = agent ? agentOf(agent) : null;
  return `<div class="topbar"><span class="sp"></span></div>
  <div class="home"><h1 class="greet"><span class="ini">${a ? a.ini : 'P'}</span>${a ? `New chat with ${a.name}` : 'Good afternoon, Divine'}</h1>${composer(a ? `Ask ${a.name}, or @-mention another agent` : 'How can I help you today?', 'main')}
    <div class="chips">${a ? `<span class="chip-note">${esc(a.role)}</span>` : `
      <button class="chip" data-act="chip" data-t="Plan tomorrow around the Rank sync">${ic('calendar')}Plan tomorrow</button>
      <button class="chip" data-act="chip" data-t="What needs me in my work mail?">${ic('mail')}Check mail</button>
      <button class="chip" data-act="chip" data-t="@School quiz me on instrumental variables">${ic('book')}Revise ECN 459</button>`}
    </div></div>`;
}
function viewChat(id) {
  const th = THREADS[id], a = agentOf(th.agent);
  const panel = state.panelOpen && id === 'next4';
  const title = state.renaming === id && state.renamingElsewhere ? `<input class="rename top" data-id="${id}" value="${esc(th.title)}" aria-label="Rename chat">` : `<button class="crumb titlebtn" data-act="titlemenu" data-id="${id}"><b>${esc(th.title)}</b>${ic('chevD')}</button>`;
  return `<div class="topbar">${title}<span class="with">${a.name}${th.pinned ? ' · pinned' : ''}</span><span class="sp"></span>
    <a class="ghost" href="#${state.lastPage}~${id}" aria-label="Open beside ${state.lastPage}">${ic('dock')}Open beside ${state.lastPage === 'tasks' ? 'Tasks' : state.lastPage === 'calendar' ? 'Calendar' : 'Today'}</a></div>
  <div class="chat-wrap"><div class="chat">
    <div class="thread"><div class="col">${threadHTML(id, 'main')}</div></div>
    <div class="dock"><div class="col">${composer('Reply to ' + a.name + '…', 'main')}<div class="disclaim">Plain asks before it sends, pays or moves anything.</div></div></div>
  </div>
  ${panel ? `<section class="panel" aria-label="Revision plan"><div class="panel-head"><b>Revision plan</b><span>Plan</span>
    <button class="iconbtn" data-act="copyplan" aria-label="${state.copied === 'plan' ? 'Copied' : 'Copy plan'}">${ic(state.copied === 'plan' ? 'check' : 'copy')}</button>
    <button class="iconbtn" data-act="closepanel" aria-label="Close">${ic('x')}</button></div>
    <div class="panel-body">${planHTML()}</div></section>` : ''}
  </div>`;
}

/* ── Docked chat (Notion AI style) ── */
function dockHTML(id) {
  const th = id === 'new' ? null : THREADS[id];
  const page = pageRoute().split('/')[0];
  const sugg = { today: ['What’s left today?', 'Move the gym to 19:30', '@School what should I revise tonight?'], calendar: ['Find two hours for the 2023 paper', 'What’s fixed on Friday?', '@Work when is the Rank sync?'], tasks: ['What should I do next?', 'Which tasks are overdue?', '@Career what’s left for BofA?'], chats: ['Summarise this week’s chats', 'What did School finish?', '@Work any updates?'] }[page] || [];
  return `<aside class="aside-chat" aria-label="Chat">
    <div class="ac-head"><button class="ac-title" data-act="dockswitch"><span>${th ? esc(th.title) : 'New chat'}</span>${ic('chevD')}</button><span class="sp"></span>
      ${th ? `<a class="iconbtn" href="#${pageRoute()}~new" aria-label="New chat">${ic('newchat')}</a><a class="iconbtn" href="#c/${id}" aria-label="Expand to full chat">${ic('expand')}</a>` : ''}
      <a class="iconbtn" href="#${pageRoute()}" aria-label="Close chat">${ic('x')}</a></div>
    <div class="thread">${th ? threadHTML(id, 'dock') : `<div class="dock-empty"><p>Ask about ${page === 'today' ? 'today' : 'this page'}, or @-mention an agent.</p>${sugg.map(s => `<button class="chip" data-act="dockchip" data-t="${esc(s)}">${esc(s)}</button>`).join('')}</div>`}</div>
    <div class="dock">${composer('Ask Plain anything…', 'dock')}</div></aside>`;
}
const askBtn = () => R.dock ? '' : `<a class="ghost" href="#${R.path}~new">${ic('newchat')}Ask Plain</a>`;

/* ── Pages ── */
function viewToday(week) {
  const tabs = `<div class="vtabs">${week ? '<a class="vtab" href="#today">Day</a><span class="vtab on">Week</span>' : '<span class="vtab on">Day</span><a class="vtab" href="#today/week">Week</a>'}</div>`;
  const body = week ? `
      <h1>Week of 30 November</h1><div class="byline">ECN 459 test on Monday · fee due Friday</div>
      ${tabs}
      <div class="prose"><p>A steady week until Tuesday’s missed IV block. Plain moved it to Friday morning, after the fee, and School weighted the rest of the revision towards it. The weekend is light: panel data on Saturday, the timed paper on Sunday.</p></div>
      ${WEEKDAYS.map((d, di) => `<h3 class="wday ${d.today ? 'now' : ''}">${d.d}${d.today ? ' · today' : ''}</h3>${d.items.map((it, ii) => { const k = di + '-' + ii; const done = state.weekDone[k] ?? !!it[1]; return `<div class="todo ${done ? 'done' : ''}" role="checkbox" aria-checked="${done}" tabindex="0" data-act="wtick" data-k="${k}" data-v="${done ? 1 : 0}"><span class="cb">${ic('check')}</span><span class="tx">${esc(it[0])}${it[2] ? ` <small>· ${esc(it[2])}</small>` : ''}</span></div>`; }).join('')}`).join('')}`
    : `
      <h1>Thursday, 3 December</h1><div class="byline">Four days to the ECN 459 test · fee due tomorrow</div>
      ${tabs}
      <div class="prose">
        <p>The morning went to plan. You ran, sat the 451 lecture and got through heteroskedasticity in Tide, so the hard part of today is done.</p>
        <p>What’s left is one past paper now, the BofA forms at five, and Kehinde’s PR before ten. Tomorrow starts with the registration fee; it closes at midnight and needs the RRR first.</p>
      </div>
      <h2>The day</h2>
      ${TODAY.map((t, i) => `<div class="todo ${state.todayDone[i] ? 'done' : ''} ${t[4] ? 'now' : ''}" role="checkbox" aria-checked="${state.todayDone[i]}" tabindex="0" data-act="tick" data-i="${i}"><span class="tm">${t[0]}</span><span class="cb">${ic('check')}</span><span class="tx">${esc(t[1])}${t[3] ? ` <small>· ${esc(t[3])}</small>` : ''}</span></div>`).join('')}
      <h2>Needs you</h2>
      <div class="need"><span>Generate the RRR for the UNILAG fee. I can’t log in for you. <a class="lnk" href="#tasks/card/c15">Open</a></span></div>
      <div class="need"><span>Rank onboarding notes are ready to read. <a class="lnk" href="#c/work">Read</a></span></div>
      <div class="need"><span>The Bridge baseline assessment is two days overdue. <a class="lnk" href="#today~bridge">Pick a time</a></span></div>
      <div class="caption">Théodore Rousseau, A River Landscape, about 1845–50. The Met, public domain.</div>`;
  return `<div class="topbar"><span class="crumb">${ic('today')}<b>Today</b></span><span class="sp"></span><span class="meta">Written by Plain at 07:30 · updated 14:38</span>${askBtn()}</div>
  <div class="scroll">
    <div class="cover" role="img" aria-label="Théodore Rousseau, A River Landscape" style="background-image:url(../assets/paintings/437519.jpg)"></div>
    <div class="page-pad"><div class="page">${body}</div></div>
  </div>`;
}
function viewTasks() {
  const q = (state.q || '').toLowerCase();
  const cols = STATUSES.map(s => {
    const cs = CARDS.filter(c => c.s === s.id && (!q || c.t.toLowerCase().includes(q)));
    return `<div class="colm" data-tone="${s.tone}" data-col="${s.id}">
      <div class="colm-h"><span class="pill" data-tone="${s.tone}">${s.name}</span><span class="n">${cs.length}</span></div>
      ${cs.map(c => `<div class="card ${s.id === 'doing' ? 'working' : ''}" draggable="true" data-card="${c.id}" tabindex="0" role="button"><b>${esc(c.t)}</b><span>${c.agent ? `<span class="ini">${c.agent}</span>` : ''}${esc(c.due)} · ${esc(c.area)}</span></div>`).join('')}
      <button class="add-row" data-act="addcard" data-col="${s.id}">${ic('plus')}New page</button></div>`;
  }).join('');
  return `<div class="topbar"><span class="crumb">${ic('board')}<b>Tasks</b></span><span class="sp"></span><span class="meta">Synced with Things · 14:40</span>${askBtn()}</div>
  <div class="scroll" style="display:flex;flex-direction:column">
    <div class="db-head"><h1>Tasks</h1>
      <div class="db-bar"><span class="tab">${ic('board')}Board</span><span class="sp"></span>
        ${state.searching ? `<input class="db-search" placeholder="Type to search…" aria-label="Search tasks" value="${esc(state.q || '')}">` : `<button class="iconbtn" data-act="dbsearch" aria-label="Search">${ic('search')}</button>`}
        <button class="iconbtn" data-act="sort" aria-label="Sort">${ic('sort')}</button>
        <button class="btn-new" data-act="addcard" data-col="todo">${ic('plus')}New</button></div></div>
    <div class="board">${cols}</div></div>`;
}
function peekHTML(id) {
  const c = CARDS.find(x => x.id === id); if (!c) return '';
  const s = STATUSES.find(x => x.id === c.s), agent = c.agent ? AGENTS.find(a => a.ini === c.agent) : null;
  const checks = state.checks[id] || [], log = LOGS[id] || [];
  return `<div class="scrim" data-act="closepeek"></div><aside class="peek ${state.peekFull ? 'full' : ''}" aria-label="${esc(c.t)}">
    <div class="peek-bar"><button class="iconbtn" data-act="closepeek" aria-label="Close">${ic('x')}</button>
      <button class="iconbtn" data-act="peekfull" aria-label="${state.peekFull ? 'Side peek' : 'Open wider'}">${ic('expand')}</button><span class="sp"></span>
      <button class="iconbtn" data-act="cardmenu" data-id="${id}" aria-label="More">${ic('dots')}</button></div>
    <div class="peek-body"><h1>${esc(c.t)}</h1>
      <div class="props">
        <div class="prop"><span class="k">${ic('status')}Status</span><button class="v" data-act="status" data-id="${c.id}"><span class="pill" data-tone="${s.tone}">${s.name}</span></button></div>
        <div class="prop"><span class="k">${ic('calendar')}Due</span><span class="v">${esc(c.due)}${c.id === 'c15' ? ', 23:59' : ''}</span></div>
        <div class="prop"><span class="k">${ic('user')}Agent</span><span class="v">${agent ? `<span class="ini">${agent.ini}</span>${agent.name}` : '<span style="color:var(--text-3)">Empty</span>'}</span></div>
        <div class="prop"><span class="k">${ic('tag')}Area</span><span class="v">${esc(c.area)}</span></div></div>
      <div class="hr"></div>
      ${checks.length ? `<h3>Steps</h3>${checks.map((k, i) => `<div class="todo ${k[1] ? 'done' : ''}" role="checkbox" aria-checked="${k[1]}" tabindex="0" data-act="check" data-id="${id}" data-i="${i}"><span class="cb">${ic('check')}</span><span class="tx">${esc(k[0])}</span></div>`).join('')}` : `<p style="color:var(--text-3)">No steps yet.</p>`}
      ${log.length ? `<h3>What Plain did</h3><div class="log">${log.map(l => `<div><span>${l[0]}</span><span>${esc(l[1])}</span></div>`).join('')}</div>` : ''}
      <div class="peek-ask"><button class="btn-line" data-act="askcard" data-id="${id}">Ask Plain about this</button></div></div></aside>`;
}
const fmt = h => { const hh = Math.floor(h), mm = Math.round((h - hh) * 60); return `${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}`; };
function viewCalendar() {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const base = 30 + state.weekOff * 7, dateOf = i => { const n = base + i; return n > 30 ? n - 30 : n; };
  const cur = state.weekOff === 0, H0 = 7, H1 = 24, HH = 48;
  const evs = cur ? WEEK : state.weekOff === 1 ? [{ d: 0, s: 8, e: 8.5, t: 'ECN 459 · Review', k: 'blue', prop: 1 }, { d: 0, s: 10, e: 12, t: 'ECN 459 test', k: 'blue' }, { d: 1, s: 11, e: 12, t: 'Rank sync', k: 'grey' }] : [];
  const cols = days.map((_, d) => `<div class="cal-col ${cur && d === 3 ? 'today' : ''}" style="height:${(H1 - H0) * HH}px">
    ${evs.filter(e => e.d === d).map(e => `<button class="ev ${(e.e - e.s) < 1 ? 'short' : ''} ${e.done ? 'done' : ''} ${e.prop ? 'proposed' : ''}" data-tone="${e.k}" data-act="ev" data-t="${esc(e.t)}" data-w="${fmt(e.s)}–${fmt(e.e)}" data-p="${e.prop ? 1 : ''}" style="top:${(e.s - H0) * HH + 1}px;height:${Math.max((e.e - e.s) * HH - 2, 18)}px"><b>${esc(e.t)}</b>${(e.e - e.s) >= 1 ? `<span>${fmt(e.s)}</span>` : ''}</button>`).join('')}
    ${cur && d === 3 ? `<div class="now-line" style="top:${(NOW_H - H0) * HH}px"></div>` : ''}</div>`).join('');
  return `<div class="cal">
    <div class="cal-head"><h1>${base + 6 > 30 ? 'December' : 'November'} <span>2026</span></h1>
      ${cur ? `<span class="seg off">Today</span>` : `<button class="seg" data-act="weekto" data-v="0">Today</button>`}
      <button class="iconbtn" data-act="weekto" data-v="${state.weekOff - 1}" aria-label="Previous week">${ic('chevL')}</button>
      <button class="iconbtn" data-act="weekto" data-v="${state.weekOff + 1}" aria-label="Next week">${ic('chevR')}</button>
      <span class="sp"></span>${R.dock ? '' : `<span class="meta cal-note">Dashed: Plain’s proposals</span>`}
      <button class="seg" data-act="calview">Week ${ic('chevD')}</button>${askBtn()}</div>
    <div class="cal-days"><div></div>${days.map((d, i) => `<div class="${cur && i === 3 ? 'today' : ''}">${d} <em>${dateOf(i)}</em></div>`).join('')}</div>
    <div class="cal-allday"><div>all-day</div>${days.map((_, d) => `<div>${cur ? ALLDAY.filter(a => a.d === d).map(a => `<button class="ev allday" data-tone="${a.k}" data-act="ev" data-t="${esc(a.t)}" data-w="All day"><b>${esc(a.t)}</b></button>`).join('') : ''}</div>`).join('')}</div>
    <div class="cal-grid-wrap"><div class="cal-grid"><div class="cal-gut">${Array.from({ length: H1 - H0 }, (_, i) => `<div>${i === 0 ? '' : (H0 + i) + ':00'}</div>`).join('')}</div>${cols}</div></div></div>`;
}

/* ── All chats (Claude's Chats page, organised the Notion way) ── */
function viewChats() {
  const q = state.histQ.toLowerCase();
  const ids = ORDER.filter(id => THREADS[id] && (!q || THREADS[id].title.toLowerCase().includes(q) || agentOf(THREADS[id].agent).name.toLowerCase().includes(q)));
  const row = id => {
    const t = THREADS[id], a = agentOf(t.agent);
    if (state.renaming === id && state.renamingElsewhere) return `<div class="hrow"><input class="rename hist" data-id="${id}" value="${esc(t.title)}" aria-label="Rename chat"></div>`;
    return `<div class="hrow"><a href="#c/${id}"><b>${esc(t.title)}${t.pinned ? ` ${ic('pin', 'pinned')}` : ''}</b><span>${state.histGroup === 'agent' ? '' : a.name + ' · '}Last message ${t.time === 'now' ? 'just now' : /:/.test(t.time) ? 'today ' + t.time : t.time}</span></a>
      <button class="iconbtn more" data-act="chatmenu" data-id="${id}" data-where="hist" aria-label="More for ${esc(t.title)}">${ic('dots')}</button></div>`;
  };
  const groups = state.histGroup === 'agent'
    ? AGENTS.map(a => [a.name, ids.filter(id => THREADS[id].agent === a.id)])
    : [['Today', ids.filter(id => /:|now/.test(THREADS[id].time))], ['Earlier this week', ids.filter(id => !/:|now/.test(THREADS[id].time))]];
  return `<div class="topbar"><span class="crumb">${ic('list')}<b>All chats</b></span><span class="sp"></span>${askBtn()}</div>
  <div class="scroll"><div class="hist">
    <div class="hist-head"><h1>Chats</h1><a class="btn-ink" href="#new">${ic('plus')}New chat</a></div>
    <label class="hist-search">${ic('search')}<input placeholder="Search your chats…" value="${esc(state.histQ)}" aria-label="Search chats"></label>
    <div class="hist-bar"><span>${ids.length} chats with your agents</span><span class="sp"></span><span class="hint">Group by</span>
      ${state.histGroup === 'agent' ? '<span class="seg on">Agent</span><button class="seg" data-act="hgroup" data-v="date">Date</button>' : '<button class="seg" data-act="hgroup" data-v="agent">Agent</button><span class="seg on">Date</span>'}</div>
    ${groups.filter(g => g[1].length).map(g => `<div class="hgroup"><h3>${g[0]}</h3>${g[1].map(row).join('')}</div>`).join('') || '<p class="hist-empty">No chats match.</p>'}
  </div></div>`;
}

/* ── Settings (Notion's settings modal, quiet) ── */
const sw = (k, on, label) => `<button class="switch ${on ? 'on' : ''}" role="switch" aria-checked="${on}" aria-label="${esc(label)}" data-act="pref" data-k="${k}"><i></i></button>`;
function settingsHTML(tab) {
  const tabs = [['account', 'Account', 'user'], ['agents', 'Agents', 'people'], ['connections', 'Connections', 'link'], ['notifications', 'Notifications', 'bell'], ['appearance', 'Appearance', 'sun']];
  const set = (l, d, c) => `<div class="set"><div><b>${l}</b>${d ? `<span>${d}</span>` : ''}</div>${c}</div>`;
  const theme = document.documentElement.dataset.theme;
  const body = {
    account: `<h2>Account</h2>${set('Name', 'What Plain and its agents call you', '<span class="val">Divine</span>')}${set('Plan', 'Plain thinks with your Claude Code login. No API key.', '<span class="val">Claude plan</span>')}${set('Ask before acting', 'Plain asks before it sends, pays, registers or moves anything', sw('ask', state.prefs.ask, 'Ask before acting'))}`,
    agents: `<h2>Agents</h2>${AGENTS.map(a => set(`<span class="ini">${a.ini}</span>${a.name}`, a.role, a.id === 'plain' ? '<span class="val">Always on</span>' : sw('agent:' + a.id, state.prefs.agents[a.id], a.name))).join('')}`,
    connections: `<h2>Connections</h2>${set('Calendar', 'Mac Calendar: Outlook and Google', '<span class="val">Connected</span>')}${set('Mail', 'Apple Mail: work and personal', '<span class="val">Connected</span>')}${set('Things 4', 'To-dos, two-way', '<span class="val">Connected</span>')}${set('Tide', 'Study plan and progress', '<span class="val">Connected</span>')}${set('Microsoft Teams', 'Needs your yes before Plain reads it', state.prefs.teams ? '<span class="val">Requested</span>' : '<button class="btn-line" data-act="pref" data-k="teams">Connect</button>')}`,
    notifications: `<h2>Notifications</h2>${set('Morning brief', 'On Today at 07:30', sw('brief', state.prefs.brief, 'Morning brief'))}${set('Evening review', 'At 21:30, carries unfinished work to tomorrow', sw('evening', state.prefs.evening, 'Evening review'))}${set('Nudges', 'Five minutes before a block starts', sw('nudges', state.prefs.nudges, 'Nudges'))}${set('iMessage when away', 'From Plain’s own Apple ID', sw('imessage', state.prefs.imessage, 'iMessage when away'))}`,
    appearance: `<h2>Appearance</h2>${set('Theme', '', theme === 'dark' ? '<span class="segs"><button class="seg" data-act="settheme" data-v="light">Light</button><span class="seg on">Dark</span></span>' : '<span class="segs"><span class="seg on">Light</span><button class="seg" data-act="settheme" data-v="dark">Dark</button></span>')}${set('Reply font', 'How Plain’s replies are set in the chat', state.prefs.serif ? '<span class="segs"><span class="seg on">Serif</span><button class="seg" data-act="pref" data-k="serif">Sans</button></span>' : '<span class="segs"><button class="seg" data-act="pref" data-k="serif">Serif</button><span class="seg on">Sans</span></span>')}`,
  }[tab] || '';
  return `<div class="modal-scrim" data-act="closesettings"></div><div class="modal" role="dialog" aria-label="Settings">
    <nav class="modal-nav"><div class="ph">Settings</div>${tabs.map(t => t[0] === tab ? `<div class="row on" aria-current="page">${ic(t[2])}<span class="lbl">${t[1]}</span></div>` : `<a class="row" href="#settings/${t[0]}">${ic(t[2])}<span class="lbl">${t[1]}</span></a>`).join('')}</nav>
    <div class="modal-body"><button class="iconbtn modal-x" data-act="closesettings" aria-label="Close settings">${ic('x')}</button>${body}</div></div>`;
}

/* ── Inbox (Notion's flyout) ── */
function inboxHTML() {
  if (!state.inbox) return '';
  return `<div class="fly-scrim" data-act="inbox"></div><aside class="flyout" aria-label="Inbox"><div class="fly-head"><b>Inbox</b><span class="sp"></span>
    ${INBOX.some(i => i.unread) ? '<button class="ghost" data-act="readall">Mark all as read</button>' : ''}<button class="iconbtn" data-act="inbox" aria-label="Close inbox">${ic('x')}</button></div>
    <div class="fly-list">${INBOX.map(i => `<a class="note ${i.unread ? 'unread' : ''}" href="#${i.go}" data-note="${i.id}"><span class="ini">${agentOf(i.agent).ini}</span><span class="nt"><b>${agentOf(i.agent).name}</b> ${esc(i.text)}<small>${i.time}</small></span>${i.unread ? '<span class="dot"></span>' : ''}</a>`).join('')}</div></aside>`;
}

/* ── Render ── */
function render() {
  R = parse();
  const p = R.parts[0];
  $('#app').classList.toggle('collapsed', state.collapsed);
  document.body.classList.toggle('sans-replies', !state.prefs.serif);
  let main = '', peek = '', modal = '';
  if (p === 'c' && THREADS[R.parts[1]]) { THREADS[R.parts[1]].unread = false; main = viewChat(R.parts[1]); }
  else if (p === 'c') { location.replace('#new'); return; }
  else if (p === 'new') main = viewNew(agentOf(R.parts[1]) ? R.parts[1] : null);
  else {
    let page = R.path;
    if (p === 'settings') { page = state.lastPage; modal = settingsHTML(R.parts[1] || 'account'); }
    else state.lastPage = p === 'today' && R.parts[1] === 'week' ? 'today/week' : p === 'tasks' ? 'tasks' : p;
    const pp = page.split('/');
    let html = pp[0] === 'calendar' ? viewCalendar() : pp[0] === 'tasks' ? viewTasks() : pp[0] === 'chats' ? viewChats() : viewToday(pp[1] === 'week');
    if (pp[0] === 'tasks' && pp[1] === 'card' && p !== 'settings') peek = peekHTML(pp[2]);
    if (R.dock && THREADS[R.dock]) THREADS[R.dock].unread = false;
    main = `<div class="with-dock"><div class="page-area">${html}</div>${R.dock ? dockHTML(R.dock) : ''}</div>`;
  }
  $('#side').innerHTML = sidebar();
  $('#main').innerHTML = main;
  $('#peek').innerHTML = peek + modal + inboxHTML() + (state.toast ? `<div class="toast" role="status">${esc(state.toast.msg)}${state.toast.undo ? '<button data-act="undo">Undo</button>' : ''}</div>` : '');
  $$('.composer textarea').forEach(autosize);
  $$('.thread').forEach(t => t.scrollTop = t.scrollHeight);
  const g = $('.cal-grid-wrap'); if (g) g.scrollTop = 24;
  const rn = $('.rename'); if (rn) { rn.focus(); rn.select(); }
  wireBoard();
  faces(document);
}
const autosize = ta => { ta.style.height = 'auto'; ta.style.height = Math.min(ta.scrollHeight, 200) + 'px'; };

/* ── Menus ── */
function closePop() { $$('.pop').forEach(p => p.remove()); }
function menu(anchor, items, cls = '') {
  closePop();
  const r = anchor.getBoundingClientRect();
  const el = document.createElement('div'); el.className = 'pop ' + cls; el.setAttribute('role', 'menu');
  el.innerHTML = typeof items === 'string' ? items : items.map((it, i) => it.head ? `<div class="ph">${it.head}</div>` : it.sep ? '<div class="msep"></div>' : `<button class="mi" role="menuitem" data-i="${i}">${it.ini ? `<span class="ini">${it.ini}</span>` : it.icon ? ic(it.icon) : ''}<span>${esc(it.label)}</span><span class="sp"></span>${it.hint ? `<small>${esc(it.hint)}</small>` : ''}${it.on ? ic('check', 'chk') : ''}</button>`).join('');
  document.body.append(el); faces(el);
  const w = el.offsetWidth, h = el.offsetHeight;
  let x = Math.min(r.left, innerWidth - w - 8), y = r.bottom + 6;
  if (y + h > innerHeight - 8) y = Math.max(8, r.top - h - 6);
  el.style.left = x + 'px'; el.style.top = y + 'px';
  el.addEventListener('click', e => { const b = e.target.closest('.mi'); if (!b) return; e.stopPropagation(); const it = items[+b.dataset.i]; closePop(); it.run && it.run(); });
  return el;
}
function toast(msg, undo) { state.toast = { msg, undo }; render(); clearTimeout(toast.t); toast.t = setTimeout(() => { state.toast = null; render(); }, 5000); }
function chatMenu(anchor, id, where) {
  const t = THREADS[id];
  menu(anchor, [
    { label: t.pinned ? 'Unpin' : 'Pin to sidebar', icon: 'pin', run: () => { t.pinned = !t.pinned; render(); } },
    { label: 'Rename', icon: 'pen', run: () => { state.renaming = id; state.renamingElsewhere = where !== 'side'; render(); } },
    { label: 'Move to…', icon: 'move', run: () => menu(anchor, [{ head: 'Move to agent' }, ...AGENTS.map(a => ({ label: a.name, ini: a.ini, on: t.agent === a.id, run: () => { t.agent = a.id; state.expanded[a.id] = true; toast(`Moved to ${a.name}`); } }))]) },
    { label: 'Open beside ' + (state.lastPage.startsWith('today') ? 'Today' : state.lastPage === 'calendar' ? 'Calendar' : state.lastPage === 'tasks' ? 'Tasks' : 'Chats'), icon: 'dock', run: () => go(`${state.lastPage}~${id}`) },
    { sep: true },
    { label: 'Delete', icon: 'trash', run: () => del(id) },
  ]);
}
function del(id) {
  const t = THREADS[id], idx = ORDER.indexOf(id);
  delete THREADS[id]; ORDER.splice(idx, 1);
  const leave = (R.parts[0] === 'c' && R.parts[1] === id) || R.dock === id;
  toast(`Deleted “${t.title}”`, () => { THREADS[id] = t; ORDER.splice(idx, 0, id); state.toast = null; render(); });
  if (leave) go(R.parts[0] === 'c' ? 'new' : pageRoute());
}
function mentionMenu(anchor, key) {
  menu(anchor, [{ head: 'Mention an agent' }, ...AGENTS.map(a => ({ label: a.name, ini: a.ini, hint: a.role, run: () => {
    let d = state.drafts[key] || ''; d = d.endsWith('@') ? d.slice(0, -1) : d;
    state.drafts[key] = (d && !/\s$/.test(d) ? d + ' ' : d) + '@' + a.name + ' ';
    render(); focusComposer(key);
  } }))], 'mention-pop');
}
const focusComposer = key => { const t = $(`.composer textarea[data-k="${key}"]`); if (t) { t.focus(); t.setSelectionRange(t.value.length, t.value.length); } };

/* ── Send ── */
const REPLIES = { plain: 'On it. I’ll show you before anything changes.', school: 'Done. I’ve added it to the revision plan and told Plain.', work: 'Checked. Nothing new from Rank since the stand-up; the sync is Friday at 11:00.', career: 'Noted. I’ll fold it into the BofA onboarding steps and report back here.' };
function send(key) {
  const text = (state.drafts[key] || '').trim(); if (!text) return;
  state.drafts[key] = ''; state.listening = false;
  const m = text.match(/@(Plain|School|Work|Career)\b/);
  const mentioned = m ? AGENTS.find(a => a.name === m[1]).id : null;
  let id = key === 'dock' ? R.dock : R.parts[0] === 'c' ? R.parts[1] : null;
  if (!id || id === 'new') {
    const agent = R.parts[0] === 'new' && agentOf(R.parts[1]) ? R.parts[1] : 'plain';
    id = 'n' + (++state.n);
    THREADS[id] = { agent, title: text.replace(/@\w+\s*/g, '').slice(0, 40) || 'New chat', time: 'now', msgs: [] };
    ORDER.unshift(id); state.expanded[agent] = true;
  }
  const th = THREADS[id];
  th.msgs.push({ u: text }); th.time = 'now';
  if (mentioned && mentioned !== th.agent) {
    const a = agentOf(mentioned), ask = { agent: mentioned, line: `Asking ${a.name}…`, working: true, go: null };
    th.msgs.push({ ask });
    setTimeout(() => { Object.assign(ask, { line: `Asked ${a.name} · done`, working: false, quote: REPLIES[mentioned] }); th.msgs.push({ ai: [`${a.name} has it. ${REPLIES[mentioned]}`] }); render(); }, 1400);
  } else {
    th.pending = true;
    setTimeout(() => { th.pending = false; th.msgs.push({ ai: [REPLIES[th.agent]] }); render(); }, 900);
  }
  const target = key === 'dock' ? `${pageRoute()}~${id}` : `c/${id}`;
  go(target);
}

/* ── Command bar (Arc) ── */
function openCmd() {
  const all = [
    { head: 'Go to' }, { label: 'Today', icon: 'today', go: 'today' }, { label: 'This week', icon: 'today', go: 'today/week' }, { label: 'Calendar', icon: 'calendar', go: 'calendar' }, { label: 'Tasks', icon: 'board', go: 'tasks' }, { label: 'All chats', icon: 'list', go: 'chats' }, { label: 'Settings', icon: 'gear', go: 'settings/account' },
    { head: 'New chat' }, ...AGENTS.map(a => ({ label: 'New chat with ' + a.name, icon: 'newchat', go: 'new/' + a.id })),
    { head: 'Chats' }, ...ORDER.filter(k => THREADS[k]).map(k => ({ label: THREADS[k].title, icon: 'newchat', go: 'c/' + k, hint: agentOf(THREADS[k].agent).name })),
    { head: 'Tasks' }, ...CARDS.slice(0, 8).map(c => ({ label: c.t, icon: 'board', go: 'tasks/card/' + c.id, hint: c.due })),
  ];
  const wrap = document.createElement('div'); wrap.id = 'cmdwrap';
  wrap.innerHTML = `<div class="cmd-scrim" data-act="closecmd"></div><div class="cmd" role="dialog" aria-label="Search"><div class="cmd-in">${ic('search')}<input placeholder="Search or ask Plain…" aria-label="Search"></div><div class="cmd-list"></div></div>`;
  document.body.append(wrap);
  const list = $('.cmd-list', wrap), inp = $('input', wrap);
  const draw = () => {
    const q = inp.value.toLowerCase();
    const items = all.filter(i => i.head || !q || i.label.toLowerCase().includes(q));
    const clean = items.filter((it, i) => !(it.head && (!items[i + 1] || items[i + 1].head)));
    list.innerHTML = clean.slice(0, 40).map(it => it.head ? `<div class="ph">${it.head}</div>` : `<button class="mi" data-go="${it.go}">${ic(it.icon)}<span>${esc(it.label)}</span>${it.hint ? `<small>${esc(it.hint)}</small>` : ''}</button>`).join('')
      + (q ? `<div class="ph">Ask</div><button class="mi" data-ask="1">${ic('newchat')}<span>Ask Plain: “${esc(inp.value)}”</span></button>` : '');
    const f = $('.mi', list); if (f) f.classList.add('sel');
  };
  draw(); inp.focus();
  inp.addEventListener('input', draw);
  inp.addEventListener('keydown', e => {
    const all = $$('.mi', list), i = all.findIndex(x => x.classList.contains('sel'));
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); all[i]?.classList.remove('sel'); const n = all[(i + (e.key === 'ArrowDown' ? 1 : -1) + all.length) % all.length]; n.classList.add('sel'); n.scrollIntoView({ block: 'nearest' }); }
    if (e.key === 'Enter') { const s = $('.mi.sel', list); if (s) s.click(); }
  });
  list.addEventListener('click', e => {
    const b = e.target.closest('.mi'); if (!b) return;
    closeCmd();
    if (b.dataset.ask) { state.drafts.main = inp.value; go('new'); return; }
    go(b.dataset.go);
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
      const c = CARDS.find(x => x.id === e.dataTransfer.getData('text/plain'));
      if (c && c.s !== col.dataset.col) {
        c.s = col.dataset.col;
        const after = [...col.querySelectorAll('.card')].find(el => el.getBoundingClientRect().top + el.offsetHeight / 2 > e.clientY);
        CARDS = CARDS.filter(x => x !== c);
        const idx = after ? CARDS.findIndex(x => x.id === after.dataset.card) : CARDS.length;
        CARDS.splice(idx < 0 ? CARDS.length : idx, 0, c); render();
      }
    });
  });
}

/* ── Events ── */
let newN = 20;
document.addEventListener('click', e => {
  if (!e.target.closest('.pop') && !e.target.closest('[data-act="model"],[data-act="attach"],[data-act="status"],[data-act="ev"],[data-act="sort"],[data-act="calview"],[data-act="cardmenu"],[data-act="chatmenu"],[data-act="titlemenu"],[data-act="mention"],[data-act="dockswitch"]')) closePop();
  const note = e.target.closest('[data-note]');
  if (note) { const n = INBOX.find(i => i.id === +note.dataset.note); n.unread = false; state.inbox = false; if (location.hash === '#' + n.go) { e.preventDefault(); render(); } return; }
  if (e.target.closest('a[href^="#"]')) { state.inbox = false; }
  const card = e.target.closest('[data-card]');
  if (card) { const h = 'tasks/card/' + card.dataset.card; go(R.path === h ? 'tasks' : h); return; }
  const a = e.target.closest('[data-act]'); if (!a) return;
  const k = a.dataset.k;
  switch (a.dataset.act) {
    case 'theme': document.documentElement.dataset.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'; render(); break;
    case 'settheme': document.documentElement.dataset.theme = a.dataset.v; render(); break;
    case 'collapse': state.collapsed = !state.collapsed; render(); break;
    case 'search': openCmd(); break;
    case 'closecmd': closeCmd(); break;
    case 'inbox': state.inbox = !state.inbox; render(); break;
    case 'readall': INBOX.forEach(i => i.unread = false); render(); break;
    case 'agent': state.expanded[a.dataset.a] = !state.expanded[a.dataset.a]; render(); break;
    case 'newwith': go('new/' + a.dataset.a); break;
    case 'chatmenu': chatMenu(a, a.dataset.id, a.dataset.where || 'side'); break;
    case 'titlemenu': chatMenu(a, a.dataset.id, 'top'); break;
    case 'dockswitch': menu(a, [{ head: 'Recent chats' }, ...ORDER.filter(x => THREADS[x]).slice(0, 7).map(x => ({ label: THREADS[x].title, ini: agentOf(THREADS[x].agent).ini, on: R.dock === x, run: () => go(`${pageRoute()}~${x}`) })), { sep: true }, { label: 'All chats', icon: 'list', run: () => go('chats') }]); break;
    case 'dockchip': state.drafts.dock = a.dataset.t; render(); focusComposer('dock'); break;
    case 'toggle': state.open[a.dataset.k] = !state.open[a.dataset.k]; a.closest('.tool').classList.toggle('open'); break;
    case 'artifact': state.panelOpen = true; if (R.parts[0] === 'c') render(); else go('c/next4'); break;
    case 'closepanel': state.panelOpen = false; render(); break;
    case 'approve': state.approved = true; state.panelOpen = false; render(); break;
    case 'change': state.drafts[k] = 'Move the Saturday block to the afternoon'; render(); focusComposer(k); break;
    case 'copy': state.copied = a.dataset.id; render(); setTimeout(() => { state.copied = ''; render(); }, 1600); break;
    case 'copyplan': state.copied = 'plan'; render(); setTimeout(() => { state.copied = ''; render(); }, 1600); break;
    case 'retry': state.retrying = true; render(); setTimeout(() => { state.retrying = false; render(); }, 1200); break;
    case 'mic': state.listening = !state.listening; render(); break;
    case 'send': send(k); break;
    case 'mention': mentionMenu(a, k); break;
    case 'chip': state.drafts.main = a.dataset.t; render(); focusComposer('main'); break;
    case 'attach': { const add = s => { state.drafts[k] = (state.drafts[k] ? state.drafts[k] + '\n' : '') + '[' + s + '] '; render(); focusComposer(k); };
      menu(a, [{ label: 'Upload a file', icon: 'paperclip', run: () => add('ECN 459 formula sheet.pdf') }, { label: 'Add from Mail', icon: 'mail', run: () => add('UNILAG Bursary email') }, { label: 'Add a task', icon: 'board', run: () => add('Pay the UNILAG registration fee') }]); break; }
    case 'model': menu(a, [{ head: 'Model' }, ...['Opus 5.5', 'Sonnet 4.6', 'Haiku 4.5'].map(m => ({ label: m, hint: m.startsWith('Opus') ? 'Most capable' : m.startsWith('Sonnet') ? 'Everyday' : 'Fastest', on: state.model === m, run: () => { state.model = m; render(); } }))]); break;
    case 'tick': state.todayDone[+a.dataset.i] = !state.todayDone[+a.dataset.i]; render(); break;
    case 'wtick': state.weekDone[a.dataset.k] = a.dataset.v !== '1'; render(); break;
    case 'check': { const c = state.checks[a.dataset.id][+a.dataset.i]; c[1] = !c[1]; render(); break; }
    case 'closepeek': state.peekFull = false; go('tasks' + (R.dock ? '~' + R.dock : '')); break;
    case 'peekfull': state.peekFull = !state.peekFull; render(); break;
    case 'cardmenu': menu(a, [{ label: 'Ask Plain about this', icon: 'newchat', run: () => askCard(a.dataset.id) }, { label: 'Open in Things', icon: 'link', run: () => toast('Opened in Things 4') }]); break;
    case 'status': { const c = CARDS.find(x => x.id === a.dataset.id); menu(a, STATUSES.map(s => ({ label: s.name, on: c.s === s.id, run: () => { c.s = s.id; render(); } }))); break; }
    case 'askcard': askCard(a.dataset.id); break;
    case 'addcard': { const id = 'n' + (++newN); CARDS.push({ id, t: 'Untitled', s: a.dataset.col, due: 'No date', area: 'Inbox' }); go('tasks/card/' + id); break; }
    case 'dbsearch': state.searching = true; render(); $('.db-search').focus(); break;
    case 'sort': menu(a, [{ head: 'Sort by' }, { label: 'Manual', on: !state.sortDue, run: () => { state.sortDue = false; render(); } }, { label: 'Due date', on: !!state.sortDue, run: () => { state.sortDue = true; CARDS.sort((x, y) => (x.due === 'Today' ? -1 : 0) - (y.due === 'Today' ? -1 : 0)); render(); } }]); break;
    case 'weekto': state.weekOff = +a.dataset.v; render(); break;
    case 'calview': menu(a, [{ label: 'Day', hint: 'D', run: () => go('today') }, { label: 'Week', hint: 'W', on: true }]); break;
    case 'ev': menu(a, `<h4>${esc(a.dataset.t)}</h4><p>${esc(a.dataset.w)}${a.dataset.p ? ' · proposed by Plain' : ''}</p><button class="btn-line" data-act="askev" data-t="${esc(a.dataset.t)}">Ask Plain to move it</button>`, 'ev-pop'); break;
    case 'askev': closePop(); state.drafts.dock = `Move “${a.dataset.t}” to another time`; go('calendar~new'); break;
    case 'hgroup': state.histGroup = a.dataset.v; render(); break;
    case 'pref': { const key = a.dataset.k; if (key.startsWith('agent:')) { const id = key.slice(6); state.prefs.agents[id] = !state.prefs.agents[id]; } else state.prefs[key] = !state.prefs[key]; render(); break; }
    case 'closesettings': go(state.lastPage); break;
    case 'undo': state.toast.undo(); break;
  }
});
function askCard(id) { const c = CARDS.find(x => x.id === id); state.drafts.dock = `About “${c ? c.t : ''}”: `; state.peekFull = false; go('tasks~new'); setTimeout(() => focusComposer('dock'), 50); }
function commitRename(el) { const t = THREADS[el.dataset.id]; if (t && el.value.trim()) t.title = el.value.trim(); state.renaming = null; state.renamingElsewhere = false; render(); }
document.addEventListener('input', e => {
  const t = e.target;
  if (t.matches('.composer textarea')) {
    const key = t.dataset.k, had = !!(state.drafts[key] || '').trim(); state.drafts[key] = t.value; autosize(t);
    if (had !== !!t.value.trim()) { const pos = t.selectionStart; render(); const n = $(`.composer textarea[data-k="${key}"]`); n.focus(); n.setSelectionRange(pos, pos); }
    if (/(^|\s)@$/.test(t.value)) mentionMenu($(`.composer[data-k="${key}"] [data-act="mention"]`), key);
  }
  if (t.matches('.db-search')) { state.q = t.value; const pos = t.selectionStart; render(); const s = $('.db-search'); s.focus(); s.setSelectionRange(pos, pos); }
  if (t.matches('.hist-search input')) { state.histQ = t.value; const pos = t.selectionStart; render(); const s = $('.hist-search input'); s.focus(); s.setSelectionRange(pos, pos); }
});
document.addEventListener('focusout', e => { if (e.target.matches('.rename') && state.renaming) commitRename(e.target); });
document.addEventListener('keydown', e => {
  const mod = e.metaKey || e.ctrlKey;
  if (mod && e.key.toLowerCase() === 'k') { e.preventDefault(); $('#cmdwrap') ? closeCmd() : openCmd(); return; }
  if (mod && e.key.toLowerCase() === 'j') { e.preventDefault(); if (R.parts[0] === 'c' || R.parts[0] === 'new') return; go(R.dock ? pageRoute() : pageRoute() + '~new'); return; }
  if (e.target.matches('.rename')) { if (e.key === 'Enter') { e.preventDefault(); e.target.blur(); } if (e.key === 'Escape') { state.renaming = null; render(); } return; }
  if (e.key === 'Escape') { if ($('.pop')) return closePop(); if ($('#cmdwrap')) return closeCmd(); if (state.inbox) { state.inbox = false; return render(); } if (R.parts[0] === 'settings') return go(state.lastPage); if (R.path.includes('/card/')) return go('tasks' + (R.dock ? '~' + R.dock : '')); if (R.dock) return go(pageRoute()); }
  if (e.key === 'Enter' && !e.shiftKey && e.target.matches('.composer textarea')) { e.preventDefault(); send(e.target.dataset.k); }
  if ((e.key === ' ' || e.key === 'Enter') && e.target.matches('[role=checkbox],[data-card]')) { e.preventDefault(); e.target.click(); }
});
addEventListener('hashchange', () => { state.inbox = false; closePop(); render(); });
render();
})();
