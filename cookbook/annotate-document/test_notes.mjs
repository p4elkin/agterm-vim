// Regression checks for assets/notes.js, the page's decisions without the DOM: node --test test_notes.mjs
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('./assets/notes.js', import.meta.url), 'utf8');
const context = {};
vm.runInNewContext(source, context);
const rules = context.noteRules;

// the page passes {lines, note} in noteKeys order: lines null for the file note, else "12" or "12-15"
const own = (...items) => items.map(([lines, note]) => ({lines, note}));
const doc = (kinds) => ({path: 'docs/plans/x.md', kinds});

// the text the opt-in plan viewer slice puts in chat-reader testdata: a file note, an ask on a range, and a comment
// whose body holds a line the record format escapes
const FIXTURE = [
  '## docs/plans/x.md (file-level)',
  '<!-- webrev N4 comment -->',
  'split this plan in two',
  '',
  '## docs/plans/x.md:12-15 ( )',
  '<!-- webrev N3 ask -->',
  'why not cache this?',
  '',
  '## docs/plans/x.md:40 ( )',
  '<!-- webrev N1 comment -->',
  'two lines,',
  ' ## and one that looks like a header',
  '',
].join('\n');
const FIXTURE_NOTES = own(
  [null, {text: 'split this plan in two', kind: 'comment', id: 'N4'}],
  ['12-15', {text: 'why not cache this?', kind: 'ask', id: 'N3'}],
  ['40', {text: 'two lines,\n## and one that looks like a header', kind: 'comment', id: 'N1'}],
);

// chat-reader's parser (chat-reader/internal/annotate/parse.go) with the marker rule the plan gives it: the marker is
// read on the first body line only, and comes off the comment
const HEADER = /^## (.+?)(?::(\d+)(?:-(\d+))?)? \((file-level|\+|-| )\)$/;
const MARKER = /^<!-- webrev (N[1-9][0-9]*) (ask|comment) -->$/;
const parseRecords = (text) => {
  const out = [];
  let cur = null;
  const flush = () => {
    if (!cur) return;
    if (cur.body.length && cur.body[cur.body.length - 1] === '') cur.body.pop();
    const m = MARKER.exec(cur.body[0] || '');
    if (m) cur.body.shift();
    out.push({file: cur.file, line: cur.line, endLine: cur.endLine, type: cur.type, id: m ? m[1] : '', kind: m ? m[2] : '',
      comment: cur.body.join('\n')});
    cur = null;
  };
  const lines = text.split('\n');
  if (lines[lines.length - 1] === '') lines.pop();
  for (const line of lines) {
    const h = line.startsWith('## ') && HEADER.exec(line);
    if (h) {
      flush();
      const file = h[4] === 'file-level';
      cur = {file: h[1], line: file ? 0 : Number(h[2]), endLine: file ? 0 : Number(h[3] || h[2]), type: file ? '' : h[4], body: []};
      continue;
    }
    assert.ok(cur, 'text before the first header: ' + JSON.stringify(line));
    cur.body.push(line.startsWith(' ') && line.trimStart().startsWith('## ') ? line.slice(1) : line);
  }
  flush();
  return out;
};

test('a new note is a comment', () => {
  const store = {next: 1};
  assert.deepEqual({...rules.newNote('fix this', store)}, {text: 'fix this', kind: 'comment', id: 'N1'});
  assert.equal(store.next, 2);
});

test('an edit keeps the id and takes the chosen kind', () => {
  const store = {next: 5};
  const note = {text: 'old', kind: 'comment', id: 'N2'};
  assert.deepEqual({...rules.editNote(note, 'new', 'ask', store)}, {text: 'new', kind: 'ask', id: 'N2'});
  assert.deepEqual({...rules.editNote(note, 'new', undefined, store)}, {text: 'new', kind: 'comment', id: 'N2'});
  assert.deepEqual({...rules.editNote(undefined, 'first', 'ask', store)}, {text: 'first', kind: 'ask', id: 'N5'});
  assert.equal(store.next, 6);
});

