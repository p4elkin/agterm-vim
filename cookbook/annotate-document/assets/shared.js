// inlined at the top of the page script of page.html and render.html, which each define what it calls:
//   relayout()           after an editor or card changes height
//   reveal(el, block)    show a card and scroll to it
//   revealEditor(ed)     scroll to an editor just opened
//   NOTE_PLACEHOLDER
//   cardAnswered(n)      an answer changed
//   cardClicked(n)       a click anywhere in a card, before it opens the reply
//   cardTargetShown(n)   the inbox is about to show a card
//   fitArea(ta), noteKeys(), openToc(), openNotes()
//   renderNote(key)      draw a note again, with its room answers
//   showNoteKey(key)     jump to a note
// call these from inside functions only: none is initialized while this code's top level runs.
// noteRules (notes.js, inlined just above) holds the decisions about notes, Send and the room panel.
const data = JSON.parse(document.getElementById('doc-data').textContent);
// match agterm's sidebar with an opaque page surface; the terminal look keeps the terminal's own background
(() => {
  if (data.style === 'terminal') return;
  const cs = getComputedStyle(document.documentElement);
  const rgb = (name) => {
    const m = /^#([0-9a-f]{6})$/i.exec(cs.getPropertyValue(name).trim());
    return m ? [0, 2, 4].map((i) => parseInt(m[1].slice(i, i + 2), 16)) : null;
  };
  const mix = (a, b, t) => a.map((c, i) => Math.round(c * (1 - t) + b[i] * t));
  const hex = (c) => '#' + c.map((v) => v.toString(16).padStart(2, '0')).join('');
  const bg = rgb('--agterm-background');
  const fg = rgb('--agterm-foreground');
  if (!bg) return;
  const shift = Number(data.sidebar_shift) || 0;
  const page = mix(bg, shift >= 0 ? [0, 0, 0] : [255, 255, 255], Math.abs(shift));
  document.documentElement.style.setProperty('--page', hex(page));
  if (!fg) return;
  document.documentElement.style.setProperty('--hairline', hex(mix(page, fg, 0.1)));
  document.documentElement.style.setProperty('--bar', hex(mix(page, fg, 0.06)));
})();

// key -> {text, kind, id}: kind is comment or ask, id is N1, N2, ...; both reach the records only with --note-kinds
const notes = new Map();
const storeKey = 'webrev:' + data.nonce;
// the next note number, kept beside the notes so a reload never hands out a deleted note's number again
const idKey = storeKey + ':next';
const idStore = {next: 1};
const noteText = (k) => (notes.has(k) ? notes.get(k).text : '');
let editing = null;
let cur = null;
const label = (ls, le) => (ls === le ? String(ls) : ls + '-' + le);
const shownName = data.title || data.path;
const slash = data.title ? -1 : data.path.lastIndexOf('/');
document.getElementById('path').innerHTML = '<span class="dir"></span><span class="base"></span>';
document.querySelector('#path .dir').textContent = shownName.slice(0, slash + 1);
document.querySelector('#path .base').textContent = shownName.slice(slash + 1);
const showError = (e) => { document.getElementById('error').textContent = String(e && e.message ? e.message : e); };
const keyLines = (k) => label(...k.split('-').map(Number));

const save = () => {
  try {
    localStorage.setItem(storeKey, JSON.stringify(Array.from(notes.entries())));
    localStorage.setItem(idKey, String(idStore.next));
  } catch (e) { /* storage is optional */ }
  scheduleDraft();
};
// a saved edit keeps the note's id; kind is the editor's choice, undefined without --note-kinds
const storeNote = (key, text, kind) => {
  if (text.trim()) notes.set(key, noteRules.editNote(notes.get(key), text, kind, idStore)); else notes.delete(key);
  save();
  updateCount();
};
// restores the saved notes that keep(key) accepts; a plain string from an older page becomes a comment
const restoreNotes = (keep) => {
  try {
    const saved = JSON.parse(localStorage.getItem(storeKey) || '[]');
    const restored = noteRules.restoreNotes(saved, {next: localStorage.getItem(idKey)});
    for (const [k, v] of restored.notes) if (keep(k)) notes.set(k, v);
    idStore.next = restored.store.next;
  } catch (e) { /* storage is optional */ }
};
// a note's text, an "Ask" tag with --note-kinds, and with --inbox the room's answers to it in boxes under it
const fillNote = (el, key) => {
  const note = notes.get(key);
  el.innerHTML = '<span class="text"></span>';
  el.querySelector('.text').textContent = note.text;
  if (data.note_kinds && note.kind === 'ask') {
    const tag = document.createElement('span');
    tag.className = 'ask-tag';
    tag.textContent = 'Ask';
    // inside the text, so a box that shows one line per note keeps the tag on that line
    el.querySelector('.text').prepend(tag);
  }
  for (const m of roomAnswers(note.id)) el.appendChild(roomItem(m, true));
};
// The app keeps what was typed so far as the page's draft, so a close without Submit still hands it back. Declared
// as functions: a save can run before the script reaches the result builders, which are read only when the timer fires.
// An agterm without drafts refuses the command or answers 404, which leaves the page as it is.
var draftTimer = null;
// posts go one at a time, so an older draft never lands after a newer one, Cancel's empty one included
var draftChain = Promise.resolve();
var draftKept = false;
function postDraft(value) {
  if (bridged()) return agterm.request('session.overlay.draft', {args: {value}});
  return fetch('/' + location.pathname.split('/')[1] + '/.agterm/draft', {method: 'POST', body: value}).then((res) => {
    if (res.ok) return;
    const e = new Error('draft failed: ' + res.status + ' ' + res.statusText);
    e.status = res.status;
    throw e;
  });
}
// the answer of an agterm that keeps no draft here: the bridge refusing the command, or the origin refusing the post.
// A lost connection or a server error is not one: a draft kept before a reload may still be there
const keepsNoDraft = (e) => bridged() || (e && e.status >= 400 && e.status < 500);
function sendDraft(value) {
  const sent = draftChain.then(() => postDraft(value)).then(() => { draftKept = value !== ''; });
  draftChain = sent.catch(() => {});
  return sent;
}
function draftValue() {
  if (!notes.size && !agentNotes.some(hasAnswer)) return '';
  return agentNotes.length ? result() : output();
}
function scheduleDraft() {
  clearTimeout(draftTimer);
  draftTimer = setTimeout(() => { draftTimer = null; sendDraft(draftValue()).catch(() => {}); }, 500);
}
// a reload restores saved notes, which may still be the kept draft: posting them at once, ahead of any Cancel in the
// chain, tells Cancel whether this agterm keeps a draft
function resendDraft() {
  clearTimeout(draftTimer);
  draftTimer = null;
  sendDraft(draftValue()).catch(() => {});
}
const clearSaved = () => {
  try {
    for (const k of [storeKey, storeKey + ':answers', storeKey + ':seeded', idKey, storeKey + ':sent', storeKey + ':read']) {
      localStorage.removeItem(k);
    }
  } catch (e) { /* storage is optional */ }
};

