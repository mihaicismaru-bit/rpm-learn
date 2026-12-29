// Every lesson that the cloud player can open. The server decides which of them an account may use.
import { lesson as help } from '../../../canonical/s2b/v2.6/fixture.mjs';
import { drafts } from './drafts.mjs';

// In teaching order: the approved lesson comes after the three classroom drafts of the same unit.
export const LESSONS = Object.freeze([...drafts.slice(0, 3), help, ...drafts.slice(3)]);
export const isDraft = lesson => lesson.contentVersion.includes('-draft.');
export const findLesson = (id, version) => LESSONS.find(l => l.lessonId === id && l.contentVersion === version) ?? null;