test('send needs no answered cards', () => {
  // an unanswered question blocks Submit; the page test 'an unanswered card refuses Submit and lets Send through'
  // shows it never reaches Send
  assert.equal(rules.submitBlocked(2), true);
  assert.equal(rules.submitBlocked(0), false);
  // the send decision sees the last sent snapshot and the new one, nothing about cards
  assert.equal(rules.sendDecision('', '## a.md:1 ( )\nx\n'), 'send');
  assert.equal(rules.sendDecision('## a.md:1 ( )\nx\n', '## a.md:1 ( )\ny\n'), 'send');
  // every note deleted after a send is a real snapshot too
  assert.equal(rules.sendDecision('## a.md:1 ( )\nx\n', ''), 'send');
});

test('an unchanged snapshot is nothing new', () => {
  assert.equal(rules.sendDecision('## a.md:1 ( )\nx\n', '## a.md:1 ( )\nx\n'), 'nothing new');
  // a page with nothing written has nothing to send
  assert.equal(rules.sendDecision('', ''), 'nothing new');
});

test('a sent reply is sent', () => {
  assert.equal(rules.afterSendReply({ok: true}, 0).action, 'sent');
  assert.equal(rules.afterSendReply({ok: true}, 1).action, 'sent');
});

test('a first 404 on send is retried once', () => {
  assert.deepEqual({...rules.afterSendReply({status: 404}, 0)}, {action: 'retry', delay: 2000});
  const second = rules.afterSendReply({status: 404}, 1);
  assert.equal(second.action, 'refused');
});

test('a refused send hides Send and gives the message', () => {
  const message = 'This agterm cannot send; Submit still sends everything';
  const refusals = [
    // an app that predates the command cannot decode it (ControlWire.invalidRequestMessage names the cmd)
    'invalid request: Cannot initialize Command from invalid String value session.overlay.send',
    'unknown command session.overlay.send',
    // a build whose bridge does not let a page send
    'session.overlay.send cannot be sent from a page',
    // the forwarding refusal of a headless origin whose presenting Mac predates the command
    'session.overlay.send cannot be forwarded: the presenting Mac is too old for it',
    // a page shown for another Mac
    'send on the Mac that opened the page',
  ];
  for (const error of refusals) {
    assert.deepEqual({...rules.afterSendReply({bridge: true, error}, 0)}, {action: 'refused', message}, error);
  }
  // an old page server: no route (404 twice) or no method (405)
  assert.deepEqual({...rules.afterSendReply({status: 404}, 1)}, {action: 'refused', message});
  assert.deepEqual({...rules.afterSendReply({status: 405}, 0)}, {action: 'refused', message});
});

test('any other bridge error keeps Send', () => {
  for (const error of ['session.overlay.send cannot be forwarded: the presenting Mac left', 'not connected', 'no overlay',
    'invalid request: value is required', '']) {
    const step = rules.afterSendReply({bridge: true, error}, 0);
    assert.equal(step.action, 'failed', error);
    assert.equal(step.message, 'send failed: ' + (error || 'no answer'));
  }
});

test('a passing failure keeps Send', () => {
  for (const reply of [{status: 500}, {status: 502}, {error: 'Load failed'}, {status: 409}]) {
    const step = rules.afterSendReply(reply, 0);
    assert.equal(step.action, 'failed', JSON.stringify(reply));
    assert.match(step.message, /^send failed: /);
  }
  assert.match(rules.afterSendReply({status: 409}, 0).message, /already submitted/);
});

test('the marker line of an ask note', () => {
  assert.equal(rules.markerLine({text: 'why?', kind: 'ask', id: 'N3'}), '<!-- webrev N3 ask -->');
  assert.equal(rules.markerLine({text: 'ok', kind: 'comment', id: 'N12'}), '<!-- webrev N12 comment -->');
});

test('ids never reuse a deleted number', () => {
  const store = {next: 1};
  const a = rules.newNote('a', store);
  const b = rules.newNote('b', store);
  assert.deepEqual([a.id, b.id], ['N1', 'N2']);
  // b is deleted: the counter stays where it is, so the next note is N3, and a note added above keeps no number
  assert.equal(rules.newNote('c', store).id, 'N3');
  // a reload restores the counter from storage, or from the highest kept id when storage lost it
  const restored = rules.restoreNotes([['1', a], ['5', {text: 'c', kind: 'ask', id: 'N3'}]], {next: 1});
  assert.equal(rules.newNote('d', restored.store).id, 'N4');
  const kept = rules.restoreNotes([['1', a]], {next: 9});
  assert.equal(rules.newNote('d', kept.store).id, 'N9');
});