const agentNotes = data.agent_notes || [];
const answers = new Map();
const answersKey = storeKey + ':answers';
const seededKey = storeKey + ':seeded';
const cardOf = new Map();
const openerOf = new Map();
let usedCard = null;
const spanText = (n) => (n.lines.length ? label(n.lines[0], n.lines[1]) : null);
const isAnswer = (a) => !!a.none || a.picks.length > 0 || a.text.trim() !== '';
const hasAnswer = (n) => answers.has(n.id) && isAnswer(answers.get(n.id));
// ids still holding their checked options as seeded: an answer, but nothing the user entered to confirm or discard
const seeded = new Set();
const userAnswered = (n) => hasAnswer(n) && !seeded.has(n.id);
const unanswered = () => agentNotes.filter((n) => n.kind === 'question' && !hasAnswer(n));
const blocking = () => (notes.has('file') ? [] : unanswered());
const saveAnswers = () => {
  try {
    localStorage.setItem(answersKey, JSON.stringify(Array.from(answers.entries())));
    localStorage.setItem(seededKey, JSON.stringify(Array.from(seeded)));
  } catch (e) { /* storage is optional */ }
  scheduleDraft();
};

// checked options are the answer only on a first load; once anything is saved, the saved answers win,
// so options the user cleared stay cleared across a reload
const restoreAnswers = () => {
  let saved = null;
  try { saved = localStorage.getItem(answersKey); } catch (e) { /* storage is optional */ }
  if (saved === null) {
    for (const n of agentNotes) {
      const picks = n.options.filter((o) => o.checked).map((o) => o.label);
      if (!picks.length) continue;
      answers.set(n.id, {picks, text: ''});
      seeded.add(n.id);
    }
    return;
  }
  try {
    const ids = new Set(agentNotes.map((n) => n.id));
    for (const [k, v] of JSON.parse(saved)) if (ids.has(k)) answers.set(k, v);
    for (const k of JSON.parse(localStorage.getItem(seededKey) || '[]')) if (answers.has(k)) seeded.add(k);
  } catch (e) { /* storage is optional */ }
};

const updateCount = () => {
  const c = notes.size;
  const el = document.getElementById('count');
  el.querySelector('.n').textContent = c;
  el.disabled = c === 0;
};
const updateAgentCount = () => {
  document.querySelector('#inbox-btn .n').textContent = unanswered().length;
};

const closeEditor = () => {
  if (!editing) return;
  editing.host.remove();
  const done = editing.done;
  editing = null;
  done();
};

// an open editor keeps the keyboard until saved or cancelled; opening another would drop its unsaved text.
// A target with kind() is the user's own note on a --note-kinds page: the editor offers Comment or Ask
const openTarget = (target) => {
  if (editing) { editing.ta.focus(); return; }
  disarmSubmit();
  disarmCancel();
  const ed = document.createElement('div');
  ed.className = 'editor';
  ed.innerHTML = '<textarea></textarea><div class="row">' +
    '<button type="button" class="primary" data-act="save">Save</button>' +
    '<button type="button" data-act="cancel">Cancel</button>' +
    '<button type="button" class="danger" data-act="delete">Delete</button>' +
    (target.kind ? '<span class="kinds"><label><input type="radio" name="webrev-kind" value="comment">Comment</label>' +
      '<label><input type="radio" name="webrev-kind" value="ask">Ask</label></span>' : '') +
    '<span class="hint"></span></div>';
  // from Send's live state: a refusal hides it, and ⇧⌘↵ then only saves
  ed.querySelector('.hint').textContent = noteRules.editorHint(sendAvailable());
  const ta = ed.querySelector('textarea');
  ta.placeholder = target.placeholder || NOTE_PLACEHOLDER;
  ta.value = target.value();
  if (!target.saved()) ed.querySelector('[data-act="delete"]').remove();
  if (target.kind) ed.querySelector('input[value="' + target.kind() + '"]').checked = true;
  const host = target.place(ed);
  const kind = () => { const k = ed.querySelector('input[name="webrev-kind"]:checked'); return k ? k.value : undefined; };
  const commit = () => { target.store(ta.value.replace(/\s+$/, ''), kind()); closeEditor(); };
  editing = {agent: target.agent, key: target.key, host, ta, commit, counted: target.counted, done: target.done};
  relayout();
  ed.addEventListener('click', (ev) => {
    ev.stopPropagation();
    const act = ev.target.dataset && ev.target.dataset.act;
    if (act === 'save') commit();
    if (act === 'cancel') closeEditor();
    if (act === 'delete') { target.store(''); closeEditor(); }
  });
  // stopPropagation keeps the page-level ⌘↵ from submitting the review right after this save closes the editor;
  // the editor listens, not the textarea, so a focused Comment or Ask choice saves and cancels the same way
  ed.addEventListener('keydown', (ev) => {
    if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey)) {
      ev.preventDefault();
      ev.stopPropagation();
      commit();
      if (sendKey(ev) && !ev.repeat) sendNotes();
    }
    if (ev.key === 'Escape') { ev.preventDefault(); ev.stopPropagation(); closeEditor(); }
  });
  const fit = () => { fitArea(ta); if (target.draft) target.draft(ta.value); relayout(); };
  ta.addEventListener('input', fit);
  fit();
  ta.focus();
  revealEditor(ed);
};

