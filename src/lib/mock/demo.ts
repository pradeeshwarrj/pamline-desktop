/**
 * DEMO DATA — shown on screen when the interface runs in a plain browser (pnpm dev), and used for the
 * website pictures in site/img.
 *
 * The numbers are made up; the setting is a Western Ghats example (the Anamalai hills, with Malabar Parakeet,
 * Malabar Gray Hornbill and Southern Hill Myna), like pamline's own example project. Every demo screen imports
 * its numbers from here.
 */

/** Sidebar status for each step: finished, or a short progress note. */
export const stageStatus: Record<string, { done?: boolean; note?: string }> = {
  project: { done: true },
  standardize: { done: true },
  scan: { done: true },
  filter: { done: true },
  detect: { note: '65%' },
  process: {},
  validate: { note: '24/120' },
  recall: { note: '12/40' },
  occupancy: {},
  report: {}
};

export const project = {
  name: 'anamalai_example',
  recordings: 6000,
  sizeLabel: '1.3 TB',
  deployments: 89,
  recordingsFolder: 'D:/anamalai_example/standardized',
  pattern: '{site}_{YYYYMMDD}_{HHMMSS}',
  exampleFile: 'G0059_20260405_182425.wav',
  exampleParts: ['site G0059', '5 Apr 2026', '18:24:25'],
  sheetFile: 'deployments.xlsx',
  modelFile: 'BirdNET_V2.4_FP32.tflite',
  cores: 24,
  workerChoices: [2, 4, 8, 12],
  defaultWorkers: 4,
  minConfidence: 0.3
};

export const detect = {
  grid: 'G0059',
  done: 41,
  total: 63,
  minutesLeft: 19,
  minutesElapsed: 35,
  workers: 4,
  detections: 1114,
  minConfidence: 0.3,
  skipped: 1,
  log: [
    { time: '11:42:08', file: 'G0059_20260407_051226.wav', note: '38 detections', kind: 'ok' },
    { time: '11:41:16', file: 'G0059_20260407_041225.wav', note: '21 detections', kind: 'ok' },
    { time: '11:40:31', file: 'G0059_20260407_031224.wav', note: 'skipped · unreadable header', kind: 'warn' },
    { time: '11:39:47', file: 'G0059_20260407_021223.wav', note: '4 detections', kind: 'ok' },
    { time: '11:38:55', file: 'G0059_20260407_011222.wav', note: 'no detections', kind: 'none' }
  ] as { time: string; file: string; note: string; kind: 'ok' | 'warn' | 'none' }[]
};

export const validate = {
  species: 'Malabar Parakeet',
  confidence: 0.87,
  site: 'G0059',
  recorded: '7 Apr 2026, 05:24',
  clip: '12:06 – 12:09',
  clipSeconds: 3,
  checked: 24,
  total: 120,
  correct: 19,
  wrong: 4,
  unsure: 1
};

/** The Recall step with made-up numbers (shown in a plain browser). */
export const recall = {
  site: 'G0059',
  recorded: '9 Apr 2026, 06:12:00',
  segmentSeconds: 60,
  round: 1,
  annotated: 12,
  total: 40,
  withSpecies: 8,
  nothing: 3,
  other: 1,
  heard: [
    { common: 'Malabar Parakeet', scientific: 'Psittacula columboides' },
    { common: 'Southern Hill Myna', scientific: 'Gracula indica' }
  ],
  /** a few of the detection model's species, for the suggestions while typing */
  labels: [
    'Psittacula columboides_Malabar Parakeet', 'Gracula indica_Southern Hill Myna', 'Ocyceros griseus_Malabar Gray Hornbill',
    'Acridotheres tristis_Common Myna', 'Gracula religiosa_Common Hill Myna', 'Halcyon smyrnensis_White-throated Kingfisher',
    'Dicrurus paradiseus_Greater Racket-tailed Drongo', 'Pycnonotus jocosus_Red-whiskered Bulbul',
    'Megalaima viridis_White-cheeked Barbet', 'Gallus sonneratii_Gray Junglefowl', 'Copsychus saularis_Oriental Magpie-Robin',
    'Orthotomus sutorius_Common Tailorbird'
  ],
  results: [
    { species: 'Malabar Parakeet', scientific: 'Psittacula columboides', heard: 9, found: 8, missed: 1, falseAlarms: 3, recall: 0.89, precision: 0.73 },
    { species: 'Southern Hill Myna', scientific: 'Gracula indica', heard: 5, found: 3, missed: 2, falseAlarms: 1, recall: 0.6, precision: 0.75 },
    { species: 'Malabar Gray Hornbill', scientific: 'Ocyceros griseus', heard: 2, found: 2, missed: 0, falseAlarms: 4, recall: 1, precision: 0.33 }
  ],
  recallAll: 0.81,
  precisionAll: 0.69
};