test('a string restored from an older draft becomes a comment', () => {
  const store = {next: 1};
  assert.deepEqual({...rules.noteValue('old text', store)}, {text: 'old text', kind: 'comment', id: 'N1'});
  assert.deepEqual({...rules.noteValue({text: 'kept', kind: 'ask', id: 'N7'}, store)}, {text: 'kept', kind: 'ask', id: 'N7'});
  assert.equal(store.next, 8);
  assert.equal(rules.noteValue({text: 'odd', kind: 'question', id: 'N2'}, store).kind, 'comment');
  assert.equal(rules.noteValue(42, store), null);
  // an upgraded string never takes the number of an object restored after it
  const {notes} = rules.restoreNotes([['1', 'old'], ['2', {text: 'new', kind: 'ask', id: 'N1'}]], {next: 1});
  // arrays made in the vm context are compared as plain data
  assert.deepEqual(JSON.parse(JSON.stringify(notes.map(([k, n]) => [k, n.id]))), [['1', 'N2'], ['2', 'N1']]);
});

test('the snapshot matches the chat-reader grammar', () => {
  assert.equal(rules.snapshot(doc(true), FIXTURE_NOTES, null), FIXTURE);
  assert.deepEqual(parseRecords(FIXTURE), [
    {file: 'docs/plans/x.md', line: 0, endLine: 0, type: '', id: 'N4', kind: 'comment', comment: 'split this plan in two'},
    {file: 'docs/plans/x.md', line: 12, endLine: 15, type: ' ', id: 'N3', kind: 'ask', comment: 'why not cache this?'},
    {file: 'docs/plans/x.md', line: 40, endLine: 40, type: ' ', id: 'N1', kind: 'comment',
      comment: 'two lines,\n## and one that looks like a header'},
  ]);
});

test('the json snapshot gives each note its id and kind', () => {
  const replies = [{id: 'A1', lines: '3', picks: ['yes'], text: ''}];
  assert.equal(rules.snapshot(doc(true), FIXTURE_NOTES.slice(0, 2), replies), JSON.stringify({path: 'docs/plans/x.md', notes: [
    {lines: null, text: 'split this plan in two', id: 'N4', kind: 'comment'},
    {lines: '12-15', text: 'why not cache this?', id: 'N3', kind: 'ask'},
  ], replies}));
});

test('without note kinds the snapshot is the record text of before', () => {
  // literals from the page's output() and result() before notes.js, for the same notes
  assert.equal(rules.snapshot(doc(false), FIXTURE_NOTES, null), [
    '## docs/plans/x.md (file-level)',
    'split this plan in two',
    '',
    '## docs/plans/x.md:12-15 ( )',
    'why not cache this?',
    '',
    '## docs/plans/x.md:40 ( )',
    'two lines,',
    ' ## and one that looks like a header',
    '',
  ].join('\n'));
  assert.equal(rules.snapshot(doc(false), [], null), '');
  assert.equal(rules.snapshot(doc(false), FIXTURE_NOTES.slice(1, 2), []),
    '{"path":"docs/plans/x.md","notes":[{"lines":"12-15","text":"why not cache this?"}],"replies":[]}');
});

test('the editor hint offers save and send only while Send is there', () => {
  assert.equal(rules.editorHint(true), '⌘↵ save · ⇧⌘↵ save and send · esc cancel');
  assert.equal(rules.editorHint(false), '⌘↵ save · esc cancel');
});

