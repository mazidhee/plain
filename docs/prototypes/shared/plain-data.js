/* Shared content for the three Plain design directions (A, B, C).
   One source of truth so the directions differ only in design, not in story.
   Day: Thursday 3 December 2026, "now" is 14:40. */
window.PLAIN = {
  now: { day: 'Thursday', date: '3 December', short: 'Thu 3 Dec', time: '14:40', minutes: 14 * 60 + 40 },
  owner: { name: 'Divine', initials: 'D' },

  agents: [
    { id: 'plain', name: 'Plain', role: 'Chief of staff', status: 'Planning your next four days', lead: true },
    { id: 'school', name: 'School', role: 'ECN 451, ECN 459, Bridge', status: 'Built the ECN 459 revision plan', state: 'done' },
    { id: 'work', name: 'Work', role: 'Rank analytics', status: 'Notes from the onboarding recording', state: 'review' },
    { id: 'career', name: 'Career', role: 'BofA Superday, CV', status: 'Drafting STAR stories, 5 of 8', state: 'running' },
  ],

  /* Sidebar roster: each agent's last line, when, and state (working | needs | unread | idle). */
  roster: [
    { agent: 'plain', last: 'Planning your next four days with School, Work and Career', time: '14:38', state: 'working' },
    { agent: 'school', last: 'Revision plan ready: 6 blocks, 7.5 h, weighted to IV', time: '14:39', state: 'unread' },
    { agent: 'work', last: 'Onboarding notes are ready for your read', time: '14:36', state: 'needs' },
    { agent: 'career', last: 'Drafting STAR story 6 of 8: “a time you were wrong”', time: 'now', state: 'working' },
  ],

  threads: [
    { agent: 'plain', title: 'Next four days', time: '14:38', active: true },
    { agent: 'plain', title: 'Morning brief', time: '07:30' },
    { agent: 'school', title: 'ECN 459 revision plan', time: '14:39' },
    { agent: 'work', title: 'Rank onboarding notes', time: '14:36' },
    { agent: 'career', title: 'BofA Superday prep', time: 'running' },
    { agent: 'plain', title: 'Remita fee', time: 'Tue' },
  ],

  /* Today's plan. kind: class | tide | work | career | life | task. done/now flags. */
  today: [
    { start: '07:30', end: '08:10', title: 'Run, 5 km easy', kind: 'life', done: true },
    { start: '09:00', end: '10:30', title: 'ECN 451 lecture', sub: 'Faculty Hall 2', kind: 'class', done: true },
    { start: '10:45', end: '11:45', title: 'ECN 459 · Heteroskedasticity', sub: 'Tide · 55 of 60 min · 41 cards', kind: 'tide', done: true, progress: 0.92 },
    { start: '12:00', end: '12:15', title: 'Rank stand-up', sub: 'Teams', kind: 'work', done: true },
    { start: '13:00', end: '14:30', title: 'Rank onboarding recording → notes', sub: 'Work agent drafted it · needs your read', kind: 'work', done: true },
    { start: '14:30', end: '15:20', title: 'ECN 459 · Past paper 2024, Q1–4', sub: 'Tide · 10 of 50 min', kind: 'tide', now: true, progress: 0.2 },
    { start: '15:30', end: '16:15', title: 'Pay Remita fee', sub: 'RRR not generated yet', kind: 'task' },
    { start: '17:00', end: '17:45', title: 'BofA · Behavioural stories', sub: 'With Career · 3 left to draft', kind: 'career' },
    { start: '18:30', end: '19:30', title: 'Gym · Push', kind: 'life' },
    { start: '20:00', end: '21:00', title: 'ECN 451 · Problem set 6', sub: 'Tide · due Fri 17:00', kind: 'tide' },
    { start: '21:15', end: '22:00', title: 'Review Recon v1 PR #2', sub: 'Promised Kehinde by 22:00', kind: 'work' },
    { start: '23:30', end: '23:30', title: 'Wind down', kind: 'life' },
  ],

  /* Week: Mon 30 Nov → Sun 6 Dec, plus the test on Mon 7 Dec. Hours as decimal. */
  week: {
    days: ['Mon 30', 'Tue 1', 'Wed 2', 'Thu 3', 'Fri 4', 'Sat 5', 'Sun 6'],
    todayIndex: 3,
    blocks: [
      { d: 0, s: 9, e: 10.5, t: 'ECN 459 lecture', k: 'class' },
      { d: 0, s: 11, e: 12.5, t: 'ECN 459 · OLS review', k: 'tide', done: true },
      { d: 0, s: 14, e: 17, t: 'Rank · Metrics deck', k: 'work', done: true },
      { d: 1, s: 9, e: 10.5, t: 'ECN 451 lecture', k: 'class' },
      { d: 1, s: 11, e: 12, t: 'ECN 459 · IV', k: 'tide', missed: true },
      { d: 1, s: 13, e: 17, t: 'Rank · Recon v1', k: 'work', done: true },
      { d: 1, s: 19, e: 20, t: 'Bridge cohort call', k: 'career', done: true },
      { d: 2, s: 9, e: 10.5, t: 'ECN 459 lecture', k: 'class' },
      { d: 2, s: 11, e: 12.5, t: 'ECN 451 · PS6 Q1–3', k: 'tide', done: true },
      { d: 2, s: 14, e: 17, t: 'Rank · Analytics', k: 'work', done: true },
      { d: 3, s: 9, e: 10.5, t: 'ECN 451 lecture', k: 'class' },
      { d: 3, s: 10.75, e: 11.75, t: 'ECN 459 · Heterosk.', k: 'tide', done: true },
      { d: 3, s: 13, e: 14.5, t: 'Rank · Notes', k: 'work', done: true },
      { d: 3, s: 14.5, e: 15.33, t: 'ECN 459 · Past paper', k: 'tide', now: true },
      { d: 3, s: 17, e: 17.75, t: 'BofA · Stories', k: 'career' },
      { d: 3, s: 20, e: 21, t: 'ECN 451 · PS6', k: 'tide' },
      { d: 4, s: 9, e: 10.5, t: 'ECN 459 · IV (moved)', k: 'tide', proposed: true },
      { d: 4, s: 11, e: 12, t: 'Rank sync', k: 'work' },
      { d: 4, s: 14, e: 15.5, t: 'ECN 459 · Past paper 2023', k: 'tide', proposed: true },
      { d: 4, s: 17, e: 18, t: 'BofA · Mock 1', k: 'career', proposed: true },
      { d: 5, s: 10, e: 12, t: 'ECN 459 · Timed paper', k: 'tide', proposed: true },
      { d: 5, s: 11, e: 12, t: 'Bridge workshop', k: 'career', clash: true },
      { d: 5, s: 14, e: 15, t: 'BofA · Mock 2', k: 'career', proposed: true },
      { d: 6, s: 15, e: 16.5, t: 'ECN 459 · Weak spots', k: 'tide', proposed: true },
      { d: 6, s: 17, e: 17.5, t: 'Bridge reflection', k: 'career' },
    ],
  },

  /* Tide sync: what the study app reports back. */
  tide: {
    weekGoalH: 22.5, weekPlannedSoFarH: 14, weekDoneH: 8.6,
    deck: 'ECN 459 · Econometrics', recall: 0.78, weakest: ['Instrumental variables', 'Heteroskedasticity-robust SE', 'F-test restrictions'],
    sessionNow: { title: 'Past paper 2024, Q1–4', elapsed: 10, total: 50 },
  },

  /* Chart: study hours this week by course, from Tide. Thu partial. */
  studyChart: {
    title: 'Study this week',
    unit: 'h',
    series: [
      { key: 'e459', name: 'ECN 459' },
      { key: 'e451', name: 'ECN 451' },
      { key: 'bridge', name: 'Bridge' },
    ],
    planned: [3.5, 4, 3, 3.5, 3, 3.5, 2],
    rows: [
      { day: 'Mon', e459: 2, e451: 1, bridge: 0 },
      { day: 'Tue', e459: 0, e451: 0.5, bridge: 1 },
      { day: 'Wed', e459: 1, e451: 1.5, bridge: 0 },
      { day: 'Thu', e459: 1.1, e451: 0, bridge: 0.5, partial: true },
      { day: 'Fri', e459: 0, e451: 0, bridge: 0, future: true },
      { day: 'Sat', e459: 0, e451: 0, bridge: 0, future: true },
      { day: 'Sun', e459: 0, e451: 0, bridge: 0, future: true },
    ],
  },

  /* The proposed schedule Plain presents in chat (needs approval). */
  proposal: [
    { day: 'Fri 4', start: '09:00', end: '10:30', title: 'ECN 459 · Instrumental variables', note: 'Replaces the block you missed on Tuesday', kind: 'tide' },
    { day: 'Fri 4', start: '14:00', end: '15:30', title: 'ECN 459 · Past paper 2023', note: 'Tide timed mode', kind: 'tide' },
    { day: 'Fri 4', start: '17:00', end: '18:00', title: 'BofA · Mock interview 1', note: 'Career runs it, voice', kind: 'career' },
    { day: 'Sat 5', start: '09:00', end: '11:00', title: 'ECN 459 · Full timed paper', note: 'Moved earlier: Bridge workshop at 11:00', kind: 'tide' },
    { day: 'Sat 5', start: '14:00', end: '15:00', title: 'BofA · Mock interview 2', note: 'Technical + "why BofA"', kind: 'career' },
    { day: 'Sun 6', start: '15:00', end: '16:30', title: 'ECN 459 · Weak spots', note: 'Tide picks the cards you miss most', kind: 'tide' },
  ],

  tasks: [
    { title: 'Send Henry the onboarding notes', when: 'Today', area: 'Rank', due: 'Fri' },
    { title: 'Generate Remita RRR and pay fee', when: 'Today', area: 'School', due: 'Fri 4 Dec', urgent: true },
    { title: 'ECN 451 problem set 6', when: 'Today', area: 'School', due: 'Fri 17:00' },
    { title: 'Review Recon v1 PR #2', when: 'Today', area: 'Rank', due: '22:00' },
    { title: 'Bridge week 6 reflection', when: 'Sunday', area: 'Bridge', due: 'Sun' },
    { title: 'Print BofA Superday confirmation', when: 'Monday', area: 'Career', due: 'Tue 8 Dec' },
  ],

  inbox: [
    { id: 'n1', from: 'plain', kind: 'noticed', time: '14:12', unread: true,
      title: 'You missed Tuesday’s ECN 459 block',
      body: 'Instrumental variables is your weakest Tide deck (52% recall) and the test is Monday 10:00. I’ve found 90 minutes on Friday morning.',
      actions: ['Move it to Fri 09:00', 'Not now'] },
    { id: 'n2', from: 'work', kind: 'result', time: '14:36', unread: true,
      title: 'Rank onboarding notes are ready',
      body: 'One page: 7 decisions, 4 owners, 2 open questions for Henry. Watched the full 48-minute recording.',
      actions: ['Read notes', 'Send to Henry…'] },
    { id: 'n3', from: 'plain', kind: 'deadline', time: '13:05', unread: true,
      title: 'Remita fee closes tomorrow',
      body: 'Second-semester fee, ₦185,000, closes Fri 4 Dec at 23:59. No RRR yet. Generating one takes about 5 minutes on the portal.',
      actions: ['Open the portal', 'Remind me tonight'] },
    { id: 'n4', from: 'career', kind: 'result', time: '11:50',
      title: 'BofA Superday confirmed',
      body: 'Tue 8 Dec, 14:00, three back-to-back interviews. I’ve drafted 5 of 8 STAR stories from your CV and Rank work.',
      actions: ['See stories'] },
    { id: 'n5', from: 'tide', kind: 'tide', time: '11:46',
      title: 'Tide: Heteroskedasticity, 55 min',
      body: '41 cards, 92% recall, up from 71% last week. Logged against today’s plan.',
      actions: [] },
    { id: 'n6', from: 'plain', kind: 'brief', time: '07:30',
      title: 'Morning brief',
      body: 'Three things matter today: ECN 459 practice, the Rank notes, and the Remita fee. Bed by 23:30.',
      actions: ['Open brief'] },
    { id: 'n7', from: 'plain', kind: 'mail', time: 'Yesterday',
      title: 'Kehinde asked about Recon v1',
      body: '“Can you look at PR #2 before tomorrow’s sync?” I drafted a reply saying tonight by 22:00.',
      actions: ['Review draft'] },
  ],

  brief: {
    greeting: 'Good afternoon, Divine.',
    lede: 'Monday’s ECN 459 test is the thing to protect this week. You’re 5.4 hours behind your study plan, mostly from Tuesday. Everything else is on track.',
    items: [
      { label: 'Study', text: '8.6 of 14 h planned so far this week. Past paper Q1–4 is running in Tide now.' },
      { label: 'Rank', text: 'Onboarding notes drafted and waiting for your read. PR #2 review promised by 22:00.' },
      { label: 'Career', text: 'BofA Superday Tue 8 Dec. 5 of 8 stories drafted.' },
      { label: 'Money', text: 'Remita fee, ₦185,000, closes tomorrow, Fri 4 Dec. No RRR yet.' },
      { label: 'Body', text: 'Ran 5 km. Slept 6 h 40 m, 50 min short. Gym at 18:30.' },
    ],
  },

  chat: {
    user1: 'Help me plan the next four days. ECN 459 test is Monday at 10, BofA Superday is Tuesday, and Henry wants the Rank notes tomorrow.',
    plainIntro: 'Here’s how I’d split it. School is building the revision plan from your Tide decks, Career is prepping the Superday, and Work has the recording.',
    delegations: [
      { agent: 'school', task: 'ECN 459 revision plan from Tide decks and the 2023–24 past papers', state: 'done', took: '1m 12s', result: '6 blocks, 7.5 h, weighted to IV and robust SE', steps: ['Read Tide: 3 decks, 412 cards', 'Read 2 past papers from Drive', 'Checked your calendar Fri–Sun'] },
      { agent: 'work', task: 'Watch the Rank onboarding recording and write one page', state: 'done', took: '6m 40s', result: '7 decisions, 4 owners, 2 open questions', steps: ['Read Drive’s transcript, 48 min', 'Matched names on screen', 'Drafted notes in Things'] },
      { agent: 'career', task: 'BofA Superday: 8 STAR stories and two mock slots', state: 'running', took: '2m 05s', result: 'Drafting story 6 of 8', steps: ['Read your CV and Rank work', 'Pulled the BofA job description', 'Drafting story 6: “a time you were wrong”'] },
    ],
    plainSummary: 'You’re 5.4 h behind on study, mostly Tuesday’s missed IV block. The plan below catches up by Sunday without touching Saturday’s Bridge workshop.',
    approval: {
      title: 'Add 6 blocks to your calendar',
      detail: '7.5 h of study and 2 h of mock interviews, Fri 4 – Sun 6. Each study block opens its Tide session when it starts.',
      calendar: 'Calendar · Personal',
      primary: 'Add 6 blocks', secondary: 'Adjust',
    },
    user2: 'Looks good. What’s left on the Remita fee?',
  },

  /* Tasks board (Things 4 underneath). Lists are statuses; areas are boards.
     assignee: 'me' or an agent id. agent: { state: working | needs | done, note }.
     due.days: days from today (Thu 3 Dec). source: where the to-do was caught. */
  board: {
    lists: [
      { id: 'inbox', name: 'Inbox', hint: 'Caught from Mail, WhatsApp and Teams' },
      { id: 'week', name: 'This week' },
      { id: 'doing', name: 'Doing' },
      { id: 'waiting', name: 'Waiting' },
      { id: 'done', name: 'Done' },
    ],
    areas: [
      { id: 'school', name: 'School' }, { id: 'rank', name: 'Rank' },
      { id: 'career', name: 'Career' }, { id: 'life', name: 'Life' },
    ],
    /* label hue slots: 1 blue, 2 aqua, 3 plum match the study chart's course colours */
    labels: {
      e459: { name: 'ECN 459', hue: 1 }, e451: { name: 'ECN 451', hue: 2 }, bridge: { name: 'Bridge', hue: 3 },
      exam: { name: 'Exam', hue: 'accent' }, money: { name: 'Money', hue: 'ochre' },
      recon: { name: 'Recon v1', hue: 'slate' }, analytics: { name: 'Analytics', hue: 'slate' }, onboarding: { name: 'Onboarding', hue: 'slate' },
      bofa: { name: 'BofA', hue: 'ochre' }, cv: { name: 'CV', hue: 'slate' },
      errand: { name: 'Errand', hue: 'green' }, family: { name: 'Family', hue: 'green' },
    },
    cards: [
      { id: 'c1', list: 'doing', area: 'school', title: 'ECN 459 · Past paper 2024, Q1–4', labels: ['e459', 'exam'], assignee: 'me',
        due: { label: 'Mon 7 Dec', days: 4 }, source: { kind: 'tide' }, tide: { scope: 'folder:School/ECN459', topic: 'Past paper 2024' },
        desc: 'Timed in Tide, 50 minutes. Running now: 10 of 50 min.',
        checklist: [['Q1 · OLS assumptions', true], ['Q2 · Heteroskedasticity test', false], ['Q3 · IV estimator', false], ['Q4 · F-test restrictions', false]],
        activity: [['plain', 'Planned it for 14:30 today', '07:30'], ['tide', 'Session started', '14:30'], ['tide', 'Q1 marked: 4 of 5', '14:39']] },
      { id: 'c2', list: 'week', area: 'school', title: 'Generate Remita RRR and pay the fee', labels: ['money'], assignee: 'me',
        due: { label: 'Fri 4 Dec', days: 1, urgent: true }, source: { kind: 'mail', from: 'Bursary' }, planned: 'Today 15:30',
        desc: 'Second-semester fee, ₦185,000. The portal closes Fri 4 Dec at 23:59. Plain can generate the RRR and stop at the payment page.',
        checklist: [['Log in to the Remita portal', false], ['Generate the RRR', false], ['Pay ₦185,000', false], ['Upload the receipt to the student portal', false]],
        activity: [['plain', 'Caught it from the Bursary’s email', 'Tue'], ['plain', 'Planned 15:30 today', '07:30']] },
      { id: 'c3', list: 'week', area: 'school', title: 'ECN 451 · Problem set 6', labels: ['e451'], assignee: 'me',
        due: { label: 'Fri 17:00', days: 1 }, source: { kind: 'tide' }, tide: { scope: 'folder:School/ECN451', topic: 'Problem set 6' }, planned: 'Tonight 20:00',
        checklist: [['Q1', true], ['Q2', true], ['Q3', true], ['Q4', false], ['Q5', false], ['Q6', false]],
        activity: [['tide', 'Q1–3 logged, 1 h 30 m', 'Wed'], ['plain', 'Planned Q4–6 for 20:00 tonight', '07:30']] },
      { id: 'c4', list: 'week', area: 'school', title: 'ECN 459 · Instrumental variables catch-up', labels: ['e459'], assignee: 'me',
        due: { label: 'Mon 7 Dec', days: 4 }, source: { kind: 'plain' }, tide: { scope: 'folder:School/ECN459', topic: 'Instrumental variables' }, planned: 'Fri 09:00',
        desc: 'Replaces Tuesday’s missed block. Weakest topic in Tide: 52% recall.',
        activity: [['school', 'Moved from Tue 11:00, which you missed', '14:12']] },
      { id: 'c5', list: 'week', area: 'school', title: 'ECN 459 · Full timed paper (2023)', labels: ['e459', 'exam'], assignee: 'me',
        due: { label: 'Sat 5 Dec', days: 2 }, source: { kind: 'plain' }, tide: { scope: 'folder:School/ECN459', topic: 'Past paper 2023' }, planned: 'Sat 09:00' },
      { id: 'c6', list: 'inbox', area: 'school', title: 'Bridge week 6 reflection', labels: ['bridge'], assignee: 'me',
        due: { label: 'Sun 6 Dec', days: 3 }, source: { kind: 'mail', from: 'Bridge cohort' } },
      { id: 'c7', list: 'waiting', area: 'school', title: 'Dr Okafor: is PS6 Q5 a typo?', labels: ['e451'], assignee: 'me',
        source: { kind: 'mail', from: 'You' }, waiting: 'Sent Tue 18:04 · no reply yet' },
      { id: 'c8', list: 'done', area: 'school', title: 'ECN 459 revision plan', labels: ['e459'], assignee: 'school', done: true,
        agent: { state: 'done', note: '6 blocks, 7.5 h, weighted to IV and robust SE' }, source: { kind: 'plain' } },

      { id: 'c9', list: 'week', area: 'rank', title: 'Review Recon v1 PR #2', labels: ['recon'], assignee: 'me',
        due: { label: 'Today 22:00', days: 0, urgent: true }, source: { kind: 'teams', from: 'Kehinde' }, planned: 'Tonight 21:15',
        checklist: [['Read the diff, 14 files', false], ['Run it on November data', false], ['Leave the review on GitHub', false]] },
      { id: 'c10', list: 'doing', area: 'rank', title: 'Send Henry the onboarding notes', labels: ['onboarding'], assignee: 'work',
        due: { label: 'Fri 4 Dec', days: 1 }, source: { kind: 'teams', from: 'Henry' },
        agent: { state: 'needs', note: 'Notes ready: 7 decisions, 4 owners, 2 open questions' },
        checklist: [['Watch the 48-minute recording', true], ['Draft one page', true], ['Divine reads it', false], ['Send to Henry', false]],
        activity: [['plain', 'Handed this to Work', '13:00'], ['work', 'Read Drive’s transcript, 48 min', '13:02'], ['work', 'Drafted the notes in Things', '14:36']] },
      { id: 'c11', list: 'week', area: 'rank', title: 'Metrics deck: churn cohorts slide', labels: ['analytics'], assignee: 'me',
        due: { label: 'Mon 7 Dec', days: 4 }, source: { kind: 'teams', from: 'Henry' } },
      { id: 'c12', list: 'inbox', area: 'rank', title: 'Reply to Kehinde about Friday’s sync', labels: ['recon'], assignee: 'plain',
        source: { kind: 'teams', from: 'Kehinde' }, agent: { state: 'needs', note: 'Draft ready: “Tonight by 22:00, then we can sync Friday.”' } },
      { id: 'c13', list: 'waiting', area: 'rank', title: 'Looker access for the analytics workspace', labels: ['analytics'], assignee: 'me',
        source: { kind: 'teams', from: 'IT' }, waiting: 'Asked IT Tue · ticket #4471' },
      { id: 'c14', list: 'done', area: 'rank', title: 'Onboarding recording → notes', labels: ['onboarding'], assignee: 'work', done: true,
        agent: { state: 'done', note: 'One page, 6m 40s' }, source: { kind: 'plain' } },

      { id: 'c15', list: 'doing', area: 'career', title: 'BofA Superday · 8 STAR stories', labels: ['bofa'], assignee: 'career',
        due: { label: 'Tue 8 Dec', days: 5 }, source: { kind: 'plain' },
        agent: { state: 'working', note: 'Drafting story 6 of 8: “a time you were wrong”', progress: 0.68 },
        checklist: [['Leading without authority', true], ['A time you failed', true], ['Conflict in a team', true], ['Messy data at Rank', true], ['Tight deadline: Recon v1', true], ['A time you were wrong', false], ['Why BofA', false], ['Why markets', false]],
        activity: [['plain', 'Handed this to Career', '11:50'], ['career', 'Read your CV and Rank work', '11:52'], ['career', 'Pulled the BofA job description', '11:55'], ['career', 'Drafting story 6', '14:38']] },
      { id: 'c16', list: 'week', area: 'career', title: 'Print the Superday confirmation', labels: ['bofa'], assignee: 'me',
        due: { label: 'Tue 8 Dec', days: 5 }, source: { kind: 'mail', from: 'BofA Campus' } },
      { id: 'c17', list: 'week', area: 'career', title: 'BofA mock interview 1', labels: ['bofa'], assignee: 'career',
        due: { label: 'Fri 4 Dec', days: 1 }, planned: 'Fri 17:00', source: { kind: 'plain' }, desc: 'Career runs it by voice, 45 minutes.' },
      { id: 'c18', list: 'inbox', area: 'career', title: 'Thank-you notes after the Superday', labels: ['bofa'], assignee: 'me',
        source: { kind: 'whatsapp', from: 'Ada' }, desc: '“Send thank-you notes within 24 hours, keep them short.” Ada, on WhatsApp.' },
      { id: 'c19', list: 'inbox', area: 'career', title: 'Add Recon v1 to the CV', labels: ['cv'], assignee: 'me', source: { kind: 'plain' } },
      { id: 'c20', list: 'week', area: 'career', title: 'Bridge workshop: read the case', labels: ['bridge'], assignee: 'me',
        due: { label: 'Sat 11:00', days: 2 }, source: { kind: 'mail', from: 'Bridge cohort' } },

      { id: 'c21', list: 'inbox', area: 'life', title: 'Book a haircut before Tuesday', labels: ['errand'], assignee: 'me',
        due: { label: 'Mon 7 Dec', days: 4 }, source: { kind: 'whatsapp', from: 'Tunde' }, desc: '“Barber has Sat 16:00 or Mon 18:00 free.” Tunde, on WhatsApp.' },
      { id: 'c22', list: 'week', area: 'life', title: 'Call Mum back', labels: ['family'], assignee: 'me',
        due: { label: 'Sun 6 Dec', days: 3 }, source: { kind: 'whatsapp', from: 'Mum' } },
      { id: 'c23', list: 'week', area: 'life', title: 'Buy printer ink', labels: ['errand'], assignee: 'me',
        due: { label: 'Mon 7 Dec', days: 4 }, source: { kind: 'plain' }, desc: 'Needed to print the Superday confirmation.' },
      { id: 'c24', list: 'done', area: 'life', title: 'Renew gym membership', labels: ['errand'], assignee: 'me', done: true, source: { kind: 'mail', from: 'PureGym' } },
    ],
  },

  /* Menu bar extra */
  menubar: {
    next: { time: '15:30', title: 'Pay Remita fee', in: 'in 50 min' },
    nowBlock: { title: 'ECN 459 · Past paper 2024', left: '40 min left', progress: 0.2 },
    working: [
      { agent: 'career', text: 'Drafting STAR story 6 of 8' },
      { agent: 'work', text: 'Notes ready for your read' },
    ],
  },
};
