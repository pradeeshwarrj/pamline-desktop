/**
 * Editing the project's config.yml from the Project screen.
 *
 * `draft` holds the values on screen; saving sends only the settings that
 * differ from what config.yml says now. The bridge changes just those lines
 * (comments and everything else stay), checks the file with pamline's own
 * reader first, and keeps a dated backup in config/backups/.
 */
import { runJob, failureMessage, pickSavePath } from './tauri';
import { project, applyInspect } from './project.svelte';
export type { Setting } from './project.svelte';

export const settings = $state({
  draft: {} as Record<string, unknown>,
  saving: false,
  message: '',
  error: '',
  backup: ''
});

export const id = (section: string, key: string) => `${section}.${key}`;

function originals(): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const s of project.facts?.settings ?? []) out[id(s.section, s.key)] = s.value ?? null;
  return out;
}

/** Put the saved values on screen (after opening a project, saving or discarding). */
export function resetDraft() {
  settings.draft = originals();
  settings.error = '';
}

let shownFor = '';
/**
 * Call from an $effect on screens that edit settings: loads the saved values
 * into the form when a project opens or its config.yml changes, and leaves
 * unsaved edits alone otherwise (so they survive moving between screens).
 */
export function syncDraft() {
  const f = project.facts;
  const key = f ? `${f.config}|${JSON.stringify(f.settings)}` : '';
  if (key && key !== shownFor) {
    shownFor = key;
    resetDraft();
  }
}

/** Settings whose value on screen differs from config.yml. */
export function changedSettings(): { section: string; key: string; value: unknown }[] {
  const orig = originals();
  return Object.entries(settings.draft)
    .filter(([k, v]) => JSON.stringify(v ?? null) !== JSON.stringify(orig[k] ?? null))
    .map(([k, value]) => {
      const dot = k.indexOf('.');
      return { section: k.slice(0, dot), key: k.slice(dot + 1), value: value ?? null };
    });
}

/**
 * Write the settings (with anything not yet saved) to the settings file, or,
 * with `target`, to a different file wherever the user wants. The app then
 * keeps using that file. Either way the previous version is backed up.
 */
export async function saveSettings(target?: string) {
  if (typeof target !== 'string') target = undefined; // e.g. a click event
  const changes = changedSettings();
  if (!project.folder || (!changes.length && !target)) return;
  settings.saving = true;
  settings.error = '';
  settings.message = '';
  try {
    const events = await runJob(
      target
        ? { job: 'config_save_as', project: project.folder, changes, target }
        : { job: 'config_save', project: project.folder, changes }
    );
    const saved = events.find((e) => e.type === 'config_saved');
    const finished = events.find((e) => e.type === 'finished');
    if (saved && finished?.status === 'ok') {
      applyInspect(events);
      project.created = '';
      settings.backup = String(saved.backup ?? '');
      settings.message = `${changes.length}`;
      resetDraft();
    } else if (!saved && finished?.status === 'ok') {
      /* nothing to do */
    } else {
      settings.error = failureMessage(events, 'The settings could not be saved.');
    }
  } catch (e) {
    settings.error = String(e);
  } finally {
    settings.saving = false;
  }
}

/**
 * Save a few settings straight away, for screens that have their own Save button (Scan, Calibrate)
 * instead of the Project screen's save bar. Returns an error message, or '' when it worked.
 */
export async function saveChanges(changes: { section: string; key: string; value: unknown }[]): Promise<string> {
  if (!project.folder) return 'No project is open.';
  try {
    const events = await runJob({ job: 'config_save', project: project.folder, changes });
    const finished = events.find((e) => e.type === 'finished');
    if (finished?.status !== 'ok') return failureMessage(events, 'The settings could not be saved.');
    applyInspect(events);
    return '';
  } catch (e) {
    return String(e);
  }
}

/** Ask where to save the settings, then save them there. */
export async function saveSettingsAs(title: string, kindName: string) {
  const current = project.config || project.facts?.config || '';
  const picked = await pickSavePath(title, current, kindName, ['yml', 'yaml']);
  if (picked) await saveSettings(picked);
}