test('a press while a send is in flight sends the latest snapshot after it', () => {
  let s = {lastSent: '', inFlight: null, again: false};
  let r = rules.sendPress(s, 'one');
  assert.equal(r.act, 'post');
  assert.equal(r.state.inFlight, 'one');
  r = rules.sendPress(r.state, 'two');
  assert.equal(r.act, 'queued');
  // the first send lands: the latest is not what went, so it goes next, with no "Sent" for the older one
  r = rules.sendSettled(r.state, {action: 'sent'}, 'two');
  assert.equal(r.act, 'post');
  assert.equal(r.state.inFlight, 'two');
  assert.equal(r.state.lastSent, 'one');
  r = rules.sendSettled(r.state, {action: 'sent'}, 'two');
  assert.deepEqual([r.act, r.state.lastSent, r.state.inFlight], ['sent', 'two', null]);
  // a press queued for a snapshot equal to what went is answered by that send
  s = rules.sendPress(rules.sendPress({lastSent: '', inFlight: null, again: false}, 'a').state, 'a').state;
  assert.equal(rules.sendSettled(s, {action: 'sent'}, 'a').act, 'sent');
});

test('a landed send that is not the latest says nothing', () => {
  // the user saved more while it flew but did not press Send again
  const s = rules.sendPress({lastSent: '', inFlight: null, again: false}, 'one').state;
  const r = rules.sendSettled(s, {action: 'sent'}, 'two');
  assert.deepEqual([r.act, r.state.lastSent, r.state.inFlight], ['quiet', 'one', null]);
});

test('a failed send keeps the last sent snapshot and drops the queued press', () => {
  let s = rules.sendPress({lastSent: 'old', inFlight: null, again: false}, 'new').state;
  s = rules.sendPress(s, 'newer').state;
  const r = rules.sendSettled(s, {action: 'failed', message: 'send failed: HTTP 500'}, 'newer');
  assert.deepEqual([r.act, r.state.lastSent, r.state.inFlight, r.state.again], ['failed', 'old', null, false]);
  assert.equal(rules.sendSettled(s, {action: 'refused'}, 'newer').act, 'refused');
});

// the room panel: pullStep is the pull loop's next state, placeMessage where one pushed message shows
const pullStart = () => rules.pullStart();
const inbox = (messages, last, newest) => ({ok: true, inbox: {messages, last, newest}});
const msg = (seq, value) => ({seq, value: typeof value === 'string' ? value : JSON.stringify(value)});

test('a refused pull ends polling and never shows the panel', () => {
  const refusals = [
    // an app that predates the command cannot decode it, or one whose bridge does not let a page pull
    'invalid request: Cannot initialize Command from invalid String value session.overlay.pull',
    'unknown command session.overlay.pull',
    'session.overlay.pull cannot be sent from a page',
    'session.overlay.pull: this page has no bridge to read it',
    'session.overlay.pull cannot be forwarded: the presenting Mac is too old for it',
    'pull on the Mac that opened the page',
  ];
  for (const error of refusals) {
    const step = rules.pullStep(pullStart(), {bridge: true, error});
    assert.equal(step.next, null, error);
    assert.equal(step.state.shown, false, error);
    assert.equal(step.state.stopped, true, error);
  }
  // a refusal after messages arrived stops the pulling but keeps what is shown
  const shown = rules.pullStep(pullStart(), inbox([msg(1, {text: 'hi'})], 1, 1)).state;
  const step = rules.pullStep(shown, {bridge: true, error: 'unknown command session.overlay.pull'});
  assert.deepEqual([step.next, step.state.shown], [null, true]);
});

test('three failed pulls in a row end polling', () => {
  let s = pullStart();
  for (const reply of [{status: 500}, {error: 'Load failed'}]) {
    const step = rules.pullStep(s, reply);
    assert.equal(step.next, 2000, JSON.stringify(reply));
    s = step.state;
  }
  // a bridge error that may pass counts as a failure, as on Send
  const third = rules.pullStep(s, {bridge: true, error: 'session.overlay.pull cannot be forwarded: the presenting Mac left'});
  assert.equal(third.next, null);
  assert.equal(third.state.stopped, true);
  // a success between failures starts the count again
  s = rules.pullStep(rules.pullStep(pullStart(), {status: 500}).state, {status: 500}).state;
  s = rules.pullStep(s, inbox([], 0, 0)).state;
  assert.equal(rules.pullStep(rules.pullStep(s, {status: 500}).state, {status: 500}).next, 2000);
});

