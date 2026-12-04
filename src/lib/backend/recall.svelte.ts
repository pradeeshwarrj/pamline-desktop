/**
 * Recall step: random recording segments to annotate, the answers, drawing new rounds, and
 * recall and precision. Files are pamline's own (<validation folder>/ground_truth/), so annotating
 * here or with pamline's pam_annotate() gives the same results.
 */
import { invoke, convertFileSrc } from '@tauri-apps/api/core';
import { runJob, failureMessage } from './tauri';
import { validation } from './validation.svelte';
import { firstOpenSegment, joinLabels, nextOpenSegment, stepSegment } from '$lib/recallLogic';

export interface Segment {
  segment_id: number;
  round: number;
  rel?: string;
  grid: string;
  slot_time: string;
  hour: number;
  seg_start: number;
  seg_end: number;
  segment_s: number;
  clip_file: string;
  spec_file: string;
}

export interface RecallAnswer {
  segment_id: number;
  present: string;
  possible: string;
  other: string;
  none_audible: boolean;
  note: string;
  reviewer: string;
  reviewed_at: string;
}

export interface RecallInfo {
  available: boolean;
  n_total: number;
  n_ready: number;
  rounds: number;
  segments: Segment[];
  results: RecallAnswer[];
  /** the detection model's species ("Scientific name_Common name"), for the suggestions while typing */
  labels: string[];
  /** which model they belong to (lang is empty for a custom classifier), and the file they were read from */
  labels_source?: { model: string; lang: string; file: string; n: number };
  gt_dir: string;
  media_dir: string;
  clips_dir: string;
  specs_dir: string;
  annotations_path: string;
  reviewer: string;
  run_id: string;
  run_ready: boolean;
  spec_max_hz?: number;
  settings: { segment_s: number; n_segments: number; hours: number[] | null; audio: string };
}

export interface RecallRow {
  scientific_name: string;
  threshold: number;
  n_present: number;
  tp: number;
  fn: number;
  fp: number;
  tn: number;
  recall: number | null;
  recall_low: number | null;
  recall_high: number | null;
  precision: number | null;
  precision_low: number | null;
  precision_high: number | null;
  f1: number | null;
}

export interface RecallMetrics {
  rows: RecallRow[];
  thresholds: number[];
  n_segments: number;
  n_no_species: number;
  n_other_only: number;
  out_dir: string;
}

export const recall = $state({
  status: 'idle' as 'idle' | 'loading' | 'ready' | 'drawing' | 'failed',
  info: null as RecallInfo | null,
  answers: {} as Record<number, RecallAnswer>,
  /** the segment on screen: an index into info.segments */
  pos: 0,
  message: '',
  drawLabel: '',
  saveError: '',
  metrics: null as RecallMetrics | null,
  metricsStatus: 'idle' as 'idle' | 'loading' | 'failed',
  metricsMessage: ''
});

export const clipUrl = (s: Segment) => convertFileSrc(`${recall.info?.clips_dir}/${s.clip_file}`);
export const specUrl = (s: Segment) => convertFileSrc(`${recall.info?.specs_dir}/${s.spec_file}`);

async function absorbState(info: RecallInfo) {
  recall.info = info;
  recall.answers = Object.fromEntries((info.results ?? []).map((a) => [a.segment_id, {
    ...a,
    present: a.present ?? '', possible: a.possible ?? '', other: a.other ?? '', note: a.note ?? '',
    none_audible: a.none_audible === true, reviewer: a.reviewer ?? ''
  }]));
  if (!validation.reviewer && info.reviewer) validation.reviewer = info.reviewer;
  if (info.available) {
    try {
      await invoke('allow_media_folder', { folder: info.media_dir });
    } catch (e) {
      recall.message = String(e);
    }
  }
  // Start at the first segment without an answer, like pamline's app.
  const first = firstOpenSegment(info.segments, recall.answers);
  recall.pos = first >= 0 ? first : 0;
}

export async function loadRecall(project: string) {
  if (!project) return;
  recall.status = 'loading';
  recall.message = '';
  try {
    const events = await runJob({ job: 'recall_state', project });
    const info = events.find((e) => e.type === 'recall');
    if (info) {
      await absorbState(info as unknown as RecallInfo);
      recall.status = 'ready';
    } else {
      recall.status = 'failed';
      recall.message = failureMessage(events, 'Could not read the recall files.');
    }
  } catch (e) {
    recall.status = 'failed';
    recall.message = String(e);
  }
}

/** Draw a new round of random segments and make their clips and spectrograms. */
export async function drawRecallRound(project: string, n: number) {
  recall.status = 'drawing';
  recall.drawLabel = '';
  recall.message = '';
  try {
    const events = await runJob({ job: 'recall_draw', project, n }, (e) => {
      if (e.type === 'stage') recall.drawLabel = String(e.label ?? '');
    });
    const info = events.find((e) => e.type === 'recall');
    const finished = events.find((e) => e.type === 'finished');
    if (info) {
      await absorbState(info as unknown as RecallInfo);
      recall.metrics = null;
    }
    recall.status = info ? 'ready' : 'failed';
    if (finished?.status !== 'ok') recall.message = failureMessage(events, 'Drawing segments failed.');
  } catch (e) {
    recall.status = 'failed';
    recall.message = String(e);
  }
}

function timestamp(): string {
  const d = new Date();
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

export interface AnswerInput {
  present: string[];
  possible: string[];
  other: string;
  none: boolean;
  note: string;
}

/** Save the answer for a segment (written to disk at once). Throws when it could not be saved. */
export async function saveRecallAnswer(segment: Segment, a: AnswerInput) {
  const answer: RecallAnswer = {
    segment_id: segment.segment_id,
    present: joinLabels(a.present),
    possible: joinLabels(a.possible),
    other: a.other.trim(),
    none_audible: a.none,
    note: a.note,
    reviewer: validation.reviewer,
    reviewed_at: timestamp()
  };
  recall.saveError = '';
  try {
    await invoke('save_recall_annotation', { annotationsPath: recall.info!.annotations_path, answer });
    recall.answers[segment.segment_id] = answer;
    recall.metrics = null; // recall is out of date now
  } catch (e) {
    recall.saveError = String(e);
    throw e;
  }
}

/** Move to the next segment without an answer (wrapping around), or stay. */
export function nextOpen() {
  recall.pos = nextOpenSegment(recall.info?.segments ?? [], recall.pos, recall.answers);
}

/** Previous (-1) or next (+1) segment; it stops at either end. */
export function step(delta: number) {
  recall.pos = stepSegment(recall.info?.segments ?? [], recall.pos, delta);
}

export async function loadRecallMetrics(project: string) {
  recall.metricsStatus = 'loading';
  recall.metricsMessage = '';
  try {
    const events = await runJob({ job: 'recall_report', project });
    const m = events.find((e) => e.type === 'recall_metrics');
    if (m) {
      recall.metrics = {
        rows: (m.metrics as RecallRow[]) ?? [],
        thresholds: (m.thresholds as number[]) ?? [],
        n_segments: Number(m.n_segments ?? 0),
        n_no_species: Number(m.n_no_species ?? 0),
        n_other_only: Number(m.n_other_only ?? 0),
        out_dir: String(m.out_dir ?? '')
      };
      recall.metricsStatus = 'idle';
    } else {
      recall.metricsStatus = 'failed';
      recall.metricsMessage = failureMessage(events, 'Could not compute recall.');
    }
  } catch (e) {
    recall.metricsStatus = 'failed';
    recall.metricsMessage = String(e);
  }
}