const labelLines = (card, n) => {
  const at = document.createElement('div');
  at.className = 'an-at';
  at.textContent = 'line ' + spanText(n);
  card.prepend(at);
};
const buildCard = (n) => {
  const card = document.createElement('div');
  card.className = 'agent-note k-' + n.kind;
  card.dataset.agent = n.id;
  card.innerHTML = '<div class="an-text" tabindex="0"></div>';
  const prompt = card.querySelector('.an-text');
  prompt.textContent = n.text;
  const get = () => answers.get(n.id) || {picks: [], text: ''};
  const set = (patch) => {
    const next = {...get(), ...patch};
    // committing a reply editor stores its text even when unchanged, which is not the user changing the card
    if (JSON.stringify(next) !== JSON.stringify(get())) seeded.delete(n.id);
    if (isAnswer(next)) answers.set(n.id, next); else answers.delete(n.id);
    disarmSubmit();
    disarmCancel();
    card.classList.toggle('missing', card.classList.contains('missing') && !hasAnswer(n));
    cardAnswered(n);
    saveAnswers();
    updateAgentCount();
    liftRefusal();
  };
  const inputs = [];
  let allBtn = null;
  let noneBox = null;
  // a typed answer replaces a single pick, so the radios show none while a draft has text
  const showPicks = (draft = '') => {
    const picks = n.multi || !draft.trim() ? get().picks : [];
    for (const i of inputs) i.checked = picks.includes(i.value);
    if (noneBox) noneBox.checked = !!get().none;
    if (allBtn) allBtn.textContent = inputs.every((i) => i.checked) ? 'unselect all' : 'select all';
  };
  const reply = document.createElement('div');
  const target = {
    agent: n.id,
    placeholder: n.kind === 'question' ? 'your answer' : 'reply',
    value: () => get().text,
    saved: () => get().text !== '',
    counted: () => userAnswered(n),
    place: (ed) => { reply.replaceChildren(ed); return ed; },
    store: (v) => set(n.multi || !v.trim() ? {text: v} : {text: v, picks: []}),
    draft: (v) => showPicks(v),
    done: () => { showPicks(); renderReply(); relayout(); },
  };
  const open = () => {
    if (editing && editing.agent !== n.id) editing.commit();
    openTarget(target);
  };
  const renderReply = () => {
    const text = get().text;
    if (text) {
      const r = document.createElement('div');
      r.className = 'note an-reply';
      r.innerHTML = '<span class="text"></span>';
      r.querySelector('.text').textContent = text;
      r.addEventListener('click', () => { if (!String(window.getSelection())) open(); });
      reply.replaceChildren(r);
      return;
    }
    reply.replaceChildren();
  };
  if (n.options.length) {
    const opts = document.createElement('div');
    opts.className = 'an-opts';
    const addRow = (text) => {
      const row = document.createElement('label');
      row.className = 'an-opt';
      row.innerHTML = '<input><span class="an-words"><span class="an-label"></span><span class="an-gap"> </span><span class="an-desc"></span></span>';
      const input = row.querySelector('input');
      input.type = n.multi ? 'checkbox' : 'radio';
      input.name = 'agent-' + n.id;
      row.querySelector('.an-label').textContent = text;
      input.addEventListener('keydown', (ev) => {
        if (ev.key === 'Enter' && !ev.metaKey && !ev.ctrlKey && !ev.altKey) { ev.preventDefault(); open(); }
      });
      opts.appendChild(row);
      return {row, input};
    };
    for (const o of n.options) {
      const {row, input} = addRow(o.label);
      input.value = o.label;
      inputs.push(input);
      row.querySelector('.an-desc').textContent = o.description;
      if (o.recommended) {
        const tag = document.createElement('span');
        tag.className = 'an-rec';
        tag.textContent = 'recommended';
        const gap = document.createElement('span');
        gap.className = 'an-gap';
        gap.textContent = ' ';
        row.querySelector('.an-label').after(gap, tag);
      }
    }
    if (n.multi) {
      // kept out of inputs, which are the note's own options
      noneBox = addRow('none of these').input;
      allBtn = document.createElement('button');
      allBtn.type = 'button';
      allBtn.className = 'an-all';
      allBtn.addEventListener('click', () => {
        // a click on a button does not focus it in macOS WebKit, so the focusin commit does not run
        if (editing && editing.agent !== n.id) editing.commit();
        set({none: false, picks: inputs.every((i) => i.checked) ? [] : inputs.map((i) => i.value)});
        showPicks();
      });
      opts.appendChild(allBtn);
    }
    // a radio cannot be unchecked natively, so a click on the picked one clears it; a radio picked while
    // this card's answer is being typed drops that draft, or a later submit would save it over the pick
    opts.addEventListener('click', (ev) => {
      const input = ev.target.closest('input');
      if (!input) return;
      // macOS WebKit does not focus a radio or checkbox on a mouse click, which leaves Enter and focusin with nothing
      input.focus({preventScroll: true});
      if (n.multi) {
        const none = input === noneBox && input.checked;
        set({none, picks: none ? [] : inputs.filter((i) => i.checked).map((i) => i.value)});
        showPicks();
        return;
      }
      const drafting = !!editing && editing.agent === n.id;
      if (drafting) closeEditor();
      const picked = get().picks;
      set({picks: !drafting && picked.length === 1 && picked[0] === input.value ? [] : [input.value], text: ''});
      showPicks();
      renderReply();
      relayout();
    });
    card.appendChild(opts);
  }
  card.appendChild(reply);
  showPicks();
  renderReply();
  openerOf.set(n.id, open);
  prompt.addEventListener('keydown', (ev) => {
    if (editing) return;
    if ((ev.key === 'Enter' || ev.key === ' ') && !ev.metaKey && !ev.ctrlKey && !ev.altKey) { ev.preventDefault(); open(); }
  });
  // the prompt is left out, since saving on its mousedown can move the card before the click lands
  card.addEventListener('focusin', (ev) => {
    usedCard = card;
    if (editing && editing.agent !== n.id && ev.target !== prompt) editing.commit();
  });
  card.addEventListener('click', (ev) => {
    ev.stopPropagation();
    usedCard = card;
    cardClicked(n);
    if (ev.target.closest('.an-opts, .editor, .an-reply') || String(window.getSelection())) return;
    open();
  });
  return card;
};