export const report = {
  grid: 'G0059',
  subtitle: 'Grid G0059 · 63 recordings · example run',
  recordings: 63,
  rawDetections: 1712,
  eventsKept: 136,
  precision: 0.83,
  funnel: [
    { label: 'All BirdNET detections', value: 1712 },
    { label: 'Inside deployment dates', value: 1470 },
    { label: 'Confidence 0.5 and above', value: 136 }
  ],
  species: [
    { name: 'Malabar Parakeet', n: 83 },
    { name: 'Malabar Gray Hornbill', n: 31 },
    { name: 'Southern Hill Myna', n: 22 }
  ]
};

/** Process step demo: 1,712 raw detections -> 136 events. */
export const processSummary = {
  available: true,
  out_dir: '',
  updated: '',
  raw: 1712,
  removed: 1576,
  events: 136,
  n_species: 3,
  n_grids: 1,
  steps: [
    { rule: 'invalid confidence or timestamps', n_before: 1712, n_removed: 0 },
    { rule: 'file not in master table', n_before: 1712, n_removed: 0 },
    { rule: 'beyond end of recording', n_before: 1712, n_removed: 0 },
    { rule: 'outside deployment window', n_before: 1712, n_removed: 242 },
    { rule: 'below confidence threshold', n_before: 1470, n_removed: 1334 },
    { rule: 'merged overlapping windows into events (not removed)', n_before: 136, n_removed: 0 }
  ],
  species: [
    { scientific_name: 'Psittacula columboides', common_name: 'Malabar Parakeet', events: 83, max_confidence: 0.97 },
    { scientific_name: 'Ocyceros griseus', common_name: 'Malabar Gray Hornbill', events: 31, max_confidence: 0.91 },
    { scientific_name: 'Gracula indica', common_name: 'Southern Hill Myna', events: 22, max_confidence: 0.94 }
  ]
};

/** Occupancy demo: an illustrative history (not real results). */
const demoSites = ['G0059', 'G0110', 'G0141', 'G0187', 'G0232', 'G0275'];
const demoDates = Array.from({ length: 21 }, (_, i) => `2026-04-${String(4 + i).padStart(2, '0')}`);
const pattern = (seed: number) =>
  demoSites.map((_, s) => demoDates.map((_, d) => ((s * 7 + d * 3 + seed) % 11 === 0 ? '.' : (s + d + seed) % 4 === 0 ? '1' : '0')).join(''));
export const occupancyInfo = {
  available: true,
  dir: '',
  updated: '',
  settings: { run_id: 'run01', config_run_id: 'run01', occasion_length_days: 1, min_effort_hours: 2, min_detections: 10, min_confidence: 0.4, thresholds_file: null },
  summary: [
    { species: 'Psittacula columboides_Malabar Parakeet', threshold_used: 0.4, n_sites: 6, n_occasions: 21, n_sites_detected: 5, naive_occupancy: 0.833 },
    { species: 'Ocyceros griseus_Malabar Gray Hornbill', threshold_used: 0.4, n_sites: 6, n_occasions: 21, n_sites_detected: 3, naive_occupancy: 0.5 },
    { species: 'Gracula indica_Southern Hill Myna', threshold_used: 0.4, n_sites: 6, n_occasions: 21, n_sites_detected: 4, naive_occupancy: 0.667 }
  ],
  histories: [
    { species: 'Psittacula columboides_Malabar Parakeet', sites: demoSites, occasions: demoDates, rows: pattern(1) },
    { species: 'Ocyceros griseus_Malabar Gray Hornbill', sites: demoSites, occasions: demoDates, rows: pattern(2) },
    { species: 'Gracula indica_Southern Hill Myna', sites: demoSites, occasions: demoDates, rows: pattern(3) }
  ]
};