test('a 404 before the first success is retried', () => {
  // a headless token is unbound for the first moments after the page opens
  const step = rules.pullStep(pullStart(), {status: 404});
  assert.deepEqual([step.next, step.state.shown, step.state.stopped], [2000, false, false]);
  // an old page server has no pull route and answers 404 for good: it counts toward the three
  const third = rules.pullStep(rules.pullStep(step.state, {status: 404}).state, {status: 404});
  assert.equal(third.next, null);
});

test('the panel shows after the first successful pull', () => {
  // a pull that carries nothing shows nothing: a page that never got a message never shows a panel
  const empty = rules.pullStep(pullStart(), inbox([], 0, 0));
  assert.deepEqual([empty.next, empty.state.shown, empty.messages.length], [2000, false, 0]);
  const step = rules.pullStep(empty.state, inbox([msg(1, {text: 'first'}), msg(2, {text: 'second'})], 2, 2));
  assert.equal(step.state.shown, true);
  assert.equal(step.state.after, 2);
  assert.deepEqual(step.messages.map((m) => m.seq), [1, 2]);
  // the next pull asks after the last seq, and an answer repeating an older seq adds nothing
  const again = rules.pullStep(step.state, inbox([msg(2, {text: 'second'}), msg(3, {text: 'third'})], 3, 3));
  assert.deepEqual(again.messages.map((m) => m.seq), [3]);
  assert.equal(again.state.after, 3);
});

test('a pull answer below newest pulls again at once', () => {
  const step = rules.pullStep(pullStart(), inbox([msg(1, {text: 'a'})], 1, 9));
  assert.equal(step.next, 0);
  assert.equal(step.state.after, 1);
  assert.equal(rules.pullStep(step.state, inbox([msg(9, {text: 'b'})], 9, 9)).next, 2000);
});

test('a message naming an existing note goes to its box and the panel', () => {
  const ids = ['N1', 'N3'];
  assert.equal(rules.placeMessage({text: 'because', note: 'N3', from: 'claude'}, ids), 'box and panel');
  // the feed names the id as the reply wrote it
  assert.equal(rules.placeMessage({text: 'because', note: 'n3'}, ids), 'box and panel');
});

test('a message naming a gone note goes to the panel only', () => {
  assert.equal(rules.placeMessage({text: 'about that', note: 'N2'}, ['N1', 'N3']), 'panel only');
  assert.equal(rules.placeMessage({text: 'a general answer'}, ['N1']), 'panel only');
  assert.equal(rules.placeMessage({text: 'x', note: 7}, ['N1']), 'panel only');
});

test('a message without text is dropped', () => {
  for (const m of [{}, {text: ''}, {text: '   '}, {text: 3}, {note: 'N1'}, null, 'text', ['text']]) {
    assert.equal(rules.placeMessage(m, ['N1']), 'drop', JSON.stringify(m));
  }
});

test('a pushed value is read as a message only when it is a JSON object', () => {
  assert.deepEqual({...rules.readMessage('{"text":"hi","note":"N1"}')}, {text: 'hi', note: 'N1'});
  for (const v of ['not json', '[1]', '"text"', '', null]) assert.equal(rules.readMessage(v), null, String(v));
});

test('a long message is clipped to six lines', () => {
  assert.equal(rules.longMessage('one\ntwo\nthree'), false);
  assert.equal(rules.longMessage(Array(7).fill('line').join('\n')), true);
  assert.equal(rules.longMessage('x'.repeat(2000)), true);
});