const ownNotes = () => noteKeys().map((k) => ({lines: k === 'file' ? null : keyLines(k), note: notes.get(k)}));
const snapshotDoc = () => ({path: data.path, kinds: !!data.note_kinds});
// with agent notes the result is json, so a reply can never be read as one of the user's notes
const result = () => {
  // only a file note lets Submit past an open question; Send has no such gate and leaves the question out
  const open = new Set(notes.has('file') ? unanswered() : []);
  const replies = agentNotes.filter((n) => open.has(n) || hasAnswer(n)).map((n) => {
    if (open.has(n)) return {id: n.id, lines: spanText(n), picks: [], text: 'no choice yet, see the file note', deferred: true};
    const a = answers.get(n.id);
    return {id: n.id, lines: spanText(n), picks: a.picks, text: a.text.replace(/\s+$/, ''), ...(a.none && {none: true})};
  });
  return noteRules.snapshot(snapshotDoc(), ownNotes(), replies);
};

// revdiff output format: "## path:line ( )" for context lines, "## path (file-level)" for file notes; with
// --note-kinds each record's first body line is its marker, "<!-- webrev N3 ask -->"
const output = () => noteRules.snapshot(snapshotDoc(), ownNotes(), null);

const submitBtn = document.getElementById('submit-btn');
const submitKey = submitBtn.querySelector('.key').outerHTML;
const restSubmit = () => {
  const n = blocking().length;
  submitBtn.classList.toggle('held', n > 0);
  submitBtn.innerHTML = '<span class="lbl">Submit</span>' + (n ? '<span class="open">' + n + '</span>' : '') + submitKey;
  if (n) submitBtn.setAttribute('aria-label', 'Submit, ' + n + ' unanswered'); else submitBtn.removeAttribute('aria-label');
};
let blocked = null;
const refuseSubmit = (open) => {
  for (const n of open) cardOf.get(n.id).classList.add('missing');
  clearTimeout(blocked);
  submitBtn.textContent = open.length + ' unanswered';
  submitBtn.removeAttribute('aria-label');
  blocked = setTimeout(() => { blocked = null; restSubmit(); }, 3000);
  const first = cardOf.get(open[0].id);
  reveal(first, 'center');
  const choice = first.querySelector('input');
  if (choice) choice.focus({preventScroll: true}); else openerOf.get(open[0].id)();
};
// a page a headless origin serves is a URL page on the Mac, which has no bridge: it posts its value to its own token
// there, then closes itself, which ends a --js page's overlay as dismissed
const bridged = () => typeof agterm !== 'undefined';
const endPage = (action, value) => {
  if (bridged()) {
    return action === 'submit' ? agterm.request('session.overlay.submit', {args: {value}})
      : agterm.request('session.overlay.close', {});
  }
  if (action !== 'submit') return Promise.resolve();
  const token = location.pathname.split('/')[1];
  return fetch('/' + token + '/.agterm/submit', {method: 'POST', body: value}).then((res) => {
    // 409: an earlier submit was already recorded
    if (res.status !== 204 && res.status !== 409) throw new Error('submit failed: ' + res.status + ' ' + res.statusText);
  });
};
// WebKit refuses a script close once the page has history (an anchor click adds some); say so rather than sit there
const closeUnbridged = (done) => {
  if (bridged()) return;
  window.close();
  setTimeout(() => showError(done + ' Close the page with ⌘W.'), 500);
};
// the rendered page disables Submit until its saved notes and cards are in, or an early press would submit without them
const submit = () => {
  if (submitBtn.disabled) return;
  disarmCancel();
  if (editing) editing.commit();
  const open = blocking();
  if (noteRules.submitBlocked(open.length)) { refuseSubmit(open); return; }
  const value = submitValue();
  clearTimeout(draftTimer);
  endPage('submit', value).then(clearSaved).then(() => closeUnbridged('Submitted.')).catch(showError);
};
// ⌘↵ also saves a note, so with saved notes or answers the chord needs a second press within 3s;
// a click, q, or ⌘↵ with none saved, submits at once
let submitArmed = null;
const disarmSubmit = () => {
  if (!submitArmed) return;
  clearTimeout(submitArmed);
  submitArmed = null;
  restSubmit();
};
const keySubmit = () => {
  if (submitBtn.disabled) return;
  disarmCancel();
  if (blocking().length) { disarmSubmit(); submit(); return; }
  if (submitArmed || !(notes.size + agentNotes.filter(userAnswered).length)) { disarmSubmit(); submit(); return; }
  clearTimeout(blocked);
  blocked = null;
  submitBtn.textContent = 'Press ⌘↵ again';
  submitArmed = setTimeout(disarmSubmit, 3000);
};
// a refusal's outlines and count must not outlive what blocked the submit
const liftRefusal = () => {
  const open = blocking();
  if (!open.length) for (const c of document.querySelectorAll('.agent-note.missing')) c.classList.remove('missing');
  if (!blocked) { if (!submitArmed) restSubmit(); return; }
  if (open.length) {
    for (const n of open) cardOf.get(n.id).classList.add('missing');
    submitBtn.textContent = open.length + ' unanswered';
    return;
  }
  clearTimeout(blocked);
  blocked = null;
  restSubmit();
};
const cancelBtn = document.getElementById('cancel-btn');
const cancelLabel = cancelBtn.innerHTML;
const phone = matchMedia('(max-width: 600px) and (pointer: coarse)');
let cancelArmed = null;
const disarmCancel = () => {
  if (!cancelArmed) return;
  clearTimeout(cancelArmed);
  cancelArmed = null;
  cancelBtn.innerHTML = cancelLabel;
  cancelBtn.classList.remove('danger');
  submitBtn.style.flex = submitBtn.style.minWidth = submitBtn.style.overflow = '';
};
// on a phone the question hides the other buttons and the two left grow to fill the bar, which slides Submit
// over Cancel's place, so a second tap there would submit; Submit keeps the left edge it had instead
const pinSubmit = () => {
  const left = submitBtn.getBoundingClientRect().left;
  const bar = submitBtn.parentElement;
  const end = bar.getBoundingClientRect().right - parseFloat(getComputedStyle(bar).paddingRight);
  submitBtn.style.flex = '0 0 ' + Math.max(0, end - left) + 'px';
  submitBtn.style.minWidth = '0';
  submitBtn.style.overflow = 'hidden';
};
const cancel = () => {
  disarmSubmit();
  // js dialogs are refused in the overlay, so a second click or esc confirms discarding notes
  const draft = editing && !editing.counted() && editing.ta.value.trim() ? 1 : 0;
  const pending = notes.size + draft + agentNotes.filter(userAnswered).length;
  if (pending && !cancelArmed) {
    if (phone.matches) pinSubmit();
    cancelBtn.textContent = 'Discard ' + pending + (pending === 1 ? ' note?' : ' notes?');
    cancelBtn.classList.add('danger');
    cancelArmed = setTimeout(disarmCancel, 3000);
    return;
  }
  clearTimeout(draftTimer);
  // a cancel discards: the kept draft goes first, or the close would hand it back; the page stays open while it cannot
  sendDraft('').catch((e) => { if (draftKept || !keepsNoDraft(e)) throw e; }).then(clearSaved)
    .then(() => endPage('close')).then(() => closeUnbridged('Cancelled.')).catch(showError);
};

