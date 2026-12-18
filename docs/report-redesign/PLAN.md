# Report redesign: plan

Status: proposal. Nothing in the app has been changed yet. See `report-mockup.html` for the design (numbers in it are
illustrative) and `current_report_example.html` for what pamline's report looks like today on its tiny example project.

## What the report is today (pamline 1.3.1, HTML + Excel)

Sections: Overview, Recording Effort, Detection Summary, Species Richness and Diversity, Activity Patterns, Validation
(precision, recall, thresholds), Occupancy Summary. Plain R styling (base-R plots, grey tables, left contents list).

Gaps seen when reading the real output:
- No summary: a reader has to read every table to learn what the survey found.
- Nothing about data quality (files set aside, cleaning, gaps) or how detections became events.
- No methods or reproducibility section (model, thresholds, settings, versions, who reviewed).
- Raw artefacts: a stray "## **Daily effort (hours):**" block, "NA" cells, species as "Sci_Common" in one cell.
- Validation shows "No validation data" even when a reviewer has worked; the calibrated thresholds and probabilities,
  seasons and covariates, are not there.
- Workflow B (soundscape) has its own separate report; Workflow C (training) has none.

## Goals
1. Useful: a reader gets the answer in a minute (summary), can then drill into any number, and can trace it to settings.
2. Honest: every figure says what it rests on (sample size, interval, "dashed = fewer than 10 detections").
3. Good-looking: the app's design (pastels, Inter), dark mode, print to PDF, works offline in one file.

## Proposed sections (in order)
1. Summary: six headline tiles and four auto-written findings (coverage, dominance, species needing care, completeness).
2. Study design and effort: effort heatmap (site x day), site table with habitat and elevation from the deployment sheet.
3. Data quality: files found / passed / set aside, gaps, and a funnel from raw detections to events.
4. Species: one table, bars for events, precision with 95% interval, threshold, status badge.
5. Activity: day curves with night shading, weekly pattern.
6. Richness and diversity: per site, accumulation curve with Chao2, Hill numbers explained in a line.
7. Validation: reviewed, correct, wrong, unsure; common mix-ups; recall check.
8. Calibration: per-species thresholds, method, expected precision, mean calibrated probability.
9. Occupancy: detection history strips, naive occupancy, covariates and seasons used.
10. Methods and reproducibility: model, settings, versions, species list, reviewer, limitations, how to cite.
Workflow B and C get their own variants of 1, 2, 3 and 10 (soundscape indices; training run and evaluation).

## How to build it
- A new report writer in the app's bridge (R), not a change to pamline's package: it reads the files pamline already
  writes (scan, cleaned detections, validation, calibration, occupancy) plus the settings file, builds one
  self-contained HTML file (inline SVG, no internet needed) from a template, and keeps pamline's Excel report, adding
  sheets for the new tables.
- Charts as inline SVG made from the tables (sharp at any size, light and dark, print well).
- "Findings" sentences are generated from rules over the numbers (for example: precision below 80% -> "needs care");
  each rule is a small tested function, so wording can be changed without touching charts.
- The Report screen in the app shows a live preview and a checklist of what each section needs (for example
  "Validation: review some clips first").
- The existing HTML from pamline stays available as "pamline's standard report".

## Phases
1. Foundation (about 2 days): template + styles, summary, study, species, methods; tests on the example project.
2. Quality and validation (about 2 days): data quality funnel, validation, calibration, probabilities.
3. Ecology sections (about 2 days): activity, richness, occupancy; Excel sheets.
4. Workflow B and C variants, preview in the app, PDF via browser print (about 2 days).

## Decisions needed from you
- Keep pamline's report as an option, or replace it?
- Audience: project team only, or also reviewers and funders (more explanation, fewer settings)?
- Which of the ten sections are essential? Which can be left out when there is no data?
- Species names: common name first (as in the mock-up) or scientific first?
- Should PDF be produced by the app (needs a bundled tool) or by "Print" in the browser (works now)?
