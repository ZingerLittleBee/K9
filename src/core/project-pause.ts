import type { K9Database } from "./db";
import { findProject, findRepo } from "./projects";
import type { K9Config, ProjectConfig } from "./types";

const PAUSED_SINCE = "project_paused_since:";
const CATCH_UP_SINCE = "project_catch_up_since:";

export function projectPausedSince(db: K9Database, projectId: string): string | null {
  return db.getMeta(`${PAUSED_SINCE}${projectId}`);
}

export function projectCatchUpSince(db: K9Database, projectId: string): string | null {
  return db.getMeta(`${CATCH_UP_SINCE}${projectId}`);
}

export function notePauseStart(db: K9Database, projectId: string): boolean {
  if (projectPausedSince(db, projectId) !== null) {
    return false;
  }
  db.setMeta(`${PAUSED_SINCE}${projectId}`, new Date().toISOString());
  return true;
}

export function notePauseEnd(db: K9Database, projectId: string): void {
  const since = projectPausedSince(db, projectId);
  if (since === null) {
    return;
  }
  db.transaction(() => {
    if (projectCatchUpSince(db, projectId) === null) {
      db.setMeta(`${CATCH_UP_SINCE}${projectId}`, since);
    }
    db.deleteMeta(`${PAUSED_SINCE}${projectId}`);
  });
}

export function noteCatchUpDone(db: K9Database, projectId: string): void {
  db.deleteMeta(`${CATCH_UP_SINCE}${projectId}`);
}

export function forgetPause(db: K9Database, projectId: string): void {
  db.deleteMeta(`${PAUSED_SINCE}${projectId}`);
  db.deleteMeta(`${CATCH_UP_SINCE}${projectId}`);
}

export function isProjectPaused(config: K9Config, db: K9Database, projectId: string): boolean {
  return findProject(config, projectId)?.paused === true || projectPausedSince(db, projectId) !== null;
}

export function pausedProjectOf(
  config: K9Config,
  db: K9Database,
  repoKey: string | null | undefined
): ProjectConfig | null {
  const repo = repoKey ? findRepo(config, repoKey) : null;
  return repo && isProjectPaused(config, db, repo.project_id) ? findProject(config, repo.project_id) : null;
}

export function isRepoPaused(config: K9Config, db: K9Database, repoKey: string | null | undefined): boolean {
  return pausedProjectOf(config, db, repoKey) !== null;
}