// what Submit sends: with agent notes the JSON object, even when it holds nothing
const submitValue = () => (agentNotes.length ? result() : output());

// Send (--on-send) hands agterm the notes so far, what Submit would send, and the page stays open; webrev pipes each
// send to its command. It needs no answered cards. The draft and the saved notes stay, so a later close still hands
// back everything
const sendBtn = document.getElementById('send-btn');
const sendLabel = sendBtn.innerHTML;
sendBtn.hidden = !data.send;
// noteRules.sendPress and sendSettled keep it; read first at the first Send, when the result builders exist
let sendState = null;
let sendShown = null;
let sendFailed = false;
const sendAvailable = () => !!data.send && !sendBtn.hidden;
// the last snapshot that went, kept beside the notes; a page that never sent starts from the empty one
const sentKey = storeKey + ':sent';
const loadSent = () => {
  try {
    const kept = localStorage.getItem(sentKey);
    if (kept !== null) return kept;
  } catch (e) { /* storage is optional */ }
  return noteRules.snapshot(snapshotDoc(), [], agentNotes.length ? [] : null);
};
const keepSent = (value) => {
  try { localStorage.setItem(sentKey, value); } catch (e) { /* storage is optional */ }
};
// ⇧⌘↵ is Send's chord on a page that has Send, and stays its own after a refusal hid the button
const sendKey = (ev) => ev.shiftKey && !!data.send;
function postSend(value) {
  const why = (e) => String(e && e.message ? e.message : e);
  if (bridged()) {
    return agterm.request('session.overlay.send', {args: {value}}).then(() => ({ok: true}), (e) => ({bridge: true, error: why(e)}));
  }
  return fetch('/' + location.pathname.split('/')[1] + '/.agterm/send', {method: 'POST', body: value})
    .then((res) => (res.ok ? {ok: true} : {status: res.status}), (e) => ({error: why(e)}));
}
const flashSend = (text) => {
  clearTimeout(sendShown);
  sendBtn.textContent = text;
  sendShown = setTimeout(() => { sendBtn.innerHTML = sendLabel; }, 3000);
};
// the rendered page disables Send with Submit until its saved notes and cards are in
const sendNotes = () => {
  if (!sendAvailable() || sendBtn.disabled) return;
  if (editing) editing.commit();
  disarmSubmit();
  disarmCancel();
  // a close right after Send hands back the draft, which must already hold what was just saved
  if (draftTimer !== null) resendDraft();
  // what went before a reload counts, so an unchanged snapshot stays nothing new after a theme change
  if (!sendState) sendState = {lastSent: loadSent(), inFlight: null, again: false};
  const pressed = noteRules.sendPress(sendState, submitValue());
  sendState = pressed.state;
  if (pressed.act === 'nothing new') flashSend('Nothing new');
  if (pressed.act === 'post') postSnapshot(sendState.inFlight);
};
// one snapshot on its way; a press made meanwhile sends the latest after it, and only the latest says Sent
const postSnapshot = (value) => {
  clearTimeout(sendShown);
  sendBtn.textContent = 'Sending…';
  const attempt = (tries) => postSend(value).then((reply) => {
    const step = noteRules.afterSendReply(reply, tries);
    if (step.action === 'retry') { setTimeout(() => attempt(tries + 1), step.delay); return; }
    const settled = noteRules.sendSettled(sendState, step, submitValue());
    sendState = settled.state;
    if (step.action === 'sent') keepSent(sendState.lastSent);
    if (step.action === 'sent' && sendFailed) { showError(''); sendFailed = false; }
    if (settled.act === 'post') { postSnapshot(sendState.inFlight); return; }
    if (settled.act === 'sent') { flashSend('Sent'); return; }
    sendBtn.innerHTML = sendLabel;
    if (settled.act === 'quiet') return;
    if (settled.act === 'refused') {
      sendBtn.hidden = true;
      // an editor already open stops offering it; its ⇧⌘↵ now only saves
      const hint = editing && editing.host.querySelector('.hint');
      if (hint) hint.textContent = noteRules.editorHint(false);
    }
    sendFailed = settled.act === 'failed';
    showError(step.message);
  });
  attempt(0);
};

