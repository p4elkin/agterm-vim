// the page's decisions about notes, Send and the room panel, with no DOM, storage or timers: inlined ahead of shared.js in
// page.html and render.html, and loaded on its own by test_notes.mjs. One var, so it is a property of a vm context
// and clashes with nothing the page scripts declare
var noteRules = (() => {
  const KINDS = ['comment', 'ask'];
  const ID = /^N([1-9][0-9]*)$/;
  const CANNOT_SEND = 'This agterm cannot send; Submit still sends everything';
  const kindOf = (kind) => (KINDS.includes(kind) ? kind : 'comment');

  // ids are N1, N2, ...; store.next is the page's counter, kept beside the notes, so a deleted note's number is never
  // handed out again and a note added above never renumbers another
  const nextNoteId = (store) => {
    const k = Math.max(1, Math.floor(Number(store.next)) || 1);
    store.next = k + 1;
    return 'N' + k;
  };
  const counted = (store, id) => {
    const m = ID.exec(id);
    if (m && Number(m[1]) >= (Number(store.next) || 1)) store.next = Number(m[1]) + 1;
  };
  const newNote = (text, store, kind) => ({text, kind: kindOf(kind), id: nextNoteId(store)});
  // a saved edit keeps the note's id; a kind left out keeps the note's own
  const editNote = (old, text, kind, store) =>
    (old ? {text, kind: kind === undefined ? old.kind : kindOf(kind), id: old.id} : newNote(text, store, kind));

  // a stored value: {text, kind, id}, or the plain string a page before note ids kept, which becomes a comment
  const noteValue = (restored, store) => {
    if (typeof restored === 'string') return newNote(restored, store);
    if (!restored || typeof restored.text !== 'string') return null;
    if (!ID.test(restored.id)) return newNote(restored.text, store, restored.kind);
    counted(store, restored.id);
    return {text: restored.text, kind: kindOf(restored.kind), id: restored.id};
  };
  // every kept id counts before any string is upgraded, so an upgrade never takes a number a later note holds
  const restoreNotes = (saved, store) => {
    const next = {next: Math.max(1, Math.floor(Number(store && store.next)) || 1)};
    for (const [, v] of saved) if (v && typeof v === 'object' && ID.test(v.id)) counted(next, v.id);
    const notes = [];
    for (const [k, v] of saved) {
      const note = noteValue(v, next);
      if (note) notes.push([k, note]);
    }
    return {notes, store: next};
  };

  // the first body line of a record; chat-reader reads it as the note's id and kind, an older reader as text
  const markerLine = (note) => '<!-- webrev ' + note.id + ' ' + note.kind + ' -->';

  // what Submit sends, and so what Send sends. own is [{lines, note}] in the page's order, lines null for the file
  // note; replies is null for revdiff's record format ("## path:line ( )", "## path (file-level)"), else the
  // answered agent cards, and the snapshot is JSON, so a reply can never be read as one of the user's notes
  const snapshot = (doc, own, replies) => {
    if (replies) {
      const notes = own.map(({lines, note}) => (doc.kinds ? {lines, text: note.text, id: note.id, kind: note.kind}
        : {lines, text: note.text}));
      return JSON.stringify({path: doc.path, notes, replies});
    }
    const body = (t) => t.split('\n').map((l) => (l.trimStart().startsWith('## ') ? ' ' + l : l)).join('\n');
    return own.map(({lines, note}) => {
      const head = lines === null ? '## ' + doc.path + ' (file-level)' : '## ' + doc.path + ':' + lines + ' ( )';
      return head + '\n' + (doc.kinds ? markerLine(note) + '\n' : '') + body(note.text) + '\n';
    }).join('\n');
  };

  // an unanswered question blocks Submit; Send never asks (test_notes.mjs drives both through shared.js)
  const submitBlocked = (unanswered) => unanswered > 0;
  const sendDecision = (lastSent, snap) => (snap === lastSent ? 'nothing new' : 'send');
  const editorHint = (canSend) => '⌘↵ save · ' + (canSend ? '⇧⌘↵ save and send · ' : '') + 'esc cancel';

  // one send at a time: state is {lastSent, inFlight, again}, inFlight the snapshot on its way or null, again a press
  // made meanwhile. sendPress answers post, queued or nothing new
  const sendPress = (state, snap) => {
    if (state.inFlight !== null) return {state: {...state, again: true}, act: 'queued'};
    if (sendDecision(state.lastSent, snap) !== 'send') return {state, act: 'nothing new'};
    return {state: {lastSent: state.lastSent, inFlight: snap, again: false}, act: 'post'};
  };
  // the in-flight send ended with step (afterSendReply's, never a retry) while the page's snapshot is snap: post it
  // when a press came meanwhile and it differs from what went; sent only when what went is the latest, else quiet;
  // a failure or refusal drops the press made meanwhile
  const sendSettled = (state, step, snap) => {
    const lastSent = step.action === 'sent' ? state.inFlight : state.lastSent;
    if (step.action === 'sent' && state.again && snap !== lastSent) return {state: {lastSent, inFlight: snap, again: false}, act: 'post'};
    const idle = {lastSent, inFlight: null, again: false};
    if (step.action !== 'sent') return {state: idle, act: step.action};
    return {state: idle, act: snap === lastSent ? 'sent' : 'quiet'};
  };

  // a bridge error that means this agterm cannot send from this page, as against one that may pass: an app that
  // predates the command (it does not decode it), a bridge that does not let a page send it, a presenting Mac too old
  // for it, or a page shown for another Mac
  const CANNOT_SEND_ERRORS = [
    /^invalid request:[\s\S]*session\.overlay\.send/,
    /^unknown command session\.overlay\.send\b/,
    /^session\.overlay\.send cannot be sent from a page/,
    /too old for it$/,
    /^send on the Mac that opened the page$/,
  ];
  const cannotSend = (error) => CANNOT_SEND_ERRORS.some((re) => re.test(String(error || '')));

  // reply: {ok: true}, {bridge: true, error} for a refused bridge request, {status} for a page server's answer, or
  // {error} for a request that never got one. tries counts the attempts already made for this send
  const afterSendReply = (reply, tries) => {
    if (reply.ok) return {action: 'sent'};
    if (reply.bridge && cannotSend(reply.error)) return {action: 'refused', message: CANNOT_SEND};
    // a headless token is unbound for the first seconds after the page opens
    if (reply.status === 404 && tries === 0) return {action: 'retry', delay: 2000};
    if (reply.status === 404 || reply.status === 405) return {action: 'refused', message: CANNOT_SEND};
    if (reply.status === 409) return {action: 'failed', message: 'send failed: the review was already submitted'};
    return {action: 'failed', message: 'send failed: ' + (reply.status ? 'HTTP ' + reply.status : reply.error || 'no answer')};
  };

  // the room panel (--inbox): the page pulls its inbox every 2 s with the last seq it has
  const PULL_EVERY = 2000;
  const PULL_FAILURES = 3;
  // a bridge error that means this agterm cannot pull for this page: an app that predates the command, a bridge that
  // does not let a page pull, a page with no inbox, a presenting Mac too old for it, or a page shown for another Mac
  const CANNOT_PULL_ERRORS = [
    /^invalid request:[\s\S]*session\.overlay\.pull/,
    /^unknown command session\.overlay\.pull\b/,
    /^session\.overlay\.pull cannot be sent from a page/,
    /^session\.overlay\.pull: this page has no bridge/,
    /too old for it$/,
    /^pull on the Mac that opened the page$/,
  ];
  const cannotPull = (error) => CANNOT_PULL_ERRORS.some((re) => re.test(String(error || '')));
  const pullStart = () => ({after: 0, failures: 0, shown: false, stopped: false});
  // reply: {ok: true, inbox: {messages, last, newest}}, {bridge: true, error} for a refused bridge request, {status} for
  // a page server's answer, or {error} for a request that never got one. Answers {state, messages, next}: the messages
  // above the cursor, and the delay before the next pull in ms, null when pulling is over. A refusal ends it at once;
  // any other failure, a 404 included (a headless token is unbound for the first moments, an old page server has no
  // pull route), is tried again, three in a row ending it. The panel shows once a pull carried a message
  const pullStep = (state, reply) => {
    if (reply.ok) {
      const inbox = reply.inbox;
      const messages = inbox.messages.filter((m) => m.seq > state.after);
      const after = Math.max(state.after, inbox.last);
      const more = inbox.last < inbox.newest && messages.length > 0;
      return {state: {after, failures: 0, shown: state.shown || messages.length > 0, stopped: false}, messages,
        next: more ? 0 : PULL_EVERY};
    }
    const failures = state.failures + 1;
    if ((reply.bridge && cannotPull(reply.error)) || failures >= PULL_FAILURES) {
      return {state: {...state, failures, stopped: true}, messages: [], next: null};
    }
    return {state: {...state, failures}, messages: [], next: PULL_EVERY};
  };

  // a pushed value is webrev's message schema: a JSON object with text and id, and optional from, at and note
  const readMessage = (value) => {
    try {
      const m = JSON.parse(value);
      return m && typeof m === 'object' && !Array.isArray(m) ? m : null;
    } catch (e) {
      return null;
    }
  };
  // where one message shows: under the note it names when that note is on the page, and in the panel either way
  const placeMessage = (message, noteIds) => {
    if (!message || typeof message !== 'object' || typeof message.text !== 'string' || !message.text.trim()) return 'drop';
    const id = typeof message.note === 'string' ? message.note.toUpperCase() : '';
    return id && noteIds.includes(id) ? 'box and panel' : 'panel only';
  };
  // a message this long shows its first six lines and a "more" toggle
  const longMessage = (text) => text.split('\n').length > 6 || text.length > 600;

  return {nextNoteId, newNote, editNote, noteValue, restoreNotes, markerLine, snapshot, submitBlocked, sendDecision, editorHint,
    sendPress, sendSettled, afterSendReply, pullStart, pullStep, readMessage, placeMessage, longMessage};
})();
