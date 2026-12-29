import { EventType, makeEvent, makeTimeSlicePayload, nextSequenceCandidate } from '../../canonical/s2b/v2.6/model.mjs';
import { LessonPlayerSessionController } from '../../canonical/s3/lesson-player/v0.1/session-controller.mjs';
import { createSpeakingSubmissionService } from '../../canonical/s4/speaking/v0.1/speaking-submission.mjs';
import { createHumanReviewBridgeService } from '../../canonical/s4/review/v0.1/human-review-bridge.mjs';
import { deriveMasterySnapshot } from '../../canonical/s5/mastery/v0.1/mastery-engine.mjs';
import { buildValidatedLearningTimeLedger } from '../../canonical/s6/time/v0.1/validated-learning-time-ledger.mjs';
import { buildTeacherLearnerView, createTeacherValidationService } from '../../canonical/s7/teacher/v0.1/teacher-os.mjs';
import { buildEmployerLearnerView } from '../../canonical/s8/employer/v0.1/employer-os.mjs';
import { createSupabaseClient } from './supabase-client.mjs';
import { createCloudPersistence, employerSource } from './cloud-persistence.mjs';
import { LESSONS, findLesson } from './lessons/index.mjs';

const $ = selector => document.querySelector(selector);
const esc = s => String(s ?? '').replace(/[&<>"']/g, m => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
const fmt = ms => { const s = Math.floor(ms / 1000); return s < 60 ? `${s}s` : `${Math.floor(s / 60)}m ${s % 60}s`; };
const panel = $('#panel');
const LEARNER_STATUS = { ACTIVE: 'În curs', AWAITING_HUMAN_REVIEW: 'Așteaptă profesorul', READY_TO_COMPLETE: 'Gata de finalizare', COMPLETED: 'Terminată' };
const PATH_STATUS = { NOT_STARTED: 'Neîncepută', IN_PROGRESS: 'În curs', IN_REVIEW: 'Așteaptă profesorul', AWAITING_HUMAN_REVIEW: 'Așteaptă profesorul', REVIEW_RESOLVED_PATH_PENDING: 'Verificată, de continuat', COMPLETED: 'Terminată', UNKNOWN: 'Necunoscut' };
const DECISION = { PENDING: 'De verificat', VALID: 'Acceptat', RETRY: 'De repetat', NEEDS_SUPPORT: 'Are nevoie de ajutor' };
const MESSAGES = {
  invalid_credentials: 'Emailul sau parola nu sunt corecte.', CLOUD_OFFLINE: 'Nu există conexiune la server. Încercați din nou.',
  CLOUD_SESSION_EXPIRED: 'Sesiunea a expirat. Autentificați-vă din nou.', CLOUD_SESSION_IDLE: 'V-am scos din cont după 30 de minute fără activitate.',
  RPM_RATE_LIMIT: 'Prea multe acțiuni într-un minut. Așteptați puțin.', RPM_SPEAKING_RECORDING_REQUIRED: 'Exercițiul de vorbire cere o înregistrare, care nu este încă disponibilă.',
  mfa_verification_failed: 'Codul nu este corect. Folosiți codul afișat acum în aplicație.', mfa_challenge_expired: 'Codul a expirat. Introduceți codul nou.',
  RPM_MFA_REQUIRED: 'Este nevoie de codul din aplicația de autentificare. Ieșiți din cont și intrați din nou.',
  RPM_LESSON_NOT_APPROVED: 'Lecția nu este disponibilă pentru organizația dumneavoastră.',
  RPM_ACCESS_DENIED: 'Nu aveți acces la aceste date.',
  CLOUD_CONFIG_MISSING: 'Aplicația nu este încă legată la baza de date.', RPM_EVENT_SEQUENCE_CONFLICT: 'Lecția a fost continuată în altă fereastră. Am reîncărcat progresul.'
};
let client, busy = false;
// Tells the server that a lesson is open and in use. Set only while a lesson is on the screen.
let presence = null, usedAt = 0, signalledAt = 0;
function signal(force = false) {
  const wait = Date.now() - signalledAt;
  if (!presence || document.visibilityState !== 'visible' || Date.now() - usedAt > 60_000 || (wait < 20_000 && !force)) return;
  signalledAt = Date.now();
  presence().catch(() => { /* a lost signal only means less time counted */ });
}

function showError(error) {
  const code = error?.detail?.storeCode ?? error?.detail?.cause ?? error?.code ?? 'EROARE_NEASTEPTATA';
  $('#alert').textContent = MESSAGES[code] ?? `Operațiunea nu a reușit. Cod: ${code}`;
  $('#alert').classList.remove('hidden');
  return code;
}
// One action at a time: a double tap must not write twice.
async function run(action, recover) {
  if (busy) return;
  busy = true; $('#alert').classList.add('hidden');
  document.querySelectorAll('button').forEach(b => { b.disabled = true; });
  try { await action(); }
  catch (error) {
    const code = showError(error);
    if (code === 'CLOUD_SESSION_EXPIRED' || !client?.signedIn()) renderLogin();
    else if (recover) try { await recover(); } catch (again) { showError(again); }
  } finally { busy = false; document.querySelectorAll('button').forEach(b => { b.disabled = false; }); }
}
const on = (selector, handler) => document.querySelectorAll(selector).forEach(node => { node.onclick = () => handler(node); });
const metric = (label, value) => `<div class="metric"><span>${esc(label)}</span><b>${esc(value)}</b></div>`;

function renderLogin() {
  presence = null;
  $('#who').textContent = 'Limba română pentru muncă';
  panel.innerHTML = `<form class="card" id="login"><h1>Autentificare</h1>
    <label class="field">Email<input name="email" type="email" autocomplete="username" required></label>
    <label class="field">Parolă<input name="password" type="password" autocomplete="current-password" required></label>
    <button class="action primary" type="submit">Intră în cont</button></form>`;
  $('#login').onsubmit = event => {
    event.preventDefault();
    const form = new FormData(event.target);
    run(async () => { await client.signIn(String(form.get('email')).trim(), String(form.get('password'))); await openHome(); });
  };
}
// Two-step sign-in: the second step at each sign-in, and turning it on.
function codeForm(factorId, title, intro) {
  panel.innerHTML = `<form class="card" id="mfa"><h1>${esc(title)}</h1>${intro}
    <label class="field">Codul din 6 cifre<input name="code" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9]{6}" maxlength="6" required></label>
    <button class="action primary" type="submit">Confirmă</button></form>${footer}`;
  $('#mfa').onsubmit = event => {
    event.preventDefault();
    const code = String(new FormData(event.target).get('code'));
    run(async () => { await client.mfaVerify(factorId, code); await openHome(); });
  };
  on('#out', signOut);
}
async function openVerify() {
  const factorId = await client.mfaVerifiedFactor();
  if (!factorId) throw Object.assign(new Error(), { code: 'RPM_MFA_REQUIRED' });
  codeForm(factorId, 'Al doilea pas', '<p>Deschideți aplicația de autentificare de pe telefon și scrieți codul pentru RPM LEARN.</p>');
}
async function openEnroll() {
  const { factorId, secret, qr } = await client.mfaEnroll();
  const image = qr.startsWith('data:image/svg+xml') ? qr : qr.includes('<svg') ? 'data:image/svg+xml;utf-8,' + encodeURIComponent(qr) : '';
  codeForm(factorId, 'Conectare în doi pași', `<ol><li>Deschideți pe telefon o aplicație de autentificare, de exemplu Google Authenticator sau aplicația Parole de pe iPhone.</li>
    <li>Scanați codul de mai jos sau scrieți cheia.</li><li>Introduceți codul din 6 cifre din aplicație.</li></ol>
    ${image ? `<img class="qr" alt="Cod QR pentru aplicația de autentificare" src="${esc(image)}">` : ''}<p class="small">Cheia: <b id="secret">${esc(secret)}</b></p>
    <div class="notice">De acum, la fiecare conectare veți avea nevoie de telefon. Dacă îl pierdeți, administratorul vă poate reseta al doilea pas.</div>`);
}
async function openHome() {
  const contexts = await client.rpc('rpm_my_context');
  if (!contexts.length) {
    panel.innerHTML = '<div class="card"><h2>Contul nu este încă activat</h2><p>Administratorul trebuie să vă adauge la o organizație.</p><button class="link" id="out">Ieși din cont</button></div>';
    on('#out', signOut); return;
  }
  if (contexts.length === 1) return openContext(contexts[0]);
  panel.innerHTML = `<div class="card"><h2>Alegeți organizația</h2>${contexts.map((c, i) => `<button class="action pick" data-i="${i}">${esc(c.tenantName)}</button>`).join('')}</div>`;
  on('.pick', node => run(() => openContext(contexts[Number(node.dataset.i)])));
}
function openContext(context) {
  const names = { LEARNER: 'Cursant', TEACHER: 'Profesor', EMPLOYER_VIEWER: 'Angajator', TENANT_ADMIN: 'Administrator' };
  $('#who').textContent = `${names[context.role]} · ${context.tenantName}`;
  if (context.stepUp === 'VERIFY') return openVerify();
  if (context.stepUp === 'ENROLL') return openEnroll();
  if (context.role === 'LEARNER') return openLearner(context);
  if (context.role === 'TEACHER') return openTeacher(context);
  return openEmployer(context);
}
const signOut = () => run(async () => { await client.signOut(); renderLogin(); });
const footer = '<button class="link" id="out">Ieși din cont</button>';

// The server decides which lessons this account has. A lesson that this page does not know is left out.
async function readLessons(context, enrollmentId) {
  const rows = await client.rpc('rpm_lessons', { p_tenant: context.tenantId, p_enrollment: enrollmentId });
  return rows.map(row => ({ ...row, lesson: findLesson(row.lessonId, row.contentVersion) })).filter(row => row.lesson);
}
const lessonList = rows => rows.map((r, i) => `<button class="action lesson" data-i="${i}"><b>${i + 1}. ${esc(r.lesson.title)}</b><br><span class="small">${r.draft ? 'Ciornă · ' : ''}${esc(PATH_STATUS[r.status])} · ${r.completedItems} din ${r.totalItems} exerciții</span></button>`).join('');
const DRAFT_NOTE = '<div class="notice">Lecțiile marcate „Ciornă” nu au fost încă verificate de un profesor.</div>';

async function openLearner(context) {
  presence = null;
  const enrollment = context.enrollments[0];
  if (!enrollment) { panel.innerHTML = `<div class="card"><h2>Nu aveți încă un curs</h2></div>${footer}`; on('#out', signOut); return; }
  const rows = await readLessons(context, enrollment.enrollmentId);
  if (rows.length === 1) return openLesson(context, enrollment, rows[0].lesson);
  panel.innerHTML = `<div class="card"><h1>Lecțiile mele</h1>${rows.some(r => r.draft) ? DRAFT_NOTE : ''}<div class="list">${lessonList(rows) || '<div class="row">Nu există încă lecții.</div>'}</div></div>${footer}`;
  on('.lesson', node => run(() => openLesson(context, enrollment, rows[Number(node.dataset.i)].lesson)));
  on('#out', signOut);
}
async function openLesson(context, enrollment, lesson) {
  const scope = { subjectId: enrollment.learnerId, organisationId: context.tenantId, role: 'LEARNER' };
  const { eventStore, reload } = createCloudPersistence({ client, lesson, tenantId: context.tenantId, enrollmentId: enrollment.enrollmentId, learnerId: enrollment.learnerId });
  let last = 0, shownMono = 0, shownWall = 0, view;
  const now = () => (last = Math.max(last + 1, Date.now()));
  const sessionId = 'cloud-' + enrollment.enrollmentId;
  const controller = new LessonPlayerSessionController({ lesson, eventStore, scope, sessionId, now });
  const speaking = createSpeakingSubmissionService({ lesson, eventStore, scope, sessionId, now });

  async function credit(sourceType) {
    const all = await eventStore.listEvents(lesson.lessonId, lesson.contentVersion);
    const source = [...all].reverse().find(e => e.type === sourceType);
    const mono = Math.floor(performance.now()), wall = Date.now();
    const payload = makeTimeSlicePayload({ previousMono: shownMono, currentMono: mono, previousWall: shownWall, currentWall: wall,
      foreground: document.visibilityState === 'visible', basis: 'meaningful_interaction',
      sourceEventType: source.type, sourceEventId: source.eventId, sourceEventSeq: source.seq });
    if (payload.durationMs <= 0) return;
    const chain = await eventStore.inspectSequenceChain(lesson.lessonId, lesson.contentVersion);
    await eventStore.append(makeEvent({ type: EventType.TIME_SLICE, lessonId: lesson.lessonId, contentVersion: lesson.contentVersion,
      seq: nextSequenceCandidate(chain.contiguousHead), itemId: source.itemId, payload, ts: now(), sessionId: source.sessionId, ...scope }));
  }
  const recover = async () => { await reload(); view = await controller.refresh(); render(); };
  const act = action => run(async () => { await action(); view = await controller.refresh(); render(); }, recover);
  const answer = (item, response) => act(async () => {
    const before = view.progress.completedItems;
    const after = await controller.answer(item.id, response);
    await credit(EventType.ITEM_ANSWERED);
    if (after.progress.completedItems === before) retry = item.feedbackRetry ?? 'Mai încercați.';
  });
  let retry = '';

  function interaction(item) {
    if (!item || view.status !== 'ACTIVE') return '';
    if (item.choices) return item.choices.map(c => `<button class="action answer" data-value="${esc(c)}">${esc(c)}</button>`).join('');
    if (item.type === 'order_words') {
      const shuffled = [...item.tokens].sort((a, b) => a.localeCompare(b, 'ro'));
      return `<div class="picked" id="picked"></div>${shuffled.map(t => `<button class="action token" data-value="${esc(t)}">${esc(t)}</button>`).join('')}<button class="action" id="clear">Șterge</button><button class="action primary" id="order">Verifică ordinea</button>`;
    }
    if (item.type === 'checkpoint') return item.scenarios.map((s, i) => `<fieldset class="row"><legend><b>${esc(s.text)}</b></legend>${s.choices.map(c => `<label><input type="radio" name="cp${i}" value="${esc(c)}"> ${esc(c)}</label><br>`).join('')}</fieldset>`).join('') + '<button class="action primary" id="checkpoint">Verifică</button>';
    return '<div class="notice">Repetați propoziția cu voce tare. Profesorul verifică exercițiul. În această versiune de test nu se înregistrează sunet.</div><button class="action primary" id="speak">Trimite la profesor</button>';
  }
  function render() {
    const item = view.currentItem;
    const title = view.status === 'COMPLETED' ? 'Lecția este terminată' : view.status === 'AWAITING_HUMAN_REVIEW' ? 'Profesorul verifică exercițiul de vorbire'
      : view.status === 'READY_TO_COMPLETE' ? 'Toate exercițiile sunt gata' : item?.prompt;
    panel.innerHTML = `<div class="card"><h1>${esc(lesson.title)}</h1><div class="meta"><span class="status" data-status="${esc(view.status)}">${esc(LEARNER_STATUS[view.status] ?? view.status)}</span></div>
      <progress value="${view.progress.completedItems}" max="${view.progress.totalItems}"></progress><div class="small">${view.progress.completedItems} din ${view.progress.totalItems} exerciții</div></div>
      <div class="card">${retry ? `<div class="notice">${esc(retry)}</div>` : ''}<h2>${esc(title)}</h2>
      ${item?.audioText && view.status === 'ACTIVE' ? '<button class="action" id="listen">🔊 Ascultă</button>' : ''}${interaction(item)}
      ${view.status === 'READY_TO_COMPLETE' ? '<button class="action primary" id="complete">Finalizează lecția</button>' : ''}
      ${view.status === 'AWAITING_HUMAN_REVIEW' ? '<button class="action" id="again">Verifică din nou</button>' : ''}</div><button class="link" id="lessons">Toate lecțiile</button><br>${footer}`;
    retry = '';
    let picked = [];
    on('.answer', node => answer(item, node.dataset.value));
    on('.token', node => { picked.push(node.dataset.value); node.classList.add('hidden'); $('#picked').textContent = picked.join(' '); });
    on('#clear', () => { picked = []; $('#picked').textContent = ''; document.querySelectorAll('.token').forEach(n => n.classList.remove('hidden')); });
    on('#order', () => answer(item, picked));
    on('#checkpoint', () => {
      const chosen = item.scenarios.map((_, i) => document.querySelector(`input[name="cp${i}"]:checked`)?.value ?? null);
      if (chosen.includes(null)) { $('#alert').textContent = 'Alegeți câte un răspuns pentru fiecare situație.'; $('#alert').classList.remove('hidden'); return; }
      answer(item, chosen);
    });
    on('#speak', () => act(async () => {
      await speaking.submit({ itemId: item.id, mediaRef: 'demo://no-recording', clientSubmissionId: crypto.randomUUID() });
      await credit(EventType.SPEAKING_SUBMITTED);
    }));
    on('#complete', () => act(() => controller.complete()));
    on('#again', () => run(recover));
    on('#lessons', () => run(() => openLearner(context)));
    on('#listen', () => {
      const speech = new SpeechSynthesisUtterance(item.audioText); speech.lang = 'ro-RO'; speech.rate = .88;
      speechSynthesis.cancel(); speechSynthesis.speak(speech);
    });
    on('#out', signOut);
    shownMono = Math.floor(performance.now()); shownWall = Date.now();
    presence = view.status === 'ACTIVE' ? () => client.rpc('rpm_presence', { p_tenant: context.tenantId, p_enrollment: enrollment.enrollmentId, p_lesson: lesson.lessonId, p_version: lesson.contentVersion }) : null;
  }
  view = await controller.start(); render(); usedAt = Date.now(); signal(true);
}

async function openTeacher(context) {
  const learners = await client.rpc('rpm_teacher_learners', { p_tenant: context.tenantId });
  panel.innerHTML = `<div class="card"><h1>Cursanții mei</h1><div class="list">${learners.length ? learners.map((l, i) => `<button class="action learner" data-i="${i}">${esc(l.label)}</button>`).join('') : '<div class="row">Nu aveți cursanți repartizați.</div>'}</div></div>
    ${context.mfaActive ? '<p class="small">Conectarea în doi pași este activă.</p>' : '<button class="link" id="enroll">Activează conectarea în doi pași</button><br>'}${footer}`;
  on('.learner', node => run(() => openTeacherLessons(context, learners[Number(node.dataset.i)])));
  on('#enroll', () => run(openEnroll));
  on('#out', signOut);
}
async function openTeacherLessons(context, learner) {
  const rows = await readLessons(context, learner.enrollmentId);
  if (rows.length === 1) return openTeacherLearner(context, learner, rows[0].lesson, true);
  panel.innerHTML = `<div class="card"><h1>${esc(learner.label)}</h1>${rows.some(r => r.draft) ? DRAFT_NOTE : ''}<div class="list">${lessonList(rows)}</div></div><button class="link" id="back">Înapoi la cursanți</button><br>${footer}`;
  on('.lesson', node => run(() => openTeacherLearner(context, learner, rows[Number(node.dataset.i)].lesson)));
  on('#back', () => run(() => openTeacher(context)));
  on('#out', signOut);
}
async function openTeacherLearner(context, learner, lesson, only = false) {
  const teacher = { teacherId: context.actorId, organisationId: context.tenantId, role: 'TEACHER' };
  const stores = createCloudPersistence({ client, lesson, tenantId: context.tenantId, enrollmentId: learner.enrollmentId, learnerId: learner.learnerId });
  const reviewer = createHumanReviewBridgeService({ reviewStore: stores.reviewStore, reviewer: { reviewerId: teacher.teacherId, organisationId: teacher.organisationId, role: 'TEACHER' } });
  const validator = createTeacherValidationService({ validationStore: stores.validationStore, teacher });

  async function read() {
    const events = await stores.eventStore.listEvents(lesson.lessonId, lesson.contentVersion);
    const reviews = await stores.reviewStore.listReviews(), validations = await stores.validationStore.listValidations();
    const server = (await readLessons(context, learner.enrollmentId)).find(r => r.lesson === lesson);
    if (!events.length) return { events, validations, view: null };
    const masterySnapshot = deriveMasterySnapshot({ lesson, events, humanReviews: reviews });
    const learningTimeLedger = buildValidatedLearningTimeLedger({ lesson, events, trustedHumanReviews: reviews });
    return { events, validations, serverMs: server?.serverActiveMs ?? 0, view: buildTeacherLearnerView({ lesson, events, masterySnapshot, learningTimeLedger, humanReviews: reviews, teacher }) };
  }
  async function publish() {
    // The server computes the report. The browser only names the lesson.
    await client.rpc('rpm_publish_summary', { p_tenant: context.tenantId, p_enrollment: learner.enrollmentId, p_lesson: lesson.lessonId, p_version: lesson.contentVersion });
  }
  const recover = async () => { await stores.reload(); await render(); };
  const act = action => run(async () => { await stores.reload(); await action(await read()); await publish(); await render(); }, recover);

  async function render() {
    const { view, validations, serverMs } = await read();
    const done = validations.some(v => v.validationKind === 'FINAL' && v.decision === 'VALID');
    panel.innerHTML = `<div class="card"><h1>${esc(learner.label)}</h1><p>${esc(lesson.title)}</p>${view ? `<div class="grid">${metric('Lecție', PATH_STATUS[view.learnerStatus])}${metric('Exerciții', `${view.progress.completedItems}/${view.progress.totalItems}`)}${metric('Timp de lucru', fmt(serverMs))}</div>
      <h3>Exerciții de vorbire</h3><div class="list">${view.speakingReviewQueue.length ? view.speakingReviewQueue.map(q => `<div class="row"><b>${esc(DECISION[q.status])}</b>${q.status === 'PENDING' ? ['VALID', 'RETRY', 'NEEDS_SUPPORT'].map(d => `<button class="action review" data-event="${esc(q.speakingEventId)}" data-decision="${d}">${DECISION[d]}</button>`).join('') : ''}</div>`).join('') : '<div class="row">Nicio trimitere.</div>'}</div>
      ${view.learnerStatus === 'COMPLETED' && !done ? '<button class="action primary" id="final">Validează lecția</button>' : ''}${done ? '<div class="notice ok">Lecția este validată de profesor. Nu este un certificat.</div>' : ''}
      <button class="action" id="publish">Actualizează raportul pentru angajator</button>` : '<div class="row">Cursantul nu a început lecția.</div>'}</div>
      <button class="link" id="back">${only ? 'Înapoi la cursanți' : 'Înapoi la lecții'}</button><br>${footer}`;
    on('.review', node => act(s => reviewer.review({ speakingEvent: s.events.find(e => e.eventId === node.dataset.event), clientReviewId: crypto.randomUUID(), decision: node.dataset.decision })));
    on('#final', () => act(s => validator.validate({ teacherView: s.view, clientValidationId: crypto.randomUUID(), validationKind: 'FINAL', decision: 'VALID' })));
    on('#publish', () => act(async () => {}));
    on('#back', () => run(() => only ? openTeacher(context) : openTeacherLessons(context, learner)));
    on('#out', signOut);
  }
  await render();
}

async function openEmployer(context) {
  const learners = await client.rpc('rpm_employer_learners', { p_tenant: context.tenantId });
  const employer = { employerId: context.actorId, organisationId: context.tenantId, role: 'EMPLOYER' };
  const cards = learners.map(l => {
    const rows = l.summaries.map(summary => {
      const view = buildEmployerLearnerView({ employer, teacherValidations: l.validations, teacherView: employerSource({ tenantId: context.tenantId, learnerId: l.learnerId, summary }) });
      const title = LESSONS.find(x => x.lessonId === summary.lessonId)?.title ?? summary.lessonId;
      return `<h3>${esc(title)}</h3><div class="grid">${metric('Stare', PATH_STATUS[view.learnerStatus])}${metric('Progres', Math.round(view.progress.ratio * 100) + '%')}${metric('Timp de lucru', fmt(view.validatedLearningTimeMs))}${metric('Validată de profesor', view.validations.finalValidated ? 'Da' : 'Nu')}</div><p class="small">Raport din ${esc(new Date(summary.publishedAt).toLocaleString('ro-RO'))}</p>`;
    }).join('');
    return `<div class="card"><h2>${esc(l.label)}</h2>${rows || '<div class="row">Profesorul nu a publicat încă un raport.</div>'}</div>`;
  }).join('');
  panel.innerHTML = `<div class="card"><h1>Angajați înscriși</h1><div class="notice">Conformitatea legală nu este stabilită. Regulile așteaptă avizul juridic.</div></div>${cards}<button class="action" id="reload">Reîncarcă</button>${footer}`;
  on('#reload', () => run(() => openEmployer(context)));
  on('#out', signOut);
}

// A shared computer must not stay signed in: activity keeps the session, a pause ends it.
for (const type of ['pointerdown', 'keydown']) addEventListener(type, () => { client?.touch(); usedAt = Date.now(); signal(); }, { passive: true });
setInterval(signal, 5_000);
setInterval(() => { if (!busy && client?.expireIdle()) { renderLogin(); showError({ code: 'CLOUD_SESSION_IDLE' }); } }, 15_000);

await run(async () => {
  let config = null;
  try { const response = await fetch('./config.json', { cache: 'no-store' }); if (response.ok) config = await response.json(); } catch { /* handled as missing */ }
  try {
    let storage = null;
    try { storage = window.sessionStorage; } catch { /* memory-only session */ }
    client = createSupabaseClient({ config, storage });
  } catch (error) {
    panel.innerHTML = '<div class="card"><h2>Conectarea nu este configurată</h2><p>Lipsesc adresa proiectului Supabase și cheia publică.</p></div>';
    showError(error); return;
  }
  if (client.signedIn()) await openHome(); else renderLogin();
});