// the room panel (--inbox): the page pulls what webrev pushes, every 2 s with the last seq it has, lists each message in
// a side panel the Room button (r) toggles, and shows one that names a note of the page ("re N3:") in a box under that
// note too. noteRules.pullStep and placeMessage decide; each page calls startRoom() once its notes are in
const roomBtn = document.getElementById('room-btn');
const roomEl = document.getElementById('room');
const roomList = roomEl.querySelector('.room-list');
// the button shows once a pull brought a message, and the panel opens only from it
roomBtn.hidden = true;
roomEl.hidden = true;
// {seq, message} in seq order, a dropped message left out
const roomMessages = [];
const readKey = storeKey + ':read';
let roomRead = 0;
let roomMd = null;
let pullState = null;
const noteIds = () => Array.from(notes.values(), (n) => n.id);
const noteKeyOf = (id) => {
  const want = String(id).toUpperCase();
  for (const [k, n] of notes) if (n.id === want) return k;
  return null;
};
const roomAnswers = (id) => roomMessages.filter((r) => noteRules.placeMessage(r.message, [id]) === 'box and panel')
  .map((r) => r.message);
// a markdown-it of its own with raw html off, so a message cannot put markup on a page that drives agterm, and with
// images off, so it loads nothing; without markdown-it the text shows as it is
const fillRoomText = (el, text) => {
  if (typeof markdownit !== 'function') {
    el.textContent = text;
    el.classList.add('plain');
    return;
  }
  if (!roomMd) {
    roomMd = markdownit({html: false, linkify: true, breaks: true});
    roomMd.disable('image');
  }
  el.innerHTML = roomMd.render(text);
};
const roomTime = (at) => {
  if (typeof at !== 'string') return '';
  const t = new Date(at);
  return isNaN(t) ? at.slice(0, 40) : t.toLocaleTimeString([], {hour: '2-digit', minute: '2-digit'});
};
// one message, in the panel or in a box under its note; every field but the text is set as text
const roomItem = (m, inBox) => {
  const el = document.createElement('div');
  el.className = inBox ? 'room-answer' : 'room-msg';
  el.innerHTML = '<div class="room-meta"></div><div class="room-text"></div>';
  const meta = el.querySelector('.room-meta');
  meta.textContent = [typeof m.from === 'string' ? m.from : '', roomTime(m.at)].filter(Boolean).join(' · ');
  if (!inBox && typeof m.note === 'string' && m.note) {
    const re = document.createElement('button');
    re.type = 'button';
    re.className = 'room-re';
    re.textContent = 're ' + m.note.toUpperCase();
    re.title = 'show the note';
    re.addEventListener('click', () => { const key = noteKeyOf(m.note); if (key) showNoteKey(key); });
    meta.appendChild(re);
  }
  fillRoomText(el.querySelector('.room-text'), m.text);
  if (noteRules.longMessage(m.text)) {
    el.classList.add('long');
    const more = document.createElement('button');
    more.type = 'button';
    more.className = 'room-more';
    more.textContent = 'more';
    more.addEventListener('click', (ev) => {
      ev.stopPropagation();
      more.textContent = el.classList.toggle('open') ? 'less' : 'more';
    });
    el.appendChild(more);
  }
  // reading an answer, or clicking a link in it, does not open the note's editor
  if (inBox) el.addEventListener('click', (ev) => ev.stopPropagation());
  return el;
};
const roomShown = () => !roomEl.hidden;
const updateRoomCount = () => {
  const unread = roomMessages.filter((r) => r.seq > roomRead).length;
  roomBtn.querySelector('.n').textContent = unread;
  roomBtn.classList.toggle('unread', unread > 0);
};
const markRoomRead = () => {
  if (roomMessages.length) roomRead = roomMessages[roomMessages.length - 1].seq;
  try { localStorage.setItem(readKey, String(roomRead)); } catch (e) { /* storage is optional */ }
  updateRoomCount();
};
const toggleRoom = (on = roomEl.hidden) => {
  if (roomBtn.hidden) return;
  roomEl.hidden = !on;
  if (!on) return;
  markRoomRead();
  roomList.scrollTop = roomList.scrollHeight;
};
// an open editor keeps its note as it is; closing it draws the note again
const refreshNote = (key) => { if (key !== null && (!editing || editing.key !== key)) renderNote(key); };
const takeRoom = (pulled) => {
  const touched = new Set();
  for (const {seq, value} of pulled) {
    const message = noteRules.readMessage(value);
    const place = noteRules.placeMessage(message, noteIds());
    if (place === 'drop') continue;
    roomMessages.push({seq, message});
    roomList.appendChild(roomItem(message, false));
    if (place === 'box and panel') touched.add(noteKeyOf(message.note));
  }
  roomBtn.hidden = !(pullState.shown && roomMessages.length);
  for (const key of touched) refreshNote(key);
  if (roomShown()) markRoomRead(); else updateRoomCount();
};
// reply as noteRules.pullStep reads it; the bridge decodes after only as a string
function pullInbox(after) {
  const why = (e) => String(e && e.message ? e.message : e);
  const read = (r) => (r && r.pageInbox && Array.isArray(r.pageInbox.messages) ? {ok: true, inbox: r.pageInbox}
    : {error: 'pull answered no pageInbox'});
  if (bridged()) {
    return agterm.request('session.overlay.pull', {args: {after: String(after)}}).then(read, (e) => ({bridge: true, error: why(e)}));
  }
  return fetch('/' + location.pathname.split('/')[1] + '/.agterm/pull?after=' + after)
    .then((res) => (res.ok ? res.json().then(read, (e) => ({error: why(e)})) : {status: res.status}), (e) => ({error: why(e)}));
}
const pullRoom = () => {
  pullInbox(pullState.after).then((reply) => {
    const step = noteRules.pullStep(pullState, reply);
    pullState = step.state;
    if (step.next !== null) setTimeout(pullRoom, step.next);
    takeRoom(step.messages);
  });
};
// a reload pulls from 0 and gets the kept history back; what was read before it stays read
const startRoom = () => {
  if (!data.inbox || pullState) return;
  try { roomRead = Number(localStorage.getItem(readKey)) || 0; } catch (e) { /* storage is optional */ }
  roomBtn.addEventListener('click', () => toggleRoom());
  roomEl.querySelector('.room-close').addEventListener('click', () => toggleRoom(false));
  pullState = noteRules.pullStart();
  pullRoom();
};