// shared.js on a stub page: enough DOM for the note store, the draft and Send, which these tests drive
const sharedSource = readFileSync(new URL('./assets/shared.js', import.meta.url), 'utf8');
const markdownSource = readFileSync(new URL('./assets/markdown-it-14.1.0.min.js', import.meta.url), 'utf8');
// storage is a Map the test may share between two loads, which is a reload of the same page
const loadPage = ({agentNotes = [], noteKinds = false, storage = new Map(), inbox = false, markdown = false} = {}) => {
  const els = new Map();
  // an element's querySelector answers the same child for the same selector, so a test can read what the page set
  const el = () => {
    const kids = new Map();
    const e = {innerHTML: '', textContent: '', value: '', hidden: false, disabled: false, dataset: {}, style: {setProperty() {}},
      classList: {toggle() {}, add() {}, remove() {}, contains: () => false}, addEventListener() {}, prepend() {},
      append() {}, focus() {}, remove() {}, scrollIntoView() {}, setAttribute() {}, removeAttribute() {}, children: []};
    e.appendChild = (c) => { e.children.push(c); return c; };
    e.querySelector = (sel) => { if (!kids.has(sel)) kids.set(sel, el()); return kids.get(sel); };
    return e;
  };
  const byId = (id) => { if (!els.has(id)) els.set(id, el()); return els.get(id); };
  const created = [];
  const make = () => { const e = el(); created.push(e); return e; };
  const data = {path: 'docs/x.md', nonce: 'n', style: 'terminal', agent_notes: agentNotes, note_kinds: noteKinds, send: true,
    inbox};
  const timers = [];
  const requests = [];
  const replies = [];
  const ctx = {
    JSON, Map, Set, Promise, Array, String, Number, Math, Error,
    getComputedStyle: () => ({getPropertyValue: () => ''}),
    document: {getElementById: (id) => (id === 'doc-data' ? {textContent: JSON.stringify(data)} : byId(id)),
      querySelector: () => el(), documentElement: el(), createElement: make},
    localStorage: {getItem: (k) => (storage.has(k) ? storage.get(k) : null), setItem: (k, v) => storage.set(k, String(v)),
      removeItem: (k) => storage.delete(k)},
    location: {pathname: '/t/x'},
    matchMedia: () => ({matches: false, addEventListener: () => {}}),
    setTimeout: (fn, ms) => { timers.push({fn, ms}); return timers.length; },
    clearTimeout: (id) => { if (timers[id - 1]) timers[id - 1].fn = null; },
    // the bridge: each request waits for the test to answer it, in order
    agterm: {request: (cmd, {args} = {}) => new Promise((resolve, reject) => {
      requests.push({cmd, value: args && args.value, args});
      replies.push({resolve, reject});
    })},
  };
  // the real markdown-it, as page.html and render.html inline it ahead of notes.js
  vm.runInNewContext((markdown ? markdownSource + '\n' : '') + source + '\n(() => {\n' + sharedSource + `
    function noteKeys() { return Array.from(notes.keys()).sort(); }
    function relayout() {}
    function reveal() {}
    function revealEditor() {}
    function fitArea() {}
    var NOTE_PLACEHOLDER = 'note';
    var renderedNotes = [];
    function renderNote(key) { renderedNotes.push(key); }
    function showNoteKey() {}
    page = {storeNote, sendNotes, submit, answers, notes, sendBtn, sendAvailable, result, output, cardOf, openTarget,
      restoreNotes, el: () => document.createElement('div'), startRoom, fillNote, renderedNotes};
  })()`, ctx);
  const settle = () => new Promise((r) => setImmediate(r));
  return {page: ctx.page, requests, timers, settle, el: byId, storage, created,
    answer: async (i, error, value = {}) => {
      if (error) replies[i].reject(new Error(error)); else replies[i].resolve(value);
      await settle();
    }};
};

test('Send posts the pending draft at once, so a close right after it hands back the sent note', async () => {
  const {page, requests, timers, settle} = loadPage();
  page.storeNote('1-1', 'just saved');
  page.sendNotes();
  await settle();
  const drafts = requests.filter((r) => r.cmd === 'session.overlay.draft');
  assert.deepEqual(drafts.map((r) => r.value), ['## docs/x.md:1 ( )\njust saved\n']);
  assert.deepEqual(requests.filter((r) => r.cmd === 'session.overlay.send').map((r) => r.value), ['## docs/x.md:1 ( )\njust saved\n']);
  // the 500 ms timer that would have posted it is cleared
  assert.ok(timers.every((t) => t.fn === null || t.ms !== 500));
});

