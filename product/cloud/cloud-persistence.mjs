// Server-backed stores with the same ports as product/browser-recovery.mjs.
import { analyseLearningReplay, canonicalJson } from '../../canonical/s2b/v2.6/model.mjs';
import { CloudError } from './supabase-client.mjs';

export function createCloudPersistence({ client, lesson, tenantId, enrollmentId, learnerId }) {
  const snapshot = canonicalJson(lesson);
  let state = null;
  const copy = value => structuredClone(value);
  const args = { p_tenant: tenantId, p_enrollment: enrollmentId };

  async function load() {
    const data = await client.rpc('rpm_lesson_state', { ...args, p_lesson: lesson.lessonId, p_version: lesson.contentVersion });
    if (data?.learnerId !== learnerId) throw new CloudError('CLOUD_LEARNER_MISMATCH');
    const parse = rows => rows.map(row => JSON.parse(row));
    const next = { events: parse(data.events), reviews: parse(data.reviews), validations: parse(data.validations) };
    if (next.events.some(e => e.subjectId !== learnerId || e.organisationId !== tenantId)) throw new CloudError('CLOUD_EVENT_SCOPE_MISMATCH');
    const replay = analyseLearningReplay(lesson, next.events, { trustedHumanReviews: next.reviews });
    if (!replay.valid) throw new CloudError('CLOUD_REPLAY_BLOCKED:' + replay.code);
    state = next;
  }
  const ready = async () => { if (!state) await load(); return state; };
  const matches = (lessonId, version) => lessonId === lesson.lessonId && version === lesson.contentVersion;

  async function append(rpc, collection, idField, record) {
    const current = (await ready())[collection].find(row => row[idField] === record[idField]);
    if (current) {
      if (canonicalJson(current) !== canonicalJson(record)) throw new CloudError('CLOUD_ID_REUSE_MISMATCH');
      return { status: 'duplicate', record: copy(current), event: copy(current) };
    }
    if (collection === 'events') {
      const replay = analyseLearningReplay(lesson, [...state.events, record], { trustedHumanReviews: state.reviews });
      if (!replay.valid) throw new CloudError('CLOUD_REPLAY_BLOCKED:' + replay.code);
    }
    let status;
    try { status = await client.rpc(rpc, { ...args, p_record: JSON.stringify(record) }); }
    catch (error) { state = null; throw error; } // the write may have landed: read the server again before going on
    state[collection].push(copy(record));
    return { status, record: copy(record), event: copy(record) };
  }

  return Object.freeze({
    reload: load,
    eventStore: Object.freeze({
      async open() { await ready(); return true; },
      async activateContent(next) {
        if (canonicalJson(next) !== snapshot) throw new CloudError('CLOUD_CONTENT_MUTATION_BLOCKED');
        await ready(); return { status: 'initialize' };
      },
      async listEvents(id, version) { return matches(id, version) ? copy((await ready()).events) : []; },
      async listTrustedHumanReviews(id, version) { return matches(id, version) ? copy((await ready()).reviews) : []; },
      async inspectSequenceChain(id, version) {
        if (!matches(id, version)) throw new CloudError('CLOUD_CHAIN_IDENTITY_MISMATCH');
        const s = await ready();
        return analyseLearningReplay(lesson, s.events, { trustedHumanReviews: s.reviews });
      },
      append: event => append('rpm_append_event', 'events', 'eventId', event)
    }),
    reviewStore: Object.freeze({
      async open() { await ready(); return true; },
      async listReviews() { return copy((await ready()).reviews); },
      appendReview: record => append('rpm_append_review', 'reviews', 'reviewId', record)
    }),
    validationStore: Object.freeze({
      async open() { await ready(); return true; },
      async listValidations() { return copy((await ready()).validations); },
      appendValidation: record => append('rpm_append_validation', 'validations', 'validationId', record)
    })
  });
}

export function summaryRecord(teacherView, eventHead) {
  return JSON.stringify({
    lessonId: teacherView.lessonId, contentVersion: teacherView.contentVersion, learnerStatus: teacherView.learnerStatus,
    completedItems: teacherView.progress.completedItems, totalItems: teacherView.progress.totalItems,
    validatedLearningTimeMs: teacherView.validatedLearningTimeMs, eventHead
  });
}

// Rebuilds only the fields that the canonical Employer OS reads. The employer never receives the events.
export function employerSource({ tenantId, learnerId, summary }) {
  return {
    teacherOsVersion: 1, organisationId: tenantId, learnerSubjectId: learnerId,
    lessonId: summary.lessonId, contentVersion: summary.contentVersion, learnerStatus: summary.learnerStatus,
    progress: { completedItems: summary.completedItems, totalItems: summary.totalItems,
      ratio: summary.totalItems ? summary.completedItems / summary.totalItems : 0 },
    validatedLearningTimeMs: summary.validatedLearningTimeMs,
    rawLearnerResponsesExposed: false, xpExposed: false, gamificationExposed: false,
    certificateAuthority: false, legalAuthority: false, complianceRuleAuthority: false
  };
}