// one popup serves the heading list, the note list and the inbox; a source supplies {label, text, level, go} items,
// with an optional cls
const tocEl = document.getElementById('toc');
const tocQuery = tocEl.querySelector('.toc-q');
const tocList = tocEl.querySelector('.toc-list');
const tocBtn = document.getElementById('toc-btn');
const countBtn = document.getElementById('count');
let pickItems = [];
let tocShown = [];
let tocSel = 0;
let tocHome = 0;

// subsequence match, leftmost per letter; runs and word starts score higher, an earlier first hit breaks ties
const fuzzy = (query, text) => {
  const t = text.toLowerCase();
  const pos = [];
  let score = 0;
  let from = 0;
  for (const ch of query.toLowerCase().replace(/\s+/g, '')) {
    const at = t.indexOf(ch, from);
    if (at < 0) return null;
    score += 1;
    if (pos.length && at === pos[pos.length - 1] + 1) score += 3;
    if (at === 0 || /[\s\-_/.(]/.test(t[at - 1])) score += 2;
    pos.push(at);
    from = at + 1;
  }
  return {score: score - pos[0] * 0.01, pos};
};
const buildItem = (it) => {
  const el = document.createElement('div');
  el.className = 'toc-item l' + it.level + (it.cls ? ' ' + it.cls : '');
  el.innerHTML = '<span class="ln"></span><span class="t"></span>';
  el.querySelector('.ln').textContent = it.label;
  el.querySelector('.t').style.paddingLeft = (it.level - 1) * 16 + 'px';
  el.addEventListener('click', () => jumpPick(it));
  return {...it, el};
};
const paintTitle = (it, pos) => {
  const t = it.el.querySelector('.t');
  t.textContent = '';
  const hits = new Set(pos);
  for (let n = 0; n < it.text.length; n++) {
    if (!hits.has(n)) { t.append(it.text[n]); continue; }
    const b = document.createElement('b');
    b.className = 'hit';
    b.textContent = it.text[n];
    t.append(b);
  }
};
const filterPick = (query) => {
  const q = query.trim();
  const all = pickItems.map((it, i) => i);
  const matches = q ? all.map((i) => ({i, m: fuzzy(q, pickItems[i].text)})).filter((x) => x.m) : all.map((i) => ({i, m: {score: 0, pos: []}}));
  if (q) matches.sort((a, b) => b.m.score - a.m.score || a.i - b.i);
  tocShown = matches.map((x) => x.i);
  tocList.textContent = '';
  for (const x of matches) {
    paintTitle(pickItems[x.i], x.m.pos);
    tocList.append(pickItems[x.i].el);
  }
  if (!matches.length) tocList.innerHTML = '<div class="toc-empty">No matches</div>';
};
const selectToc = (n) => {
  if (!tocShown.length) return;
  tocSel = Math.max(0, Math.min(n, tocShown.length - 1));
  pickItems.forEach((it, i) => it.el.classList.toggle('sel', i === tocShown[tocSel]));
  pickItems[tocShown[tocSel]].el.scrollIntoView({block: 'nearest'});
};
const openPick = (items, home, placeholder) => {
  if (editing || !items.length) return;
  disarmSubmit();
  disarmCancel();
  pickItems = items.map(buildItem);
  tocList.style.setProperty('--ln', Math.max(...items.map((it) => String(it.label).length)) + 'ch');
  tocHome = home;
  tocQuery.value = '';
  tocQuery.placeholder = placeholder;
  filterPick('');
  tocEl.hidden = false;
  selectToc(tocHome);
  // a touch screen would raise its keyboard over half the list, so the list takes the focus there, which also keeps
  // a hardware keyboard's Space and Enter off a choice behind it; a typed letter moves to the search box in tocKeys
  if (matchMedia('(pointer: coarse)').matches) tocList.focus({preventScroll: true}); else tocQuery.focus();
};
const closeToc = () => { tocEl.hidden = true; tocQuery.blur(); };
const jumpPick = (it) => { closeToc(); it.go(); };

const goCard = (card, focus) => {
  reveal(card, 'center');
  card.querySelector(focus).focus({preventScroll: true});
};
const openAgents = () => {
  const rank = (n) => (n.kind === 'question' ? (hasAnswer(n) ? 1 : 0) : n.kind === 'remark' ? 2 : 3);
  const at = (n) => (n.lines.length ? n.lines[0] : 0);
  const items = agentNotes.slice().sort((a, b) => rank(a) - rank(b) || at(a) - at(b)).map((n) => ({
    label: spanText(n) || 'file',
    text: n.text.split('\n')[0],
    level: 1,
    cls: 'k-' + n.kind + (rank(n) === 1 ? ' answered' : ''),
    go: () => {
      cardTargetShown(n);
      reveal(cardOf.get(n.id), 'center');
      openerOf.get(n.id)();
    },
  }));
  openPick(items, 0, 'search the inbox');
};

const wirePickers = () => {
  tocBtn.addEventListener('click', openToc);
  countBtn.addEventListener('click', openNotes);
  document.getElementById('inbox-btn').addEventListener('click', openAgents);
  tocEl.addEventListener('click', (ev) => { if (ev.target === tocEl) closeToc(); });
  tocQuery.addEventListener('input', () => {
    filterPick(tocQuery.value);
    selectToc(tocQuery.value.trim() ? 0 : tocHome);
  });
};
// letters type into the search box, so only navigation keys are taken; editing chords like cmd-a stay
const tocKeys = (ev) => {
  if (ev.key.length === 1 && ev.key !== ' ' && !ev.metaKey && !ev.ctrlKey && !ev.altKey && document.activeElement !== tocQuery) {
    tocQuery.focus();
    return;
  }
  const step = {ArrowDown: 1, ArrowUp: -1};
  if (ev.ctrlKey && (ev.key === 'n' || ev.key === 'p')) { ev.preventDefault(); selectToc(tocSel + (ev.key === 'n' ? 1 : -1)); return; }
  if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey || ev.altKey)) { ev.preventDefault(); return; }
  if (ev.key in step) { ev.preventDefault(); selectToc(tocSel + step[ev.key]); return; }
  if (ev.key === 'Enter') { ev.preventDefault(); if (tocShown.length) jumpPick(pickItems[tocShown[tocSel]]); return; }
  if (ev.key === 'Escape') { ev.preventDefault(); closeToc(); return; }
  if (ev.key === 'Tab') ev.preventDefault();
};