test('Send hands over what Submit would send, a withdrawn --notes page included', async () => {
  const card = {id: 'A1', kind: 'question', text: 'q', lines: [1, 1], options: [], multi: false};
  const {page, requests, answer} = loadPage({agentNotes: [card]});
  const sends = () => requests.filter((r) => r.cmd === 'session.overlay.send').map((r) => r.value);
  // nothing written: nothing new, and the unanswered question does not block it
  page.sendNotes();
  assert.equal(page.sendBtn.textContent, 'Nothing new');
  page.storeNote('2-2', 'x');
  page.sendNotes();
  await answer(requests.findIndex((r) => r.cmd === 'session.overlay.send'));
  page.storeNote('2-2', '');
  page.sendNotes();
  assert.deepEqual(sends(), [
    '{"path":"docs/x.md","notes":[{"lines":"2","text":"x"}],"replies":[]}',
    '{"path":"docs/x.md","notes":[],"replies":[]}',
  ]);
});

test('a note saved and sent while a send flies goes next, and only the latest says Sent', async () => {
  const {page, requests, answer} = loadPage();
  const sendAt = (n) => requests.map((r, i) => [r, i]).filter(([r]) => r.cmd === 'session.overlay.send')[n];
  page.storeNote('1-1', 'one');
  page.sendNotes();
  page.storeNote('2-2', 'two');
  page.sendNotes();
  assert.equal(requests.filter((r) => r.cmd === 'session.overlay.send').length, 1);
  await answer(sendAt(0)[1]);
  assert.notEqual(page.sendBtn.textContent, 'Sent');
  assert.equal(sendAt(1)[0].value, '## docs/x.md:1 ( )\none\n\n## docs/x.md:2 ( )\ntwo\n');
  await answer(sendAt(1)[1]);
  assert.equal(page.sendBtn.textContent, 'Sent');
});

test('a refusal hides Send for good, a passing bridge error keeps it', async () => {
  let p = loadPage();
  p.page.storeNote('1-1', 'x');
  p.page.sendNotes();
  await p.answer(p.requests.findIndex((r) => r.cmd === 'session.overlay.send'), 'session.overlay.send cannot be forwarded: the presenting Mac left');
  assert.equal(p.page.sendAvailable(), true);
  assert.equal(p.el('error').textContent, 'send failed: session.overlay.send cannot be forwarded: the presenting Mac left');
  p = loadPage();
  p.page.storeNote('1-1', 'x');
  p.page.sendNotes();
  await p.answer(p.requests.findIndex((r) => r.cmd === 'session.overlay.send'), 'send on the Mac that opened the page');
  assert.equal(p.page.sendAvailable(), false);
  assert.equal(p.el('error').textContent, 'This agterm cannot send; Submit still sends everything');
});

test('an unanswered card refuses Submit and lets Send through', async () => {
  const card = {id: 'A1', kind: 'question', text: 'q', lines: [1, 1], options: [], multi: false};
  const {page, requests} = loadPage({agentNotes: [card]});
  page.cardOf.set('A1', page.el());
  page.storeNote('2-2', 'x');
  page.submit();
  assert.equal(requests.filter((r) => r.cmd === 'session.overlay.submit').length, 0);
  page.sendNotes();
  assert.deepEqual(requests.filter((r) => r.cmd === 'session.overlay.send').map((r) => r.value),
    ['{"path":"docs/x.md","notes":[{"lines":"2","text":"x"}],"replies":[]}']);
});

test('after a reload, Send with nothing changed is nothing new', async () => {
  const storage = new Map();
  const first = loadPage({storage});
  first.page.storeNote('1-1', 'x');
  first.page.sendNotes();
  await first.answer(first.requests.findIndex((r) => r.cmd === 'session.overlay.send'));
  // the theme change reloads the page, which restores its notes
  const again = loadPage({storage});
  again.page.restoreNotes(() => true);
  again.page.sendNotes();
  assert.equal(again.requests.filter((r) => r.cmd === 'session.overlay.send').length, 0);
  assert.equal(again.page.sendBtn.textContent, 'Nothing new');
  again.page.storeNote('2-2', 'y');
  again.page.sendNotes();
  assert.equal(again.requests.filter((r) => r.cmd === 'session.overlay.send').length, 1);
});