// the submit chord and the keys of a card or an unfocused open editor; true when the page must not act on the key itself
const noteKeyDown = (ev) => {
  const inCard = ev.target.closest && ev.target.closest('.agent-note');
  // a focused choice or card text keeps Space, Enter, the arrows and Tab; a plain letter or a page key is a page shortcut
  const shortcut = !editing && !ev.metaKey && !ev.ctrlKey && !ev.altKey
    && ((ev.key.length === 1 && ev.key !== ' ') || ['PageUp', 'PageDown', 'Home', 'End'].includes(ev.key));
  // an open editor keeps the keyboard, except that a choice of its own card still takes these keys
  const choiceKey = inCard && ev.target.closest('.an-opts') && editing && editing.agent === inCard.dataset.agent
    && !ev.metaKey && !ev.ctrlKey && (!ev.altKey || ev.key === 'Tab')
    && ['Enter', ' ', 'Tab', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(ev.key);
  const editorKeys = editing && !editing.host.contains(ev.target) && !choiceKey;
  if (inCard && !shortcut && !editorKeys) {
    const own = editing && editing.agent === inCard.dataset.agent;
    if (ev.key === 'Escape') { ev.preventDefault(); if (own) closeEditor(); else ev.target.blur(); return true; }
    if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey)) {
      ev.preventDefault();
      if (own) editing.commit();
      if (!ev.repeat && sendKey(ev)) sendNotes(); else if (!own && !ev.repeat) keySubmit();
      return true;
    }
    if (!['Meta', 'Control', 'Shift', 'Alt'].includes(ev.key)) { disarmSubmit(); disarmCancel(); }
    return true;
  }
  // selecting page text takes focus from an open note; keys go back to it, but copy stays with the selection
  if (editing && !editing.host.contains(document.activeElement)) {
    if (ev.key === 'Escape') { ev.preventDefault(); closeEditor(); return true; }
    if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey)) {
      ev.preventDefault();
      editing.commit();
      if (sendKey(ev) && !ev.repeat) sendNotes();
      return true;
    }
    const chord = ev.metaKey || ev.ctrlKey;
    if (!['Meta', 'Control', 'Shift', 'Alt'].includes(ev.key) && (!chord || ev.key === 'v')) editing.ta.focus();
  }
  // a held chord auto-repeats, which would arm and confirm in one press; with Shift it is Send's chord
  if (ev.key === 'Enter' && (ev.metaKey || ev.ctrlKey) && !editing) {
    ev.preventDefault();
    if (!ev.repeat) { if (sendKey(ev)) sendNotes(); else keySubmit(); }
    return true;
  }
  if (!['Meta', 'Control', 'Shift', 'Alt'].includes(ev.key)) disarmSubmit();
  if (!['Meta', 'Control', 'Shift', 'Alt', 'Escape', 'Q'].includes(ev.key)) disarmCancel();
  return false;
};