test('an editor open when Send is refused stops offering save and send', async () => {
  const {page, requests, answer, created} = loadPage();
  page.storeNote('1-1', 'x');
  page.sendNotes();
  const target = {value: () => '', saved: () => false, counted: () => false, place: (ed) => ed, store() {}, done() {}};
  page.openTarget(target);
  const editor = created.find((e) => e.className === 'editor');
  const hint = () => editor.querySelector('.hint').textContent;
  assert.equal(hint(), '⌘↵ save · ⇧⌘↵ save and send · esc cancel');
  await answer(requests.findIndex((r) => r.cmd === 'session.overlay.send'), 'unknown command session.overlay.send');
  assert.equal(page.sendAvailable(), false);
  assert.equal(hint(), '⌘↵ save · esc cancel');
});

const pulls = (requests) => requests.map((r, i) => [r, i]).filter(([r]) => r.cmd === 'session.overlay.pull');
const pageInbox = (messages, last = messages.length ? messages[messages.length - 1][0] : 0, newest = last) =>
  ({id: 'x', pageInbox: {messages: messages.map(([seq, m]) => ({seq, value: JSON.stringify(m)})), last, newest}});

test('a page without --inbox never pulls', async () => {
  const {page, requests, settle} = loadPage();
  page.startRoom();
  await settle();
  assert.equal(pulls(requests).length, 0);
});

test('the page pulls with its cursor as a string and lists what came', async () => {
  const {page, requests, answer, timers, el} = loadPage({inbox: true, noteKinds: true});
  page.storeNote('1-1', 'why?', 'ask');
  page.startRoom();
  page.startRoom();
  assert.equal(pulls(requests).length, 1);
  const [first, i] = pulls(requests)[0];
  // the bridge decodes after as a string; a number fails
  assert.deepEqual({...first.args}, {after: '0'});
  assert.equal(el('room-btn').hidden, true);
  await answer(i, null, pageInbox([[1, {text: 'because', note: 'N1', from: 'claude'}], [2, {text: 'and also'}], [3, {note: 'N1'}]]));
  assert.equal(el('room-btn').hidden, false);
  assert.equal(el('room-btn').querySelector('.n').textContent, 2);
  // the message dropped for having no text is in neither place
  assert.equal(el('room').querySelector('.room-list').children.length, 2);
  // the note N1 is drawn again with its answer box
  assert.deepEqual(Array.from(page.renderedNotes), ['1-1']);
  const box = page.el();
  page.fillNote(box, '1-1');
  const answers = box.children.filter((c) => c.className === 'room-answer');
  assert.equal(answers.length, 1);
  assert.equal(answers[0].querySelector('.room-text').textContent, 'because');
  // the next pull asks after the last seq, two seconds on
  const next = timers.filter((t) => t.fn && t.ms === 2000);
  assert.equal(next.length, 1);
  next[0].fn();
  assert.deepEqual({...pulls(requests)[1][0].args}, {after: '3'});
});

test('a refused pull shows no panel and stops pulling', async () => {
  const {page, requests, answer, timers, el} = loadPage({inbox: true});
  page.startRoom();
  await answer(pulls(requests)[0][1], 'unknown command session.overlay.pull');
  assert.equal(el('room-btn').hidden, true);
  assert.equal(timers.filter((t) => t.fn && t.ms === 2000).length, 0);
});

test('a room message renders as markdown with no live markup and no image', async () => {
  const {page, requests, answer, el} = loadPage({inbox: true, markdown: true});
  page.startRoom();
  const text = 'see **this**\n\n<img src=x onerror="alert(1)">\n\n<script>alert(2)</script>\n\n![track](https://host/t.png)';
  await answer(pulls(requests)[0][1], null, pageInbox([[1, {text, from: 'claude'}]]));
  const item = el('room').querySelector('.room-list').children[0];
  const html = item.querySelector('.room-text').innerHTML;
  // markdown-it ran: the bold is markup, the rest is text
  assert.match(html, /<strong>this<\/strong>/);
  assert.match(html, /&lt;img src=x onerror=/);
  assert.match(html, /&lt;script&gt;alert\(2\)&lt;\/script&gt;/);
  assert.doesNotMatch(html, /<img|<script/i);
});
