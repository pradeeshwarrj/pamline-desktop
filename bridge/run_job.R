# ---------------------------------------------------------------------
# pamline Desktop — R bridge: run one job
#
#   Rscript run_job.R <job.json>
#
# job.json (written by the app):
#   {
#     "job": "inspect" | "project_create" | "config_save" | "config_save_as" | "model_info" | "model_download" | "diagnostics" | "example_project" | "std_state" | "std_plan" | "standardize" | "scan" | "scan_results" | "check_deployments" | "calibration_results" | "calibrate" | "calibration_apply" | "activity_state" | "activity_run" | "export_state" | "export_run" | "location_state" | "location_download" | "location_find" | "location_apply" | "filter_info" | "filter" |
#            "detect" | "process" | "process_results" |
#            "validation_state" | "validation_draw" | "validation_metrics" |
#            "recall_state" | "recall_draw" | "recall_report" |
#            "occupancy_build" | "occupancy_results" | "model_input" |
#            "soundscape" | "soundscape_results" | "soundscape_vis" |
#            "report_preview" | "report" |
#            "label_state" | "label_import" | "label_export" | "label_rename" | "label_clips_plan" | "label_clips_run" |
#            "train_state" | "train_setup" | "train_run" | "train_results",
#     "project": "<project folder or config.yml>",
#     "config": "<settings file anywhere; wins over the folder's own>",   (optional)
#     "target": "<new settings file>",     (project_create, config_save_as; project_create defaults to <project>/config/config.yml)
#     "runtime": "<bundled runtime folder>",
#     "models_dir": "<folder for downloaded models>",   (set by the app)
#     "documents_dir": "<the user's Documents folder>", "app_version": "0.1.0",   (set by the app)
#     "birdnet": { "workers": 4, "min_confidence": 0.3 },   (optional overrides)
#     "filter": { "workers": 4 },                            (optional overrides)
#     "std": { "target_format": "flac" },                     (Stage 00 overrides, optional)
#     "force": true                                           (scan: re-read every header)
#     "fix": true                                             (check_deployments: also write <sheet>_fixed.csv)
#     "sample_n": null,                                       (detect: test on N files)
#     "strategy": "stratified" | "random" | "rare",           (validation_draw)
#     "n": 100, "species": ["..."],                           (validation_draw, optional; recall_draw: "n" segments)
#     "with_pool": true,                                      (validation_state: also count events)
#     "response": "detection" | "counts", "standardize": false (model_input)
#     "formats": ["html", "excel"]                            (report)
#     "label": { "clips_dir": "...", "clip_s": 3, ... }          (label_* jobs: folders and settings, see training_helpers.R)
#     "train": { "name": "MyModel", "params": {"epochs": 50}, "use_test": true, ... }   (train_* jobs, see job_train_run)
#     "changes": [{"section": "birdnet", "key": "workers", "value": 8}]  (config_save)
#   }
#
# Progress goes to stdout as "@@PAM {json}" lines (see protocol.R).
# pamline is used exactly as installed; the app only changes settings
# for this run (never the user's config.yml on disk).
# Exit status: 0 = job finished, 1 = job failed, 2 = bad job file.
# ---------------------------------------------------------------------

bridge_dir <- local({
  arg <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  normalizePath(dirname(sub("^--file=", "", arg[1])), winslash = "/")
})
source(file.path(bridge_dir, "protocol.R"))
source(file.path(bridge_dir, "config_edit.R"))
source(file.path(bridge_dir, "model_helpers.R"))
source(file.path(bridge_dir, "eta_helpers.R"))
source(file.path(bridge_dir, "standardize.R"))
source(file.path(bridge_dir, "soundscape_plots.R"))
source(file.path(bridge_dir, "activity_plots.R"))
source(file.path(bridge_dir, "export_helpers.R"))
source(file.path(bridge_dir, "location_helpers.R"))
source(file.path(bridge_dir, "training_helpers.R"))
source(file.path(bridge_dir, "training_log.R"))
source(file.path(bridge_dir, "worker_helpers.R"))
source(file.path(bridge_dir, "model_data_helpers.R"))
`%||%` <- function(a, b) if (is.null(a)) b else a
# no animated progress bars: the app shows progress from the events
options(cli.progress_show_after = Inf, cli.dynamic = FALSE, cli.num_colors = 1)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1 || !file.exists(args[1])) {
  pd_emit("finished", status = "failed", message = "usage: Rscript run_job.R <job.json>")
  quit(status = 2L)
}
job <- jsonlite::fromJSON(args[1], simplifyVector = TRUE)
# settings to save keep their own types (numbers, true/false, lists)
job$changes <- jsonlite::fromJSON(args[1], simplifyVector = FALSE)$changes

fail <- function(message, code = 1L) {
  pd_emit("finished", status = "failed", message = message)
  quit(status = code)
}

# ---- load pamline and the app's adjustments ----------------------------
suppressPackageStartupMessages(library(pamline))
patches <- file.path(bridge_dir, "pamline_patches.R")
if (file.exists(patches)) {
  source(patches)
  pam_desktop_apply_patches()
}

# ---- diagnostics: one readable text file to attach to a bug report ----------
# Versions, system, the settings file and the tail of pamline's logs. It works
# without an open project. Paths (and so a user name) can appear in it; the
# app tells the user to look it over before sending.
pd_diagnostics <- function(job, found) {
  target <- if (length(job$target) == 1 && nzchar(job$target)) pd_norm(job$target) else ""
  if (!nzchar(target)) return(list(error = "No file was chosen."))
  say <- function(...) paste0(...)
  section <- function(x) c("", paste0("== ", x, " =="))
  runtime <- if (length(job$runtime) == 1) job$runtime else ""
  python <- if (.Platform$OS.type == "windows") file.path(runtime, "python.exe") else file.path(runtime, "bin", "python")
  py_versions <- tryCatch({
    code <- tempfile(fileext = ".py")
    writeLines(c("from importlib import metadata as m",
                 "import sys",
                 "print('python', sys.version.split()[0])",
                 "for p in ('birdnet', 'ai-edge-litert', 'onnxruntime', 'tensorflow', 'numpy'):",
                 "    try: print(p, m.version(p))",
                 "    except Exception: print(p, 'not installed')"), code)
    suppressWarnings(system2(python, c("-I", shQuote(code)), stdout = TRUE, stderr = TRUE))
  }, error = function(e) paste("could not run Python:", conditionMessage(e)))
  ffmpeg <- tryCatch(suppressWarnings(system2(Sys.which("ffmpeg"), "-version", stdout = TRUE, stderr = TRUE))[1],
                     error = function(e) "ffmpeg not found")
  ram <- tryCatch(round(pamline:::pam_system_ram_gb(), 1), error = function(e) NA)
  out <- c("pamline Desktop diagnostics",
           say("made ", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")),
           "Look through this file before sending it: it can contain folder paths (and so your user name).",
           section("Versions"),
           say("app: ", job$app_version %||% "unknown"),
           say("pamline: ", as.character(utils::packageVersion("pamline"))),
           say("R: ", R.version.string),
           say("platform: ", R.version$platform),
           py_versions,
           say("ffmpeg: ", ffmpeg),
           section("Computer"),
           say("system: ", paste(Sys.info()[c("sysname", "release", "machine")], collapse = " ")),
           say("cores: ", parallel::detectCores(logical = FALSE), " physical, ", parallel::detectCores(logical = TRUE), " logical"),
           say("memory: ", if (is.na(ram)) "unknown" else paste(ram, "GB")),
           say("time zone: ", Sys.timezone()),
           section("Analysis engine"),
           say("runtime: ", runtime),
           say("downloaded models: ", job$models_dir %||% "unknown"))
  if (is.null(found)) {
    out <- c(out, section("Project"), "No project is open (or no settings file was found).")
  } else {
    old <- setwd(found$root); on.exit(setwd(old), add = TRUE)
    cfg <- tryCatch(pam_config_read(found$config), error = function(e) e)
    out <- c(out, section("Project"), say("settings file: ", found$config), say("project folder: ", found$root))
    if (inherits(cfg, "error")) {
      out <- c(out, say("pamline could not read the settings file: ", conditionMessage(cfg)))
    } else {
      p <- unlist(cfg$paths[setdiff(names(cfg$paths), "project_root")])
      out <- c(out, section("Folders in the settings (exists?)"),
               sprintf("%-20s %s  %s", names(p), ifelse(file.exists(p), "yes", "NO "), p))
    }
    out <- c(out, section("Settings file"), readLines(found$config, warn = FALSE, encoding = "UTF-8"))
    logs <- if (!inherits(cfg, "error") && dir.exists(cfg$paths$logs)) list.files(cfg$paths$logs, pattern = "\\.log$", full.names = TRUE) else character()
    if (length(logs)) {
      logs <- utils::head(logs[order(file.mtime(logs), decreasing = TRUE)], 12)
      for (lg in logs) {
        txt <- tryCatch(readLines(lg, warn = FALSE, encoding = "UTF-8"), error = function(e) character())
        out <- c(out, section(sprintf("Log %s (last %d of %d lines, changed %s)", basename(lg),
                                      min(150, length(txt)), length(txt), format(file.mtime(lg), "%Y-%m-%d %H:%M"))),
                 utils::tail(txt, 150))
      }
    } else out <- c(out, section("Logs"), "No log files yet.")
    # Workflow C: the training runs' own logs, next to each model (they are not in the logs folder)
    root <- if (!inherits(cfg, "error")) (cfg$paths$project_root %||% found$root) else found$root
    for (lg in pd_training_run_logs(root)) {
      txt <- tryCatch(readLines(lg, warn = FALSE, encoding = "UTF-8"), error = function(e) character())
      out <- c(out, section(sprintf("Training log %s (last %d of %d lines, changed %s)", basename(lg),
                                    min(150, length(txt)), length(txt), format(file.mtime(lg), "%Y-%m-%d %H:%M"))),
               utils::tail(txt, 150))
    }
  }
  dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
  con <- file(target, open = "w", encoding = "UTF-8")
  writeLines(enc2utf8(out), con)
  close(con)                      # before reading the size: it is only complete once closed
  list(path = target, bytes = file.size(target))
}

if (identical(job$job, "diagnostics")) {
  made <- tryCatch(pd_diagnostics(job, pd_find_config(job$project, job$config)),
                   error = function(e) list(error = conditionMessage(e)))
  if (!is.null(made$error)) fail(made$error)
  pd_emit("diagnostics_saved", path = made$path, bytes = made$bytes)
  pd_emit("finished", status = "ok")
  quit(status = 0L)
}

# ---- an example project: pamline's own, in the user's Documents folder ------
if (identical(job$job, "example_project")) {
  base <- if (length(job$documents_dir) == 1 && nzchar(job$documents_dir)) job$documents_dir else path.expand("~")
  dir <- file.path(base, "pamline example")
  n <- 1
  while (dir.exists(dir) && length(list.files(dir, all.files = TRUE, no.. = TRUE))) {
    n <- n + 1
    dir <- file.path(base, paste("pamline example", n))
  }
  ex <- tryCatch(pamline::pam_example_project(dir), error = function(e) e)
  if (inherits(ex, "error")) fail(paste("Could not make the example project:", conditionMessage(ex)))
  tryCatch(pd_localize_example(ex$deployments, ex$detections), error = function(e) NULL)  # cosmetic: never fail the job
  pd_emit("example_created", root = ex$root, config = ex$config)
  job$project <- ex$config
  job$config <- NULL
  job$job <- "inspect"
}

# ---- a new project: write the default settings file first -----------------
# project_create makes <folder>/config/config.yml (or the chosen file) from
# pamline's own default settings, then carries on as "inspect" on it.
pd_create_project <- function(job) {
  folder <- if (length(job$project) == 1 && nzchar(job$project)) pd_norm(job$project) else ""
  if (!nzchar(folder)) return(list(error = "No project folder was given."))
  if (!dir.exists(folder) && !dir.create(folder, recursive = TRUE, showWarnings = FALSE)) {
    return(list(error = sprintf("Could not create the folder %s.", folder)))
  }
  target <- if (length(job$target) == 1 && nzchar(job$target)) pd_norm(job$target) else file.path(folder, "config", "config.yml")
  if (!grepl("\\.ya?ml$", target, ignore.case = TRUE)) target <- paste0(target, ".yml")
  if (file.exists(target)) return(list(error = sprintf("A settings file already exists there: %s", target)))
  template <- system.file("extdata", "config_template.yml", package = "pamline")
  if (!nzchar(template)) return(list(error = "pamline's default settings file was not found in the analysis engine."))
  lines <- pd_new_config_lines(readLines(template, warn = FALSE, encoding = "UTF-8"), folder, target,
                                             version = as.character(utils::packageVersion("pamline")),
                                             library = PD_DEFAULT_LIBRARY)
  if (!dir.exists(dirname(target)) && !dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)) {
    return(list(error = sprintf("Could not create the folder %s.", dirname(target))))
  }
  pd_write_lines(lines, target)
  old <- setwd(folder)
  on.exit(setwd(old), add = TRUE)
  problem <- tryCatch({ pam_config_read(target); NULL }, error = function(e) conditionMessage(e))
  if (!is.null(problem)) {
    unlink(target)
    return(list(error = paste("pamline would not accept the default settings:", problem)))
  }
  list(config = target, root = folder)
}

if (identical(job$job, "project_create")) {
  made <- pd_create_project(job)
  if (!is.null(made$error)) fail(made$error)
  pd_emit("project_created", config = made$config, root = made$root)
  job$project <- made$config
  job$config <- NULL
  job$job <- "inspect"        # then report the new project like any other
}

# ---- find the project and read its config -------------------------------
found <- pd_find_config(job$project, job$config)
if (is.null(found)) {
  if (identical(job$job, "inspect")) {
    folder <- if (length(job$project) == 1) pd_norm(job$project) else ""
    pd_emit("no_config", folder = folder, exists = dir.exists(folder),
            missing_file = if (length(job$config) == 1 && nzchar(job$config)) pd_norm(job$config) else NULL,
            suggested = file.path(folder, "config", "config.yml"))
  }
  fail(sprintf("No pamline settings file found in %s (looked for config/config.yml and config.yml).",
               job$project))
}
setwd(found$root)          # pamline resolves relative paths from the project folder
cfg <- tryCatch(pam_config_read(found$config), error = function(e) fail(conditionMessage(e)))

# settings the app changes for this run only
if (length(job$birdnet)) cfg$birdnet <- utils::modifyList(cfg$birdnet, as.list(job$birdnet))
if (length(job$filter)) cfg$filter <- utils::modifyList(cfg$filter, as.list(job$filter))
# the indices listed in the file are the choice (see pd_resolve_indices)
chosen_indices <- tryCatch(yaml::read_yaml(found$config)$soundscape$acoustic_indices, error = function(e) NULL)
if (length(chosen_indices)) {
  template <- system.file("extdata", "config_template.yml", package = "pamline")
  template_indices <- if (nzchar(template)) yaml::read_yaml(template)$soundscape$acoustic_indices else NULL
  cfg$soundscape$acoustic_indices <- pd_resolve_indices(chosen_indices, template_indices)
}
for (unavailable in PD_UNAVAILABLE_INDICES) cfg$soundscape$acoustic_indices[[unavailable]] <- NULL   # also pamline's own defaults
if (is.null(cfg$birdnet$python_env) && nzchar(job$runtime %||% "")) {
  cfg$birdnet$python_env <- job$runtime   # BirdNET runs with the bundled Python
}
# The TFLite models run on LiteRT: the bundled engine has no TensorFlow, which pamline's own default
# ("tflite") needs. A settings file that names an interpreter keeps it; so does a setting of this run.
# (The official BirdNET 3.0 moves to ONNX Runtime once pamline supports it: see pd_default_library_for().)
if (is.null(job$birdnet$library)) {
  file_birdnet <- tryCatch(yaml::read_yaml(found$config)$birdnet, error = function(e) NULL)
  cfg$birdnet$library <- pd_effective_library(file_birdnet$library, cfg$birdnet$model,
                                              as.character(utils::packageVersion("pamline")))
}
if (is.null(cfg$soundscape$python_env) && nzchar(job$runtime %||% "")) {
  cfg$soundscape$python_env <- job$runtime   # so does the maad soundscape engine (scikit-maad is in the runtime)
}

# ---- jobs ----------------------------------------------------------------

# ---- project facts and settings -------------------------------------------

# Settings the Project screen can edit: section, key and kind of value.
EDITABLE <- list(
  list("paths", "audio_raw", "folder"),
  list("paths", "audio_isolated", "folder"),
  list("standardization", "target_format", "choice"),
  list("standardization", "target_hz", "number"),
  list("standardization", "channels", "integer"),
  list("standardization", "min_duration_s", "number"),
  list("standardization", "organize_folders", "choice"),
  list("standardization", "rename_strategy", "choice"),
  list("standardization", "prefix", "text"),
  list("standardization", "isolate_non_audio", "boolean"),
  list("standardization", "isolate_short", "boolean"),
  list("paths", "audio_standardized", "folder"),
  list("paths", "deployment_sheet", "file"),
  list("filenames", "timezone", "text"),
  list("paths", "filtered", "folder"),
  list("filter", "enabled", "boolean"),
  list("filter", "highpass_hz", "number"),
  list("filter", "order", "integer"),
  list("filter", "workers", "integer"),
  list("birdnet", "model", "choice"),            # "custom", "birdnet_v2.4" or "birdnet_v3.0"
  list("birdnet", "model_dir", "folder"),
  list("birdnet", "classifier_name", "text"),
  list("birdnet", "precision", "choice"),         # the stock models: "fp32", "fp16" (or "int8" for v2.4)
  list("birdnet", "lang", "text"),                # the stock models: language of the species names
  list("birdnet", "library", "choice"),           # "litert" (the app's default) or "tflite"; see model_helpers.R
  list("birdnet", "labels_file", "file"),
  list("birdnet", "min_confidence", "number"),
  list("birdnet", "workers", "integer_or_null"),
  list("birdnet", "overlap_s", "number"),
  list("birdnet", "input", "choice"),
  list("birdnet", "run_id", "text"),
  list("processing", "min_confidence", "number"),
  list("processing", "drop_outside_deployment", "boolean"),
  list("processing", "merge_gap_s", "number"),
  list("occupancy", "occasion_length_days", "integer"),
  list("occupancy", "min_effort_hours", "number"),
  list("occupancy", "min_detections", "integer"),
  list("occupancy", "species", "list"),            # "all", "none" or the names of the chosen species
  list("occupancy", "detection", "choice"),        # what counts as a detection: "threshold" or "p_correct"
  list("occupancy", "p_min", "number"),
  list("occupancy", "run_id", "text"),
  list("soundscape", "enabled", "boolean"),
  list("soundscape", "engine", "text"),             # "r" or "maad"
  list("soundscape", "window_mins", "integer_or_null"),
  list("soundscape", "low_stop_hz", "number"),
  list("soundscape", "workers", "integer_or_null"),
  list("soundscape", "batch_size", "integer_or_null"),
  list("soundscape", "day_hours", "list"),   # shown on the Soundscape screen; edited in config.yml
  list("soundscape", "run_id", "text"),
  list("soundscape", "acoustic_indices", "indices"),
  list("validation", "reviewer", "text"),
  list("validation", "show_confidence", "boolean"),
  list("report", "title", "text"),
  list("report", "author", "text"),
  # ---- the rest of pamline's settings (shown under "More settings") ----
  list("report", "formats", "list"),
  list("report", "sections", "list"),
  list("report", "top_n", "integer"),
  list("report", "species", "list"),
  list("report", "clips", "boolean"),
  list("deployments", "has_header", "boolean"),
  list("deployments", "grid_prefix", "text"),
  list("deployments", "date_format", "text"),
  list("deployments", "time_format", "text"),
  list("deployments", "default_recovery_time", "text"),
  list("deployments", "columns", "list"),
  list("birdnet", "top_k", "integer_or_null"),
  list("birdnet", "sigmoid_sensitivity", "number"),
  list("birdnet", "device", "choice"),
  list("birdnet", "use_bandpass", "boolean"),
  list("birdnet", "bandpass_fmin", "number"),
  list("birdnet", "bandpass_fmax", "number"),
  list("birdnet", "py_batch_size", "integer"),
  list("birdnet", "n_producers", "integer"),
  list("processing", "species_thresholds_file", "file"),
  list("processing", "species_whitelist", "list"),
  list("processing", "species_list_file", "file"),
  list("processing", "species_blacklist", "list"),
  list("processing", "date_range", "list"),
  list("processing", "species_season_file", "file"),
  list("processing", "max_overrun_s", "number"),
  list("validation", "bands", "list"),
  list("validation", "source", "choice"),         # which events a round draws from: "auto", "pool" or "species_list"
  list("validation", "n_per_cell", "integer"),
  list("validation", "min_judged_per_cell", "integer"),
  list("validation", "max_ci_width", "number"),
  list("validation", "occasion_unit", "choice"),        # by-day rounds: "day", "recording" or "segment"
  list("validation", "occasion_threshold", "number"),
  list("validation", "occasion_strata", "list"),        # "site", "month", both or none
  list("validation", "n_occasions_per_stratum", "integer"),
  list("validation", "reviewers", "list"),              # several reviewers (optional) and the share everyone reviews
  list("validation", "overlap", "number"),
  list("validation", "consensus", "choice"),            # "all_agree" or "majority"
  list("validation", "rare_max_events", "integer"),
  list("validation", "rare_n", "integer"),
  list("validation", "clip_pad_s", "number"),
  list("validation", "spec_max_hz", "number"),
  list("validation", "spec_px", "list"),
  list("validation", "seed", "integer"),
  list("recall", "segment_s", "number"),
  list("recall", "n_segments", "integer"),
  list("recall", "hours", "list"),
  list("recall", "audio", "choice"),
  list("recall", "spec_px", "list"),
  list("recall", "spec_max_hz", "number"),
  list("recall", "seed", "integer"),
  list("recall", "reviewer", "text"),
  list("export", "license", "text"),          # CC0-1.0, CC-BY-4.0 or CC-BY-NC-4.0; null when not chosen
  list("export", "file_public", "boolean"),
  list("export", "media_url", "text"),
  list("export", "title", "text"),
  list("deployments", "strict_check", "boolean"),   # stop the scan when the deployment sheet has errors
  list("filenames", "pattern", "text"),             # checked by pd_pattern_problem() before it is saved
  list("calibration", "target_precision", "number"),
  list("calibration", "min_judged", "integer"),
  list("calibration", "min_per_class", "integer"),
  list("calibration", "own_max_p", "number"),
  list("calibration", "score_scale", "choice"),
  list("calibration", "engine", "choice"),              # "per_species" or "hierarchical" (one model shared by all species)
  list("calibration", "min_judged_shared", "integer"),
  list("qc", "gap_tolerance_s", "number"),
  list("qc", "header_chunk_size", "integer"),
  list("birdnet", "chunk_size", "integer"),
  list("filter", "chunk_size", "integer"),
  list("filter", "duration_tolerance_s", "number"))

# Each editable setting: the value in config.yml (or pamline's default) and
# whether config.yml sets it itself.
editable_settings <- function(config_path) {
  raw <- tryCatch(yaml::read_yaml(config_path), error = function(e) list())
  tpl <- system.file("extdata", "config_template.yml", package = "pamline")
  defaults <- if (nzchar(tpl)) yaml::read_yaml(tpl) else list()
  lapply(EDITABLE, function(e) {
    in_file <- !is.null(raw[[e[[1]]]]) && e[[2]] %in% names(raw[[e[[1]]]])
    value <- if (in_file) raw[[e[[1]]]][[e[[2]]]] else defaults[[e[[1]]]][[e[[2]]]]
    if (identical(e[[1]], "birdnet") && identical(e[[2]], "library") && !in_file) {   # what a run uses
      value <- pd_default_library_for(raw$birdnet$model, as.character(utils::packageVersion("pamline")))
    }
    if (identical(e[[1]], "validation") && identical(e[[2]], "source") && !in_file) value <- "auto"   # pamline's default
    if (identical(e[[3]], "indices")) value <- I(setdiff(as.character(names(value)), PD_UNAVAILABLE_INDICES))   # the indices switched on
    if (identical(e[[3]], "list") && !is.null(value) && !is.list(value)) value <- I(value)   # one item stays a list in JSON
    list(section = e[[1]], key = e[[2]], kind = e[[3]], value = value, in_file = in_file)
  })
}

job_inspect <- function(cfg) {
  audio_dir <- cfg$paths$audio_standardized
  files <- if (dir.exists(audio_dir)) pam_list_audio(audio_dir) else character()
  bc <- cfg$birdnet
  model_dir <- bc$model_dir
  if (!is.null(model_dir) && !fs::is_absolute_path(model_dir)) {
    model_dir <- file.path(cfg$paths$project_root, model_dir)
  }
  name <- sub("\\.tflite$", "", bc$classifier_name %||% "", ignore.case = TRUE)
  model_file <- if (!is.null(model_dir)) file.path(model_dir, paste0(name, ".tflite")) else NA
  labels_file <- if (!is.null(model_dir)) file.path(model_dir, paste0(name, "_Labels.txt")) else NA
  if (is.character(bc$labels_file) && length(bc$labels_file) == 1 && nzchar(bc$labels_file)) {
    labels_file <- if (fs::is_absolute_path(bc$labels_file)) bc$labels_file else file.path(cfg$paths$project_root, bc$labels_file)
  }
  # The official BirdNET 3.0 is a stock model: the Python package keeps its files in model_dir, in its own layout,
  # so it counts as found when the app's note of a finished download is there (see model_helpers.R).
  stock_v3 <- identical(bc$model, "birdnet_v3.0")
  v3_ready <- stock_v3 && !is.null(model_dir) && pd_v3_project_ready(bc, model_dir)
  v3_labels <- if (stock_v3 && !is.null(model_dir)) pd_v3_labels_path(model_dir, bc$lang %||% "en_us") else NA_character_

  # Size: from the last scan when there is one (no stat call per recording).
  master_path <- file.path(cfg$paths$metadata, "audio_master.csv")
  audio_gb <- NA_real_
  if (length(files)) {
    bytes <- if (file.exists(master_path) && "file_size_b" %in% names(data.table::fread(master_path, nrows = 0L))) {
      sum(data.table::fread(master_path, select = "file_size_b")$file_size_b, na.rm = TRUE)
    } else sum(file.size(files), na.rm = TRUE)
    audio_gb <- round(bytes / 1024^3, 2)
  }

  # How the file name pattern reads a few real files.
  example <- NULL; n_unreadable_names <- NA_integer_
  if (length(files)) {
    sample_files <- utils::head(files, 200)
    parsed <- tryCatch(pamline:::pam_parse_filenames(sample_files, cfg$filenames$pattern, cfg$filenames$timezone),
                       error = function(e) NULL)
    if (!is.null(parsed)) {
      n_unreadable_names <- sum(!parsed$valid_name)
      first <- parsed[1]
      example <- list(file = first$file_name, grid = first$grid,
                      start = if (isTRUE(first$valid_name)) format(first$start_time, "%Y-%m-%d %H:%M:%S") else NA,
                      valid = isTRUE(first$valid_name), sample_size = nrow(parsed))
    }
  }
  sheet <- cfg$paths$deployment_sheet %||% ""
  n_deployments <- if (file.exists(sheet)) {
    tryCatch(nrow(data.table::fread(sheet, header = isTRUE(cfg$deployments$has_header %||% TRUE),
                                    fill = TRUE, colClasses = "character")), error = function(e) NA_integer_)
  } else NA_integer_

  pd_emit("project",
          config = found$config,
          root = found$root,
          audio_folder = audio_dir,
          audio_folder_found = dir.exists(audio_dir),
          n_audio = if (dir.exists(audio_dir)) length(files) else NA_integer_,
          audio_gb = audio_gb,
          filename_example = example,
          n_unreadable_names = n_unreadable_names,
          scanned = file.exists(master_path),
          scan_stale = pd_scan_stale(pd_scan_first_path(master_path), audio_dir),
          deployment_sheet = sheet,
          deployment_sheet_found = file.exists(sheet),
          n_deployments = n_deployments,
          model = bc$model %||% "custom",
          model_file = if (stock_v3) model_dir else model_file,
          model_found = v3_ready || (!stock_v3 && isTRUE(file.exists(model_file))),
          labels_found = v3_ready || (!stock_v3 && isTRUE(file.exists(labels_file))),
          n_labels = if (stock_v3) {
            if (!v3_ready) NA_integer_
            else if (file.exists(v3_labels)) length(readLines(v3_labels, warn = FALSE)) else PD_V3_N_CLASSES
          } else if (isTRUE(file.exists(labels_file))) length(readLines(labels_file, warn = FALSE)) else NA_integer_,
          run_id = bc$run_id,
          min_confidence = bc$min_confidence,
          workers = bc$workers,
          cores_physical = parallel::detectCores(logical = FALSE),
          cores_logical = parallel::detectCores(logical = TRUE),
          detections_folder = cfg$paths$detections,
          processing = processing_settings(cfg),
          settings = editable_settings(found$config))
  list(status = "ok")
}

# Save edited settings into config.yml, keeping its comments and layout.
# The new file is checked with pamline's own config reader before it
# replaces the old one, and the old one is kept as a dated backup.
# Check a new version of a settings file with pamline, back up the old one, write.
#   path       the settings file to write
#   new_lines  its new content
#   changes    the settings that changed (to read back and compare)
#   crlf       keep Windows line endings
# Returns list(ok = TRUE, backup = path-or-"") or list(ok = FALSE, message = why).
commit_config <- function(path, new_lines, changes, crlf) {
  check <- file.path(dirname(path), paste0(".", basename(path), ".app-check.yml"))
  pd_write_lines(new_lines, check, crlf)
  on.exit(unlink(check), add = TRUE)
  problem <- tryCatch({ pam_config_read(check); NULL }, error = function(e) conditionMessage(e))
  if (!is.null(problem)) {
    return(list(ok = FALSE, message = paste("Not saved: pamline would not accept these settings.", problem)))
  }
  saved <- yaml::read_yaml(check)
  for (ch in changes) {
    got <- saved[[ch$section]][[ch$key]]
    want <- ch$value
    if (identical(ch$key, "acoustic_indices")) { got <- sort(names(got)); want <- sort(unlist(want)) }
    if (is.list(want)) want <- unlist(want)
    if (!identical(unlist(got) %||% NULL, want %||% NULL) && !isTRUE(all.equal(unlist(got), want))) {
      return(list(ok = FALSE, message = sprintf("Not saved: %s: %s would not be read back correctly.", ch$section, ch$key)))
    }
  }
  backup <- ""
  if (file.exists(path)) {
    backup_dir <- file.path(dirname(path), "backups")
    dir.create(backup_dir, showWarnings = FALSE)
    backup <- file.path(backup_dir, sprintf("%s.%s.bak", basename(path), format(Sys.time(), "%Y%m%d-%H%M%S")))
    if (!file.copy(path, backup)) return(list(ok = FALSE, message = "Not saved: could not make a backup copy."))
  }
  pd_write_lines(new_lines, path, crlf)
  list(ok = TRUE, backup = backup)
}

# Are all these changes to settings the app may edit?
check_allowed_changes <- function(changes) {
  allowed <- vapply(EDITABLE, function(e) paste(e[[1]], e[[2]], sep = "."), "")
  for (ch in changes) {
    if (!paste(ch$section, ch$key, sep = ".") %in% c(allowed, "paths.project_root")) {
      return(paste("This setting cannot be changed here:", ch$section, ch$key))
    }
    if (identical(ch$section, "filenames") && identical(ch$key, "pattern")) {
      problem <- pd_pattern_problem(ch$value)
      if (!is.null(problem)) return(problem)
    }
  }
  NULL
}

# Content of the current settings file, with its line ending style.
read_config_lines <- function(path) {
  bytes <- readBin(path, "raw", file.size(path))
  list(lines = readLines(path, warn = FALSE, encoding = "UTF-8"),
       crlf = length(bytes) > 1 && any(bytes[-1] == as.raw(10) & bytes[-length(bytes)] == as.raw(13)))
}

job_config_save <- function(cfg) {
  changes <- job$changes
  if (!length(changes)) return(list(status = "ok", message = "Nothing to save."))
  bad <- check_allowed_changes(changes)
  if (!is.null(bad)) return(list(status = "failed", message = bad))
  path <- found$config
  # The file pins project_root to a folder that is not there (the project was moved): point it at the
  # folder the project is in now, so the relative folders in the file (metadata/..., data/...) follow it.
  pinned <- tryCatch(yaml::read_yaml(path)$paths$project_root, error = function(e) NULL)
  if (pd_is_absolute(pinned) && !dir.exists(pd_norm(pinned)) && dir.exists(found$root) &&
      !any(vapply(changes, function(ch) identical(ch$key, "project_root"), NA))) {
    changes <- c(changes, list(list(section = "paths", key = "project_root", value = found$root)))
  }
  cur <- read_config_lines(path)
  done <- commit_config(path, pd_yaml_apply(cur$lines, changes), changes, cur$crlf)
  if (!done$ok) return(list(status = "failed", message = done$message))
  pd_emit("config_saved", n = length(changes), backup = done$backup)

  # read the saved file and report the project again
  cfg <- pam_config_read(path)
  job_inspect(cfg)
}

# Save the settings (with any unsaved changes) to a different file, wherever the
# user wants, and carry on with that file from now on. The folders in the new
# file keep pointing at the same project: if the file will not sit in the
# project's config/ folder, project_root is written into it.
job_config_save_as <- function(cfg) {
  target <- if (length(job$target) == 1 && nzchar(job$target)) pd_norm(job$target) else ""
  if (!nzchar(target)) return(list(status = "failed", message = "No file was chosen."))
  if (!grepl("\\.ya?ml$", target, ignore.case = TRUE)) target <- paste0(target, ".yml")
  if (identical(tolower(target), tolower(pd_norm(found$config)))) return(job_config_save(cfg))
  changes <- job$changes
  bad <- check_allowed_changes(changes)
  if (!is.null(bad)) return(list(status = "failed", message = bad))
  if (!dir.exists(dirname(target)) && !dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)) {
    return(list(status = "failed", message = sprintf("Could not create the folder %s.", dirname(target))))
  }
  cur <- read_config_lines(found$config)
  new_lines <- pd_yaml_apply(cur$lines, changes)
  if (!identical(tolower(pd_derive_root(target)), tolower(pd_norm(found$root)))) {
    new_lines <- pd_yaml_set(new_lines, "paths", "project_root", pd_norm(found$root))
  }
  done <- commit_config(target, new_lines, changes, cur$crlf)
  if (!done$ok) return(list(status = "failed", message = done$message))
  found <<- list(config = target, root = pd_config_root(target))
  pd_emit("config_saved", n = length(changes), backup = done$backup, config = target)
  job_inspect(pam_config_read(target))
}

# ---- BirdNET's own (global) model --------------------------------------------
# Downloaded once into the app's models folder (shared by all projects) by
# download_model.py, which runs in the bundled Python. pamline then loads it
# like a custom classifier: model_dir / classifier_name / labels_file in the
# project's settings point at it.
BIRDNET_MODEL_NAME <- "audio-model"

global_model_dir <- function(variant = "birdnet-v2.4") {
  base <- if (length(job$models_dir) == 1 && nzchar(job$models_dir)) job$models_dir
          else file.path(tools::R_user_dir("pamline", which = "data"), "models")
  pd_norm(file.path(base, variant))
}

# The official BirdNET 3.0 (pamline 1.3.0: birdnet: model: "birdnet_v3.0"). It is a stock model of
# the Python `birdnet` package, which downloads it into the folder given as model_dir, in its own
# layout; this folder is the app's, shared by all projects. A project then says
#   model: "birdnet_v3.0", model_dir: <this folder>, precision: fp32 | fp16, lang: <language>
# Its classes and scores are not those of v2.4. (The old BirdNET+ V3.0 preview, which ran as a
# custom classifier, is deprecated in pamline 1.3.0 and no longer offered here.)
BIRDNET_V3_DIR <- "birdnet-3.0"

v3_model_table <- function() {
  have <- pd_v3_downloads(global_model_dir(BIRDNET_V3_DIR))
  lapply(seq_len(nrow(PD_V3_PRECISIONS)), function(i) {
    p <- PD_V3_PRECISIONS$precision[i]
    list(precision = p, size_mb = pd_v3_size_mb(p, "onnx"), languages = I(have$lang[have$precision == p]))
  })
}

job_model_info <- function(cfg) {
  dir <- global_model_dir()
  meta_file <- file.path(dir, "model.json")
  model_file <- file.path(dir, paste0(BIRDNET_MODEL_NAME, ".tflite"))
  meta <- if (file.exists(meta_file) && file.exists(model_file)) {
    tryCatch(jsonlite::fromJSON(meta_file), error = function(e) NULL)
  } else NULL
  languages <- if (!is.null(meta) && dir.exists(file.path(dir, "labels"))) {
    sort(sub("\\.txt$", "", list.files(file.path(dir, "labels"), pattern = "\\.txt$")))
  } else character()
  pd_emit("model_info",
          dir = dir, downloaded = !is.null(meta) && length(languages) > 0,
          name = BIRDNET_MODEL_NAME, model_file = model_file,
          labels_dir = file.path(dir, "labels"), languages = I(languages),
          n_species = meta$n_species %||% NA_integer_, version = meta$version %||% "2.4",
          size_mb = if (file.exists(model_file)) round(file.size(model_file) / 1024^2, 1) else NA_real_,
          license = meta$license %||% "CC BY-NC-SA 4.0 (non-commercial use; research and education count)",
          v3_dir = global_model_dir(BIRDNET_V3_DIR), v3_n_classes = PD_V3_N_CLASSES,
          v3_languages = I(PD_V3_LANGUAGES),
          v3_models = tryCatch(v3_model_table(), error = function(e) list()))
  list(status = "ok")
}

# The official BirdNET 3.0. The model file (350 MB) comes from zenodo.org, which gives about 0.3 MB/s
# per connection, and the Python package fetches it over one connection, without resuming and without
# progress: a cancelled or dropped download started again from zero. So bridge/fetch_v3_model.py fetches
# it (several connections, resuming, byte progress, SHA-256) and puts it exactly where the package looks.
# pamline's own script (what pam_birdnet_download("birdnet_v3.0") runs; the app runs it itself because
# pam_birdnet_download() looks for pamline's own Python environment, not the bundled one) then finds the
# model ready, fetches the small species lists and loads the model once. The species names are written
# last, so the screens that suggest species can use them.
job_model_download_v3 <- function(cfg) {
  precision <- job$precision %||% "fp32"
  lang <- job$lang %||% "en_us"
  problem <- pd_v3_problem(precision, lang)
  if (!is.null(problem)) return(list(status = "failed", message = problem))
  if (utils::packageVersion("pamline") < "1.3.0") {
    return(list(status = "failed", message = "BirdNET 3.0 needs pamline 1.3.0 or later in the analysis engine."))
  }
  dir <- global_model_dir(BIRDNET_V3_DIR)
  runtime <- if (length(job$runtime) == 1 && nzchar(job$runtime)) job$runtime else Sys.getenv("CONDA_PREFIX")
  python <- if (.Platform$OS.type == "windows") file.path(runtime, "python.exe") else file.path(runtime, "bin", "python")
  if (!file.exists(python)) return(list(status = "failed", message = paste("The bundled Python was not found:", python)))
  script <- tryCatch(pamline:::pam_birdnet_py_script(), error = function(e) "")
  if (!nzchar(script) || !file.exists(script)) {
    return(list(status = "failed", message = "pamline's BirdNET script (pam_birdnet_predict.py) was not found in the analysis engine."))
  }
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  # the interpreter decides which file: ONNX Runtime (the app's default for 3.0) or LiteRT
  # (the project's own `library:` line; cfg$birdnet$library is the 2.4 default when the project still uses 2.4)
  file_library <- tryCatch(yaml::read_yaml(found$config)$birdnet$library, error = function(e) NULL)
  library <- pd_v3_download_library(job$library %||% file_library)

  # 1. the model file, with progress
  failure <- NULL
  relay <- function(line, proc) {
    cat(line, "\n", sep = "")                      # progress lines already use the app's protocol
    flush(stdout())
    if (grepl('"type": "download_failed"', line, fixed = TRUE)) {
      failure <<- tryCatch(jsonlite::fromJSON(sub("^@@PAM ", "", line))$message, error = function(e) line)
    }
  }
  pd_emit("download", phase = "download", done = 0, total = round(pd_v3_size_mb(precision, library) * 1024^2))
  fetched <- tryCatch(
    processx::run(python, pd_v3_fetch_args(file.path(bridge_dir, "fetch_v3_model.py"), precision, dir, library = library),
                  error_on_status = FALSE, stderr_to_stdout = TRUE, stdout_line_callback = relay,
                  echo_cmd = FALSE, cleanup_tree = TRUE),
    error = function(e) list(status = 1L, error = conditionMessage(e)))
  # status 3: this birdnet cannot be asked for the file; the package then downloads it itself, below
  if (!identical(fetched$status, 0L) && !identical(fetched$status, 3L)) {
    return(list(status = "failed", message = failure %||% fetched$error %||% "BirdNET 3.0 could not be downloaded."))
  }

  # 2. the package: species lists, and a first load of the model
  pd_emit("download", phase = "verify")
  res <- tryCatch(
    processx::run(python, pd_v3_download_args(script, precision, lang, dir, library = library),
                  error_on_status = FALSE, stderr_to_stdout = TRUE, echo_cmd = FALSE, cleanup_tree = TRUE),
    error = function(e) list(status = 1L, stdout = conditionMessage(e)))
  out <- strsplit(res$stdout %||% "", "\n", fixed = TRUE)[[1]]
  model_path <- pd_v3_model_path(out)
  if (!identical(res$status, 0L) || is.na(model_path)) {
    tail_out <- utils::tail(out[nzchar(out)], 6)
    return(list(status = "failed", message = paste(c("BirdNET 3.0 could not be set up.", tail_out), collapse = "\n")))
  }

  n_species <- NA_integer_
  labels <- pd_v3_labels_path(dir, lang)
  res <- tryCatch(
    processx::run(python, c(file.path(bridge_dir, "write_v3_labels.py"), "--app-data", dir,
                            "--precision", precision, "--lang", lang, "--library", library, "--out", labels),
                  error_on_status = FALSE, timeout = 600, cleanup_tree = TRUE),
    error = function(e) NULL)
  if (!is.null(res) && identical(res$status, 0L) && file.exists(labels)) {
    n_species <- length(readLines(labels, warn = FALSE))
  }
  pd_v3_write_note(dir, precision, lang, model_path, n_species)
  pd_emit("download", phase = "done")
  job_model_info(cfg)
}

job_model_download <- function(cfg) {
  if (identical(job$model, "birdnet_v3.0")) return(job_model_download_v3(cfg))
  dir <- global_model_dir()
  runtime <- if (length(job$runtime) == 1 && nzchar(job$runtime)) job$runtime else Sys.getenv("CONDA_PREFIX")
  python <- if (.Platform$OS.type == "windows") file.path(runtime, "python.exe") else file.path(runtime, "bin", "python")
  if (!file.exists(python)) return(list(status = "failed", message = paste("The bundled Python was not found:", python)))
  problem <- NULL
  relay <- function(line, proc) {
    cat(line, "\n", sep = "")                      # progress lines already use the app's protocol
    flush(stdout())
    if (grepl('"type": "download_failed"', line, fixed = TRUE)) {
      problem <<- tryCatch(jsonlite::fromJSON(sub("^@@PAM ", "", line))$message, error = function(e) line)
    }
  }
  args <- c("-u", file.path(bridge_dir, "download_model.py"), "--dest", dir)
  res <- tryCatch(
    processx::run(python, args, error_on_status = FALSE, stderr_to_stdout = TRUE,
                  stdout_line_callback = relay, echo_cmd = FALSE),
    error = function(e) list(status = 1L, error = conditionMessage(e)))
  if (!identical(res$status, 0L)) {
    return(list(status = "failed", message = problem %||% res$error %||% "The model could not be downloaded."))
  }
  job_model_info(cfg)
}

# The cleaning rules from config.yml, for display.
processing_settings <- function(cfg) {
  pc <- cfg$processing
  list(min_confidence = pc$min_confidence,
       drop_outside_deployment = isTRUE(pc$drop_outside_deployment %||% TRUE),
       merge_gap_s = pc$merge_gap_s %||% 0,
       max_overrun_s = pc$max_overrun_s %||% 3,
       thresholds_file = pc$species_thresholds_file,
       season_file = pc$species_season_file,
       n_whitelist = length(unlist(pc$species_whitelist)),
       species_list_file = pc$species_list_file, n_species_list = location_list_count(cfg),
       n_blacklist = length(unlist(pc$species_blacklist)),
       date_range = unlist(pc$date_range))
}

processed_dir <- function(cfg) file.path(cfg$paths$detections, cfg$birdnet$run_id, "processed")

# Read the files pamline's Stage 4 wrote and send a summary to the app.
emit_processed <- function(cfg) {
  out_dir <- processed_dir(cfg)
  steps_path <- file.path(out_dir, "processing_steps.csv")
  clean_path <- file.path(out_dir, "detections_clean.csv")
  if (!file.exists(steps_path) || !file.exists(clean_path)) {
    pd_emit("processed", available = FALSE, out_dir = out_dir)
    return(invisible(FALSE))
  }
  steps <- data.table::fread(steps_path)
  clean <- data.table::fread(clean_path)
  cols <- intersect(c("scientific_name", "common_name", "confidence", "grid"), names(clean))
  clean <- clean[, ..cols]
  species <- if (nrow(clean)) {
    clean[, .(events = .N, max_confidence = round(max(confidence), 3)),
          by = .(scientific_name, common_name)][order(-events)]
  } else data.table::data.table()
  merge_step <- grepl("^merged", steps$rule)
  pd_emit("processed",
          available = TRUE,
          out_dir = out_dir,
          updated = format(file.mtime(clean_path), "%Y-%m-%d %H:%M"),
          raw = if (nrow(steps)) steps$n_before[1] else 0L,
          removed = sum(steps$n_removed[!merge_step]),
          events = nrow(clean),
          n_species = nrow(species),
          n_grids = if ("grid" %in% names(clean)) data.table::uniqueN(clean$grid) else NA_integer_,
          steps = steps,
          species = utils::head(species, 15))
  invisible(TRUE)
}

job_process <- function(cfg) {
  pd_emit("stage", stage = "process", label = "Cleaning detections")
  res <- with_log_events(pam_run_stage("04_process", pam_process_detections, cfg))
  if (res$status != "ok") {
    return(list(status = "failed", message = "Cleaning the detections failed; see the log."))
  }
  emit_processed(cfg)
  list(status = "ok", minutes = round(as.numeric(res$duration), 2), warnings = res$warnings)
}

job_process_results <- function(cfg) {
  emit_processed(cfg)
  list(status = "ok")
}

# ---- occupancy (pamline Stages 6 and 7) -------------------------------------
# pamline's occupancy step reads the run named in occupancy$run_id. The app
# uses that run when it has cleaned detections, otherwise the run that was
# detected and cleaned in the app (birdnet$run_id). The screen shows which.

occupancy_run_id <- function(cfg) {
  clean_exists <- function(run) {
    !is.null(run) && file.exists(file.path(cfg$paths$detections, run, "processed", "detections_clean.csv"))
  }
  occ <- cfg$occupancy$run_id
  if (clean_exists(occ)) occ else cfg$birdnet$run_id
}

occupancy_dir <- function(cfg) file.path(cfg$paths$occupancy, occupancy_run_id(cfg))

occupancy_settings <- function(cfg) {
  oc <- cfg$occupancy
  list(run_id = occupancy_run_id(cfg), config_run_id = oc$run_id,
       occasion_length_days = oc$occasion_length_days %||% 1,
       min_effort_hours = oc$min_effort_hours %||% 2,
       min_detections = oc$min_detections %||% 10,
       min_confidence = cfg$processing$min_confidence %||% 0.5,
       thresholds_file = cfg$processing$species_thresholds_file,
       species = I(as.character(unlist(oc$species %||% "all"))),
       detection = oc$detection %||% "threshold", p_min = oc$p_min %||% 0.5)
}

# The species of the cleaned detections, most detected first, for the species list of the Occupancy screen.
occupancy_species <- function(cfg) {
  f <- file.path(cfg$paths$detections, occupancy_run_id(cfg), "processed", "detections_clean.csv")
  if (!file.exists(f)) return(list())
  dt <- data.table::fread(f, select = intersect(c("scientific_name", "common_name"), names(data.table::fread(f, nrows = 0L))))
  if (!nrow(dt) || !"scientific_name" %in% names(dt)) return(list())
  if (!"common_name" %in% names(dt)) dt[, common_name := scientific_name]
  dt[, .(events = .N, common_name = common_name[1]), by = scientific_name][order(-events, scientific_name)]
}

# Send the detection histories and summary pamline wrote.
emit_occupancy <- function(cfg) {
  dir <- occupancy_dir(cfg)
  summary_path <- file.path(dir, "occupancy_summary.csv")
  base <- list(dir = dir, settings = occupancy_settings(cfg), species = occupancy_species(cfg))
  if (!file.exists(summary_path)) {
    do.call(pd_emit, c(list("occupancy", available = FALSE), base))
    return(invisible(FALSE))
  }
  summary <- data.table::fread(summary_path)
  histories <- lapply(summary$species, function(sp) {
    path <- file.path(dir, paste0("detection_history_", gsub(" ", "_", sp), ".csv"))
    if (!file.exists(path)) return(NULL)
    h <- data.table::fread(path, header = TRUE, colClasses = list(character = "site_id"))
    occ_cols <- setdiff(names(h), "site_id")
    list(species = sp, sites = h$site_id, occasions = occ_cols,
         # one string per site: "1", "0" or "." (not surveyed) for each occasion
         rows = vapply(seq_len(nrow(h)), function(i) {
           v <- unlist(h[i, ..occ_cols], use.names = FALSE)
           paste(ifelse(is.na(v), ".", ifelse(v > 0, "1", "0")), collapse = "")
         }, character(1)))
  })
  histories <- Filter(Negate(is.null), histories)
  site_cov <- file.path(dir, "site_covariates.csv")
  do.call(pd_emit, c(list("occupancy", available = TRUE,
                          updated = format(file.mtime(summary_path), "%Y-%m-%d %H:%M"),
                          summary = summary, histories = histories,
                          site_covariates = if (file.exists(site_cov)) names(data.table::fread(site_cov, header = TRUE, nrows = 1)) else list()),
                     base))
  invisible(TRUE)
}

# The choices of the Occupancy screen (species, what counts as a detection): saved in config.yml, so the histories,
# the counts and the report made later use the same ones. Returns the settings read again, or a failed result.
occupancy_choices <- function(cfg) {
  want <- job$occupancy
  if (!length(want)) return(list(status = "ok", cfg = cfg))
  species <- as.character(unlist(want$species))
  if (!length(species)) return(list(status = "failed", message = "Choose at least one species, or choose All or None."))
  changes <- list(list(section = "occupancy", key = "species",
                       value = if (length(species) == 1 && tolower(species) %in% c("all", "none")) tolower(species) else as.list(species)))
  if (length(want$detection)) changes <- c(changes, list(list(section = "occupancy", key = "detection", value = want$detection)))
  if (length(want$p_min)) changes <- c(changes, list(list(section = "occupancy", key = "p_min", value = as.numeric(want$p_min))))
  job$changes <<- changes
  saved <- job_config_save(cfg)
  if (!identical(saved$status, "ok")) return(saved)
  list(status = "ok", cfg = pam_config_read(found$config))
}

job_occupancy_build <- function(cfg) {
  chosen <- occupancy_choices(cfg)
  if (!identical(chosen$status, "ok")) return(chosen)
  cfg <- chosen$cfg
  run <- occupancy_run_id(cfg)
  pd_emit("stage", stage = "occupancy", label = "Building detection histories", run_id = run)
  res <- with_log_events(pam_run_stage("06_occupancy", pam_build_occupancy, cfg, run_id = run, force = TRUE))
  if (res$status != "ok") return(list(status = "failed", message = "Building the histories failed; see the log."))
  if (is.null(res$result)) {
    emit_occupancy(cfg)
    return(list(status = "failed",
                message = "No species had enough detections. Lower occupancy: min_detections in config.yml, or check the cleaned detections."))
  }
  emit_occupancy(cfg)
  list(status = "ok")
}

# Tables for occupancy models that allow false positives (pam_export_occupancy_fp): detections a reviewer confirmed,
# detections nobody checked, and surveyed occasions without any.
job_occupancy_fp <- function(cfg) {
  chosen <- occupancy_choices(cfg)
  if (!identical(chosen$status, "ok")) return(chosen)
  cfg <- chosen$cfg
  run <- occupancy_run_id(cfg)
  out <- file.path(cfg$paths$outputs, "occupancy_fp")
  pd_emit("stage", stage = "occupancy_fp", label = "Writing the false-positive tables", run_id = run)
  res <- with_log_events(pam_run_stage("09_occupancy_fp", pamline::pam_export_occupancy_fp, cfg, run_id = run, out_dir = out))
  if (res$status != "ok") return(list(status = "failed", message = "Writing the tables failed; see the log."))
  x <- res$result
  pd_emit("occupancy_fp", dir = out, summary = x$summary, n_verdicts = nrow(x$verdicts),
          fp_type = as.integer(x$type), files = basename(x$files))
  list(status = "ok")
}

job_occupancy_results <- function(cfg) {
  emit_occupancy(cfg)
  list(status = "ok")
}

# Model input for unmarked / spOccupancy / ubms (pamline prepares, it does not fit).
job_model_input <- function(cfg) {
  run <- occupancy_run_id(cfg)
  binary <- !identical(job$response, "counts")
  standardize <- isTRUE(job$standardize)
  out_dir <- file.path(occupancy_dir(cfg), if (binary) "model_input_detection" else "model_input_counts")
  # optional: a table of site covariates (pam_add_site_covariates) and seasons for multi-season models (pam_define_seasons)
  cov_file <- if (length(job$covariates_file) == 1 && nzchar(job$covariates_file)) job$covariates_file else NULL
  covs <- NULL
  if (!is.null(cov_file)) {
    covs <- tryCatch(pd_read_covariates(cov_file), error = function(e) e)
    if (inherits(covs, "error")) return(list(status = "failed", message = conditionMessage(covs)))
  }
  seasons_by <- tryCatch(pd_seasons_by(job$seasons_by), error = function(e) e)
  if (inherits(seasons_by, "error")) return(list(status = "failed", message = conditionMessage(seasons_by)))
  # optional: covariates that change between seasons but not between sites (a `season` column and one per covariate)
  season_file <- if (length(job$season_covariates_file) == 1 && nzchar(job$season_covariates_file)) job$season_covariates_file else NULL
  season_covs <- NULL
  if (!is.null(season_file)) {
    if (identical(seasons_by, "none")) return(list(status = "failed", message = "Season covariates need seasons: choose to group the occasions by year or by month."))
    season_covs <- tryCatch(pd_read_covariates(season_file, key = "season", what = "season covariates"), error = function(e) e)
    if (inherits(season_covs, "error")) return(list(status = "failed", message = conditionMessage(season_covs)))
  }
  pd_emit("stage", stage = "model_input", label = "Preparing model input", run_id = run)
  res <- with_log_events(pam_run_stage("07_model_input", function(cfg) {
    histories <- pam_count_histories(cfg, run_id = run)
    if (!is.null(covs)) histories <- pamline::pam_add_site_covariates(histories, covs, replace = TRUE)
    seasons <- if (identical(seasons_by, "none")) NULL else pamline::pam_define_seasons(histories, by = seasons_by)
    x <- pam_model_input(histories, binary = binary, standardize = standardize, seasons = seasons,
                         season_covariates = season_covs, dir = out_dir)
    list(x = x, seasons = seasons, checks = pam_check_model_input(x, error = FALSE))
  }, cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Preparing the model input failed; see the log."))
  x <- res$result$x
  d <- if (!is.null(x$y_array)) dim(x$y_array) else dim(x$y)   # with seasons the layout is site, season, occasion
  pd_emit("model_input", dir = out_dir, binary = binary, standardize = standardize,
          dims = d, layout = attr(x, "layout"),
          n_sites = length(x$site_ids),
          site_covariates = names(x$siteCovs), obs_covariates = names(x$obsCovs),
          covariates_file = cov_file, seasons_by = seasons_by, seasons = pd_season_rows(res$result$seasons),
          season_covariates_file = season_file, season_covariates = names(x$yearlySiteCovs),
          checks = res$result$checks,
          files = basename(list.files(out_dir, pattern = "\\.csv$")))
  list(status = "ok")
}

# ---- soundscape indices (pamline Stage 2b) -----------------------------------
# Acoustic indices (ACI, ADI, AEve, Bio, M, NDSI) per window of the
# standardized audio, summarised by hour, day/night and site. Needs the scan.

soundscape_dir <- function(cfg) pamline:::pam_soundscape_out_dir(cfg)

# Send the diel summary pamline wrote (one row per site and Day/Night).
emit_soundscape <- function(cfg) {
  dir <- soundscape_dir(cfg)
  diel_path <- file.path(dir, "soundscape_diel_summary.csv")
  run_id <- cfg$run_id %||% cfg$soundscape$run_id %||% "run01"   # pamline writes its report under this name
  report <- file.path(dir, "reports", paste0("Soundscape_Report_", run_id, ".html"))
  sc <- cfg$soundscape
  settings <- list(engine = sc$engine %||% "r", window_mins = sc$window_mins, low_stop_hz = sc$low_stop_hz,
                   day_hours = unlist(sc$day_hours), indices = names(sc$acoustic_indices))
  # a stopped or running run has results so far (raw) but no summaries yet
  raw_path <- file.path(dir, "soundscape_raw.csv")
  done_path <- file.path(dir, "done.txt")
  n_files <- if (file.exists(done_path)) length(readLines(done_path, warn = FALSE)) else 0L
  has_raw <- file.exists(raw_path) && file.size(raw_path) > 0
  if (!file.exists(diel_path)) {
    pd_emit("soundscape", available = FALSE, dir = dir, settings = settings, has_raw = has_raw, n_files = n_files)
    return(invisible(FALSE))
  }
  diel <- data.table::fread(diel_path, colClasses = list(character = "grid"))
  keep <- c("grid", "diel_phase", grep("_mean$", names(diel), value = TRUE))
  diel <- diel[, ..keep]
  num <- setdiff(names(diel), c("grid", "diel_phase"))
  for (cn in num) diel[[cn]] <- signif(diel[[cn]], 4)
  pd_emit("soundscape", available = TRUE, dir = dir, settings = settings, has_raw = has_raw, n_files = n_files,
          updated = format(file.mtime(diel_path), "%Y-%m-%d %H:%M"),
          n_sites = data.table::uniqueN(diel$grid), diel = diel,
          plots_dir = if (dir.exists(file.path(dir, "plots"))) file.path(dir, "plots") else NULL,
          plots = list.files(file.path(dir, "plots"), pattern = "[.]png$"),
          report = if (file.exists(report)) report else NULL,
          files = list.files(dir, pattern = "\\.csv$"))
  invisible(TRUE)
}

job_soundscape <- function(cfg) {
  if (!isTRUE(cfg$soundscape$enabled %||% TRUE)) {
    return(list(status = "failed", message = "Soundscape indices are turned off in config.yml (soundscape: enabled: false)."))
  }
  if (!requireNamespace("soundecology", quietly = TRUE)) {
    return(list(status = "failed", message = "The R package soundecology is missing from the analysis engine, so the indices cannot be computed."))
  }
  engine <- cfg$soundscape$engine %||% "r"
  if (identical(engine, "maad")) {
    # pamline's own message points to pam_birdnet_setup(), which the app does not use
    chk <- tryCatch(pamline:::pam_soundscape_py_check(pamline:::pam_soundscape_python(cfg)), error = function(e) list(ok = FALSE, message = conditionMessage(e)))
    if (!isTRUE(chk$ok)) {
      detail <- strsplit(chk$message %||% "", "\n", fixed = TRUE)[[1]]
      detail <- utils::tail(detail[nzchar(trimws(detail))], 1)   # the last line is the cause, the rest is a traceback
      return(list(status = "failed", message = paste(c(
        "The maad engine cannot start: scikit-maad was not found in the analysis engine.",
        "Switch the soundscape engine back to R on the Project screen, or reinstall pamline Desktop.",
        detail[nzchar(trimws(detail))]), collapse = "\n")))
    }
    pd_emit("log", level = "INFO", stage = "app", text = paste("Soundscape engine: maad", chk$versions))
  }
  if (!file.exists(file.path(cfg$paths$metadata, "audio_master.csv"))) {
    pd_emit("stage", stage = "scan", label = "Scanning recordings")
    scan <- with_log_events(pam_run_stage("01_scan", pam_scan_audio, cfg))
    if (scan$status != "ok") return(list(status = "failed", message = "Scanning the recordings failed; see the log."))
  }
  # results made with other settings (indices, window, filter) must not be mixed with new ones
  sc <- cfg$soundscape
  settings_line <- as.character(jsonlite::toJSON(
    list(indices = sc$acoustic_indices, window_mins = sc$window_mins, low_stop_hz = sc$low_stop_hz,
         sub_window_sec = sc$sub_window_sec), auto_unbox = TRUE, null = "null"))
  indices_on <- names(sc$acoustic_indices) %||% c("ACI", "ADI", "AEve", "Bio", "M", "NDSI")
  moved <- pd_archive_stale_soundscape(soundscape_dir(cfg), settings_line, indices_on)
  if (!is.null(moved)) {
    pd_emit("log", level = "WARN", stage = "app",
            text = paste("The settings changed since the earlier results, so they were moved to", moved,
                         "and the indices are computed again."))
  }
  # pamline lists the files it finished in done.txt, one batch (50 files) at a time;
  # counting them gives progress and lets a stopped run continue where it stopped.
  done_path <- file.path(soundscape_dir(cfg), "done.txt")
  count_done <- function() if (file.exists(done_path)) length(readLines(done_path, warn = FALSE)) else 0L
  start_done <- count_done()
  # progress counts every finished file, also those done in an earlier run (cumulative = TRUE)
  pd_state$total_offset <- start_done
  if (!length(sc$acoustic_indices)) {
    return(list(status = "failed", message = "No index is chosen to compute. Choose at least one on the Project step."))
  }
  pd_emit("stage", stage = "soundscape", label = "Computing soundscape indices",
          run_dir = soundscape_dir(cfg), already_done = start_done, cumulative = TRUE)
  pd_state$total <- NULL
  batch_size <- max(1L, as.integer(sc$batch_size %||% 50L))   # the size pamline uses (see pamline_patches.R)
  listed <- start_done   # lines of done.txt already shown in the activity list
  on_batch <- function(p) {
    lines <- if (file.exists(done_path)) readLines(done_path, warn = FALSE) else character()
    fresh <- if (length(lines) > listed) lines[(listed + 1):length(lines)] else character()
    listed <<- max(listed, length(lines))
    rows <- if (length(fresh)) data.frame(rel = fresh, ok = TRUE, stringsAsFactors = FALSE) else NULL
    done <- max(0L, length(lines) - start_done)
    attempted <- min(p$batch * batch_size, pd_state$total %||% Inf)
    # a file that failed is logged by pamline but never written to done.txt
    pd_emit("files", batch = p$batch, batches = p$batches, done = start_done + done,
            failed = max(0L, attempted - done), detections = 0L, rows = rows)
  }
  res <- with_log_events(pam_run_stage("02b_soundscape", pam_soundscape_run, cfg, test_n = job$sample_n),
                         on_batch = on_batch)
  if (res$status != "ok") return(list(status = "failed", message = "Computing the indices failed; see the log."))
  pd_state$total_offset <- NULL
  emit_soundscape(cfg)
  list(status = "ok", minutes = round(as.numeric(res$duration), 2), warnings = res$warnings)
}

# The plots and the report. The 24-hour plots are pamline's own; the day/night
# comparison is drawn as box plots of every analysed window (see soundscape_plots.R)
# instead of pamline's bars. The report gets the same box plots. If the box plots
# cannot be made, pamline's own bar plots are used so the step still works.
sc_make_vis <- function(cfg, made, dir, master_path) {
  plots_dir <- file.path(dir, "plots")
  boxes <- tryCatch({
    win <- sc_window_phase(made$raw, data.table::fread(master_path, fill = TRUE), cfg)
    dir.create(plots_dir, recursive = TRUE, showWarnings = FALSE)
    sc_phase_boxplots(win, out_dir = plots_dir)
  }, error = function(e) e)
  if (inherits(boxes, "error") || !length(boxes)) {
    why <- if (inherits(boxes, "error")) conditionMessage(boxes) else "no index had values"
    pam_log("WARN", paste("Box plots were not made (", why, "); using pamline's bar plots instead."), stage = "02c_soundscape_vis")
    return(pam_soundscape_run_vis(cfg, sc_results = made))
  }
  hourly <- pam_soundscape_plot_diel(made$hourly, out_dir = plots_dir, cfg = cfg)
  vis <- list(hourly_plots = hourly, diel_plots = boxes)
  pam_soundscape_report(cfg, sc_results = made, vis_results = vis)
  vis
}

# Stage 2c: diel plots and the HTML report, from the summaries already written.
job_soundscape_vis <- function(cfg) {
  dir <- soundscape_dir(cfg)
  raw_path <- file.path(dir, "soundscape_raw.csv")
  master_path <- file.path(cfg$paths$metadata, "audio_master.csv")
  if (!file.exists(raw_path) || file.size(raw_path) == 0) {
    return(list(status = "failed", message = sprintf(
      "No indices have been computed for the run \"%s\" yet. Compute them on the Soundscape step first.", basename(dir))))
  }
  if (!file.exists(master_path)) {
    return(list(status = "failed", message = "The recordings have not been scanned yet. Scan them on the Scan step first."))
  }
  pd_emit("stage", stage = "soundscape_vis", label = "Making plots and report")
  # pamline writes its summaries only when a whole run finishes. Making them from the results so far
  # lets a stopped run be plotted, and picks up changed day hours without re-analysing any audio.
  made <- tryCatch({
    raw <- data.table::fread(raw_path, fill = TRUE)
    sm <- pamline::pam_soundscape_summarise(raw, data.table::fread(master_path, fill = TRUE), cfg)
    data.table::fwrite(sm$hourly, file.path(dir, "soundscape_hourly.csv"))
    data.table::fwrite(sm$diel, file.path(dir, "soundscape_diel_summary.csv"))
    data.table::fwrite(sm$site_covariates, file.path(dir, "soundscape_site_covariates.csv"))
    c(sm, list(raw = raw))
  }, error = function(e) e)
  if (inherits(made, "error")) {
    return(list(status = "failed", message = paste("Could not summarise the results so far:", conditionMessage(made))))
  }
  res <- with_log_events(pam_run_stage("02c_soundscape_vis",
                                       function(cfg) sc_make_vis(cfg, made, dir, master_path), cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Making the plots failed; see the log."))
  emit_soundscape(cfg)
  list(status = "ok")
}

job_soundscape_results <- function(cfg) {
  emit_soundscape(cfg)
  list(status = "ok")
}

# ---- report (pamline Stage 8) ------------------------------------------------
# pamline's report covers the run that was detected, cleaned and validated in
# the app (birdnet$run_id). Sections without data are left out by pamline.

report_files <- function(cfg, run) {
  dir <- cfg$paths$reports
  files <- c(html = paste0("report_", run, ".html"), excel = paste0("report_", run, ".xlsx"))
  lapply(names(files), function(k) {
    path <- file.path(dir, files[[k]])
    list(format = k, path = path, exists = file.exists(path),
         updated = if (file.exists(path)) format(file.mtime(path), "%Y-%m-%d %H:%M") else NULL,
         size_kb = if (file.exists(path)) round(file.size(path) / 1024) else NULL)
  })
}

# The table of calibrated probabilities (Calibrate step, "A probability for each detection"), when it has been written.
calibrated_file <- function(cfg) file.path(validation_dir(cfg), "detections_calibrated.csv")
calibrated_info <- function(cfg) {
  f <- calibrated_file(cfg)
  list(exists = file.exists(f), file = f,
       updated = if (file.exists(f)) format(file.mtime(f), "%Y-%m-%d %H:%M") else NULL,
       size_kb = if (file.exists(f)) round(file.size(f) / 1024) else NULL)
}

# Adds the calibrated probabilities, summarised by species, to the report files that were just written: a section at the
# end of the HTML report and a sheet in the Excel workbook. pamline's own report has no place for them, so the files are
# completed afterwards. Returns what was added and what could not be.
report_add_probabilities <- function(cfg, files) {
  f <- calibrated_file(cfg)
  if (!file.exists(f)) return(list(added = character(), skipped = "no calibrated probabilities yet"))
  dt <- tryCatch(data.table::fread(f, select = intersect(c("scientific_name", "common_name", "p_correct"), names(data.table::fread(f, nrows = 0)))), error = function(e) NULL)
  tbl <- pd_probability_by_species(dt)
  if (!nrow(tbl)) return(list(added = character(), skipped = "the calibrated table is empty"))
  added <- character(); skipped <- character()
  for (fl in files) {
    ok <- tryCatch({
      if (identical(fl$format, "html")) {
        lines <- readLines(fl$path, warn = FALSE, encoding = "UTF-8")
        writeLines(pd_html_add_section(lines, pd_probability_html(tbl)), fl$path, useBytes = FALSE)
        TRUE
      } else if (identical(fl$format, "excel")) {
        if (!requireNamespace("openxlsx", quietly = TRUE)) stop("openxlsx is not installed")
        wb <- openxlsx::loadWorkbook(fl$path)
        sheet <- "Calibrated probabilities"
        if (sheet %in% names(wb)) openxlsx::removeWorksheet(wb, sheet)
        openxlsx::addWorksheet(wb, sheet)
        out <- tbl; names(out) <- c("Species", "Common name", "Detections", "With a probability", "Mean probability", "Lowest", "Highest")
        openxlsx::writeData(wb, sheet, out)
        openxlsx::saveWorkbook(wb, fl$path, overwrite = TRUE)
        TRUE
      } else FALSE
    }, error = function(e) { skipped <<- c(skipped, paste0(fl$format, ": ", conditionMessage(e))); FALSE })
    if (isTRUE(ok)) added <- c(added, fl$format)
  }
  list(added = added, skipped = skipped, n_species = nrow(tbl))
}

# The species the report can be limited to, most detected first.
report_species <- function(d) {
  x <- d$species_counts
  if (is.null(x) || !NROW(x)) return(list())
  x <- data.table::as.data.table(x)
  parts <- strsplit(as.character(x$species), "_", fixed = TRUE)
  lapply(seq_len(nrow(x)), function(i) list(scientific_name = parts[[i]][1], common_name = utils::tail(parts[[i]], 1), events = x$events[i]))
}

# Headline numbers and which report sections have data.
job_report_preview <- function(cfg) {
  run <- cfg$birdnet$run_id
  d <- tryCatch(suppressMessages(pamline:::pam_report_data(cfg, run)), error = function(e) NULL)
  has <- function(x) !is.null(x) && NROW(x) > 0
  n <- function(x) if (has(x)) NROW(x) else 0L
  eff <- d$effort
  hours <- if (has(eff)) {
    col <- intersect(c("effort_hours", "hours"), names(eff))
    if (length(col)) round(sum(eff[[col[1]]], na.rm = TRUE)) else NA
  } else NA
  sites <- if (has(eff)) {
    col <- intersect(c("site_id", "grid"), names(eff))
    if (length(col)) data.table::uniqueN(eff[[col[1]]]) else NA
  } else NA
  # each section of pamline's report: "" when it has data, otherwise what is missing
  plan <- if (is.null(d)) NULL else pamline:::pam_report_plan(d)
  ids <- pamline:::pam_report_sections()
  sections <- stats::setNames(lapply(ids, function(id) {
    if (is.null(plan)) "nothing to report yet" else if (id %in% plan$show) "" else as.character(plan$missing[[id]])
  }), ids)
  pd_emit("report_preview",
          run_id = run,
          title = cfg$report$title %||% "PAM Workflow Report",
          author = cfg$report$author %||% "",
          formats = unlist(cfg$report$formats),
          reports_dir = cfg$paths$reports,
          pandoc = isTRUE(tryCatch(rmarkdown::pandoc_available("2.0"), error = function(e) FALSE)),
          numbers = list(effort_hours = hours, sites = sites,
                         events = n(d$detections), species = n(d$species_counts)),
          sections = sections, chosen = I(as.character(unlist(cfg$report$sections %||% names(sections)))),
          top_n = cfg$report$top_n %||% 12, clips = isTRUE(cfg$report$clips %||% TRUE),
          species = I(as.character(unlist(cfg$report$species %||% "all"))), species_list = report_species(d),
          top_species = if (has(d$species_counts)) utils::head(d$species_counts, 10) else list(),
          calibrated = calibrated_info(cfg),
          files = report_files(cfg, run))
  list(status = "ok")
}

job_report <- function(cfg) {
  run <- cfg$birdnet$run_id
  # PDF is not offered by the app (pamline's PDF needs LaTeX, which is not bundled)
  formats <- intersect(unlist(job$formats) %||% c("html", "excel"), c("html", "excel"))
  if (!length(formats)) return(list(status = "failed", message = "Choose at least one format."))
  args <- list(run_id = run, formats = formats, force = TRUE)
  opt <- job$report   # the choices of the screen; without them, config.yml
  if (length(opt$sections)) args$sections <- as.character(unlist(opt$sections))
  if (length(opt$top_n)) args$top_n <- as.integer(opt$top_n)
  if (length(opt$species)) args$species <- as.character(unlist(opt$species))
  if (length(opt$clips)) args$clips <- isTRUE(opt$clips)
  pd_emit("stage", stage = "report", label = "Writing the report", formats = formats)
  res <- with_log_events(do.call(pam_run_stage, c(list("08_report", pam_report, cfg), args)))
  if (res$status != "ok") return(list(status = "failed", message = "Writing the report failed; see the log."))
  files <- report_files(cfg, run)
  written <- normalizePath(as.character(unlist(res$result)), winslash = "/", mustWork = FALSE)
  made <- vapply(files, function(f) f$format %in% formats && isTRUE(f$exists) &&
                   normalizePath(f$path, winslash = "/", mustWork = FALSE) %in% written, logical(1))
  extra <- if (isTRUE(job$probabilities) && any(made)) report_add_probabilities(cfg, files[made]) else NULL
  pd_emit("report_done", files = files, probabilities = extra,
          made = vapply(files[made], `[[`, "", "format"),
          missing = setdiff(formats, vapply(files[made], `[[`, "", "format")),
          warnings = res$warnings)
  list(status = if (any(made)) "ok" else "failed",
       message = if (any(made)) "" else "No report file was written; see the log.")
}

# ---- validation (pamline Stage 5) ------------------------------------------
# Files live in <detections>/<run_id>/validation/, exactly as pamline's own
# validation app uses them, so the app and RStudio can be used in turn.

validation_dir <- function(cfg) file.path(cfg$paths$detections, cfg$birdnet$run_id, "validation")

# Species BirdNET can name (the model's labels), for the "what is it?" and "what do you hear?" lists.
# pamline gives no labels file for the stock BirdNET v2.4 model (its labels file is NA: the package keeps
# them in the model folder), so then the labels file of the model folder is used, as for the species list
# (location_labels_file(): <model_dir>/labels/<lang>.txt, a labels_file setting, or <classifier>_Labels.txt).
model_labels_info <- function(cfg) {
  tried <- list(tryCatch(pamline:::pam_detect_settings(cfg)$labels_file, error = function(e) NULL),
                tryCatch(location_labels_file(cfg), error = function(e) NULL))
  for (f in tried) {
    lines <- loc_label_lines(f)
    if (length(lines)) return(list(labels = lines, file = as.character(f)))
  }
  list(labels = character(), file = "")
}
model_labels <- function(cfg) model_labels_info(cfg)$labels

# Where the names come from, for the note under the species boxes.
model_labels_source <- function(cfg, info) {
  bc <- cfg$birdnet
  stock <- bc$model %in% c("birdnet_v2.4", "birdnet_v3.0")
  list(model = if (identical(bc$model, "birdnet_v3.0")) "BirdNET 3.0"
               else if (stock) "BirdNET v2.4" else as.character(bc$classifier_name %||% "your classifier"),
       lang = if (stock) as.character(bc$lang %||% "en_us") else "",
       file = info$file, n = length(info$labels))
}

# Everything the review screen needs: the samples ready to review, in the
# same blind (shuffled) order as pamline's Shiny app, plus earlier answers.
#
# A review shared by several reviewers (pam_validation_assign) has one verdict file per person: the job names
# who is reviewing (`review_as`) and gets that person's clips only, or asks for the clips the reviewers disagree
# on (`settle`). Without a known name no clips are sent and the screen asks who is reviewing.
emit_validation_state <- function(cfg, with_pool = FALSE) {
  vdir <- validation_dir(cfg)
  team <- validation_team(cfg, as.character(job$review_as %||% "")[1], isTRUE(job$settle))
  samples_path <- file.path(vdir, "validation_samples.csv")
  results_path <- file.path(vdir, "validation_results.csv")
  clip_dir <- file.path(vdir, "clips"); spec_dir <- file.path(vdir, "spectrograms")

  pool <- NULL
  if (with_pool) {
    pool_dt <- tryCatch(pam_validation_pool(cfg), error = function(e) NULL)
    if (!is.null(pool_dt) && nrow(pool_dt)) {
      sp <- pool_dt[, .N, by = .(scientific_name, common_name)][order(-N)]
      pool <- list(n_events = nrow(pool_dt), species = sp)
    } else pool <- list(n_events = 0L, species = list())
  }

  vc <- cfg$validation
  common <- list(val_dir = vdir, clips_dir = clip_dir, specs_dir = spec_dir,
                 results_path = team$results_path %||% results_path, team = team$info,
                 n_occasions_per_stratum = vc$n_occasions_per_stratum %||% 10,
                 occasion_threshold = vc$occasion_threshold %||% 0.5, occasion_unit = vc$occasion_unit %||% "day",
                 show_confidence = isTRUE(vc$show_confidence),
                 reviewer = vc$reviewer %||% "",
                 bands = unlist(vc$bands), n_per_cell = vc$n_per_cell,
                 spec_max_hz = vc$spec_max_hz %||% 12000,
                 rare_max_events = vc$rare_max_events, rare_n = vc$rare_n,
                 pool = pool)

  if (!file.exists(samples_path)) {
    do.call(pd_emit, c(list("validation", available = FALSE, n_samples = 0L, n_ready = 0L,
                            samples = list(), results = list(), labels = model_labels(cfg)), common))
    return(invisible(NULL))
  }
  samples <- data.table::fread(samples_path, colClasses = list(character = c(
    "recording_date", "detection_datetime", "band", "clip_file", "spec_file")))
  ready <- file.exists(file.path(clip_dir, samples$clip_file)) &
    file.exists(file.path(spec_dir, samples$spec_file))
  if (!is.null(team)) ready <- ready & samples$sample_id %in% team$sample_ids
  shown <- samples[ready]
  order_ids <- if (nrow(shown)) shown$sample_id[withr::with_seed(1, sample.int(nrow(shown)))] else integer()
  shown <- shown[match(order_ids, shown$sample_id)]
  keep <- intersect(c("sample_id", "round", "strategy", "species", "scientific_name", "common_name",
                      "confidence", "band", "grid", "recorder", "detection_datetime", "filename",
                      "clip_file", "spec_file", "clip_dur_s", "event_offset_s", "event_end_offset_s"),
                    names(shown))
  results <- if (!is.null(team)) team$results else if (file.exists(results_path)) {
    r <- data.table::fread(results_path, colClasses = list(
      character = c("verdict", "true_species", "note", "reviewer", "reviewed_at")))
    unique(r, by = "sample_id", fromLast = TRUE)
  } else data.table::data.table()

  do.call(pd_emit, c(list("validation", available = TRUE,
                          n_samples = nrow(samples), n_ready = nrow(shown),
                          rounds = if (nrow(samples)) max(samples$round) else 0L,
                          samples = shown[, ..keep], results = results,
                          labels = unique(c(model_labels(cfg), samples$species))), common))
}

# Who shares the review and how far each person is, with the clips, verdicts and file of the chosen reviewer
# (or of the clips to settle). NULL when one person reviews everything.
validation_team <- function(cfg, reviewer = "", settle = FALSE) {
  p <- pamline:::pam_review_paths(cfg, cfg$birdnet$run_id)
  who <- pamline:::pam_read_assignments(p)
  if (is.null(who) || !nrow(who)) return(NULL)
  people <- unique(who$reviewer)
  agree <- pamline::pam_reviewer_agreement(cfg)
  votes <- pamline:::pam_team_verdicts(p, who)
  rule <- cfg$validation$consensus %||% "all_agree"
  open <- pamline:::pam_combine_verdicts(votes, rule)
  open <- open$sample_id[open$verdict == "disagreement"]
  settled <- pamline:::pam_read_verdicts(p$adjudicated)
  one_each <- function(x) if (is.null(x)) data.table::data.table() else unique(x, by = "sample_id", fromLast = TRUE)
  known <- reviewer %in% people
  settle <- settle && length(open) > 0
  info <- list(reviewers = agree$progress, overlap = cfg$validation$overlap %||% 0.1,
               n_shared = data.table::uniqueN(who$sample_id[who$shared]),
               n_open = length(setdiff(open, settled$sample_id)), n_disagreed = length(open),
               consensus = rule, current = if (known) reviewer else "", settle = settle,
               opinions = if (settle) votes[sample_id %in% open, .(sample_id, reviewer, verdict, true_species, note)] else list(),
               packs_dir = if (length(list.files(p$packs, pattern = "[.]zip$"))) p$packs else NULL)
  if (settle) return(list(info = info, sample_ids = open, results_path = p$adjudicated, results = one_each(settled)))
  if (!known) return(list(info = info, sample_ids = integer(), results_path = p$results, results = data.table::data.table()))
  file <- pamline:::pam_reviewer_file(p, reviewer)
  list(info = info, sample_ids = who$sample_id[who$reviewer == reviewer], results_path = file,
       results = one_each(pamline:::pam_read_verdicts(file)))
}

job_validation_state <- function(cfg) {
  emit_validation_state(cfg, with_pool = isTRUE(job$with_pool))
  list(status = "ok")
}

# Draw a new round of events, then make their clips and spectrograms.
# The choices of the "Choose events" card as arguments of pam_validation_draw() / pam_validation_preview().
validation_round_args <- function() {
  args <- list(strategy = job$strategy %||% "stratified")
  for (k in c("n", "n_per_cell", "n_occasions")) if (length(job[[k]])) args[[k]] <- as.integer(job[[k]])
  if (length(job$species)) args$species <- as.character(unlist(job$species))
  args
}

# How many events the round would draw, before anything is drawn or written.
job_validation_preview <- function(cfg) {
  pv <- tryCatch(suppressMessages(do.call(pamline::pam_validation_preview, c(list(cfg), validation_round_args()))),
                 error = function(e) e)
  if (inherits(pv, "error")) return(list(status = "failed", message = conditionMessage(pv)))
  cells <- pv$cells
  by_species <- cells[, .(common_name = if ("common_name" %in% names(cells)) common_name[1] else scientific_name[1],
                          n_pool = sum(n_pool), n_drawn = sum(n_drawn), n_new = sum(n_new)), by = scientific_name]
  data.table::setorder(by_species, -n_new, scientific_name)
  pd_emit("validation_preview", n_new = pv$n_new, n_species = pv$n_species, n_drawn = pv$n_drawn, n_waiting = pv$n_waiting,
          n_total = pv$n_total, n_left = pv$n_left, source = pv$source, species = by_species,
          occasions = if (is.null(pv$occasions)) list() else pv$occasions)
  list(status = "ok")
}

# Share the review among several people: the names and the overlap are kept in config.yml, so later rounds are shared too.
job_validation_share <- function(cfg) {
  people <- unique(trimws(as.character(unlist(job$reviewers))))
  people <- people[nzchar(people)]
  overlap <- suppressWarnings(as.numeric(job$overlap %||% 0.1))
  if (length(people) < 2) return(list(status = "failed", message = "Give the names of at least two reviewers."))
  if (length(overlap) != 1 || is.na(overlap) || overlap < 0 || overlap > 1) {
    return(list(status = "failed", message = "The share everyone reviews must be from 0 to 100 percent."))
  }
  res <- with_log_events(pam_run_stage("05_validation", function(cfg) {
    pamline::pam_validation_assign(cfg, reviewers = people, overlap = overlap, reassign = TRUE)
  }, cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Sharing the clips failed; see the log."))
  job$changes <<- list(list(section = "validation", key = "reviewers", value = as.list(people)),
                       list(section = "validation", key = "overlap", value = overlap))
  saved <- job_config_save(cfg)
  if (!identical(saved$status, "ok")) return(saved)
  emit_validation_state(pam_config_read(found$config))
  list(status = "ok")
}

# One zip per reviewer (clips, pictures and the offline page review.html) to review on another computer.
job_validation_packs <- function(cfg) {
  pd_emit("stage", stage = "packs", label = "Making review packs")
  who <- as.character(unlist(job$reviewers))
  res <- with_log_events(pam_run_stage("05_packs", function(cfg) {
    pamline::pam_reviewer_pack(cfg, reviewers = if (length(who)) who else NULL)
  }, cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Making the review packs failed; see the log."))
  packs <- res$result
  if (is.null(packs) || !nrow(packs)) return(list(status = "failed", message = "Every clip is already reviewed, so there is nothing to pack."))
  pd_emit("validation_packs", dir = dirname(packs$file[1]), packs = packs)
  list(status = "ok")
}

# Verdict files that came back from other computers.
job_validation_import <- function(cfg) {
  files <- as.character(unlist(job$files))
  if (!length(files)) return(list(status = "failed", message = "No file was chosen."))
  got <- tryCatch(with_log_events(pamline::pam_reviewer_import(cfg, files)), error = function(e) e)
  if (inherits(got, "error")) return(list(status = "failed", message = conditionMessage(got)))
  pd_emit("validation_imported", reviewers = got)
  emit_validation_state(cfg)
  list(status = "ok")
}

job_validation_draw <- function(cfg) {
  pd_emit("stage", stage = "draw", label = "Choosing events")
  args <- validation_round_args()
  drawn <- with_log_events(pam_run_stage("05_validation", function(cfg) do.call(pam_validation_draw, c(list(cfg), args)), cfg))
  if (drawn$status != "ok") return(list(status = "failed", message = "Choosing events failed; see the log."))
  n_new <- if (is.null(drawn$result)) 0L else nrow(drawn$result)
  pd_emit("drawn", n = n_new)

  pd_emit("stage", stage = "export", label = "Making clips and spectrograms", n = n_new)
  exported <- with_log_events(pam_run_stage("05_export", pam_validation_export, cfg))
  if (exported$status != "ok") return(list(status = "failed", message = "Making clips failed; see the log."))
  emit_validation_state(cfg)
  list(status = "ok", n_new = n_new, n_failed = exported$result$n_failed %||% 0L)
}

# Precision by species from the answers so far (pamline's validation report).
job_validation_metrics <- function(cfg) {
  res <- with_log_events(pam_run_stage("05_report", pam_validation_report, cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Could not compute precision; see the log."))
  m <- res$result
  cells <- m$cells
  # clips the reviewers disagree on have no verdict yet, so they are not counted as checked
  counts <- cells[, .(n_reviewed = sum(n_correct) + sum(n_incorrect) + sum(n_unsure), n_correct = sum(n_correct),
                      n_incorrect = sum(n_incorrect), n_unsure = sum(n_unsure)), by = scientific_name]
  # pamline's weighted estimate (each clip counts by its chance of being drawn), with what is still missing
  sp <- m$support$species
  data.table::setnames(sp, "precision_est", "precision")
  sp <- merge(sp, counts, by = "scientific_name", all.x = TRUE)
  by_species <- sp[n_reviewed > 0]
  data.table::setorder(by_species, -n_reviewed)
  support <- sp[status != "enough"]
  data.table::setorder(support, -n_extra, -n_waiting, scientific_name)
  pd_emit("metrics", species = by_species, cells = cells, support = support, n_enough = sum(sp$status == "enough"),
          agreement = if (is.null(m$agreement)) NULL else m$agreement[c("overall", "pairs")],
          thresholds = m$thresholds[scientific_name == "ALL"],
          confusion = utils::head(m$confusion, 20), out_dir = validation_dir(cfg))
  list(status = "ok")
}

# ---- recall check (pamline Stage 5b) -----------------------------------------
# Random segments of the recordings, drawn whatever BirdNET found, are annotated by a person
# (what is really there), then the detections are compared with that truth. The files are
# pamline's own (<paths$validation>/ground_truth/recall_segments.csv and recall_annotations.csv),
# so the app and pam_annotate() / pam_recall_report() in RStudio can be used in turn.

recall_dir <- function(cfg) file.path(cfg$paths$validation, "ground_truth")

# Everything the Recall screen needs: the segments that are ready, in the same fixed shuffled
# order as pamline's annotation app, and the earlier answers.
emit_recall_state <- function(cfg) {
  gt <- recall_dir(cfg)
  seg_path <- file.path(gt, "recall_segments.csv")
  ann_path <- file.path(gt, "recall_annotations.csv")
  clip_dir <- file.path(gt, "clips"); spec_dir <- file.path(gt, "spectrograms")
  rc <- cfg$recall
  run <- cfg$birdnet$run_id
  lab <- model_labels_info(cfg)
  common <- list(gt_dir = gt, media_dir = cfg$paths$validation, clips_dir = clip_dir, specs_dir = spec_dir,
                 labels = I(lab$labels), labels_source = model_labels_source(cfg, lab),
                 annotations_path = ann_path, reviewer = rc$reviewer %||% "",
                 run_id = run, run_ready = file.exists(file.path(cfg$paths$detections, run, "file_results.csv")),
                 spec_max_hz = rc$spec_max_hz %||% 12000,
                 settings = list(segment_s = rc$segment_s %||% 60, n_segments = rc$n_segments %||% 40,
                                 hours = I(as.numeric(unlist(rc$hours))), audio = rc$audio %||% "standardized"))

  if (!file.exists(seg_path)) {
    do.call(pd_emit, c(list("recall", available = FALSE, n_total = 0L, n_ready = 0L, rounds = 0L,
                            segments = list(), results = list()), common))
    return(invisible(NULL))
  }
  seg <- data.table::fread(seg_path, colClasses = list(character = c(
    "seg_key", "rel", "slot_time", "clip_file", "spec_file", "grid")))
  ready <- file.exists(file.path(clip_dir, seg$clip_file)) & file.exists(file.path(spec_dir, seg$spec_file))
  shown <- seg[ready]
  if (nrow(shown)) shown <- shown[match(shown$segment_id[withr::with_seed(1, sample.int(nrow(shown)))], shown$segment_id)]
  keep <- intersect(c("segment_id", "round", "rel", "grid", "slot_time", "hour", "seg_start", "seg_end",
                      "segment_s", "clip_file", "spec_file"), names(shown))
  results <- if (file.exists(ann_path)) {
    r <- data.table::fread(ann_path, colClasses = list(
      character = c("present", "possible", "other", "note", "reviewer", "reviewed_at")))
    r <- unique(r, by = "segment_id", fromLast = TRUE)
    r[, none_audible := as.logical(none_audible) %in% TRUE]
    for (col in c("present", "possible", "other", "note", "reviewer", "reviewed_at")) {
      if (!col %in% names(r)) r[[col]] <- "" else data.table::set(r, which(is.na(r[[col]])), col, "")
    }
    r[]
  } else data.table::data.table()

  do.call(pd_emit, c(list("recall", available = TRUE, n_total = nrow(seg), n_ready = nrow(shown),
                          rounds = max(seg$round), segments = shown[, ..keep], results = results), common))
}

job_recall_state <- function(cfg) {
  emit_recall_state(cfg)
  list(status = "ok")
}

# Draw a new round of segments, then make their clips and spectrograms.
job_recall_draw <- function(cfg) {
  pd_emit("stage", stage = "draw", label = "Choosing segments")
  n <- if (!is.null(job$n)) as.integer(job$n) else NULL
  drawn <- with_log_events(pam_run_stage("05b_groundtruth", function(cfg) {
    if (is.null(n)) pam_recall_draw(cfg) else pam_recall_draw(cfg, n = n)
  }, cfg))
  if (drawn$status != "ok") {
    return(list(status = "failed", message = paste("Choosing segments failed.", pd_state$last_error %||% "See the log.")))
  }
  n_new <- if (is.null(drawn$result)) 0L else nrow(drawn$result)
  pd_emit("drawn", n = n_new)

  pd_emit("stage", stage = "export", label = "Making clips and spectrograms", n = n_new)
  exported <- with_log_events(pam_run_stage("05b_export", pam_recall_export, cfg))
  if (exported$status != "ok") {
    return(list(status = "failed", message = paste("Making clips failed.", pd_state$last_error %||% "See the log.")))
  }
  emit_recall_state(cfg)
  list(status = "ok", n_new = n_new, n_failed = exported$result$n_failed %||% 0L)
}

# Recall and precision by species and threshold, from the annotations so far (pamline's recall report).
job_recall_report <- function(cfg) {
  pd_state$last_error <- NULL
  res <- with_log_events(pam_run_stage("05b_report", pam_recall_report, cfg))
  if (res$status != "ok") {
    return(list(status = "failed", message = paste("Could not compute recall.", pd_state$last_error %||% "See the log.")))
  }
  m <- res$result
  metrics <- m$metrics
  # the model has thousands of classes: keep "ALL" and the species that were heard or detected
  metrics <- metrics[scientific_name == "ALL" | tp + fn + fp > 0]
  pd_emit("recall_metrics", metrics = metrics, thresholds = I(sort(unique(metrics$threshold))),
          n_segments = m$n_segments, n_no_species = m$n_no_species, n_other_only = m$n_other_only,
          out_dir = file.path(cfg$paths$detections, cfg$birdnet$run_id, "validation"))
  list(status = "ok")
}

# ---- calibration (pamline Stage 5c) -----------------------------------------
# Turns the reviewed verdicts of the Validate step into one score threshold per species
# (logistic regression of correct/incorrect on the BirdNET score). The review itself is
# read from validation_results.csv, the file the Validate screen writes.

calibration_paths <- function(cfg) {
  vdir <- validation_dir(cfg)
  list(dir = vdir,
       thresholds = file.path(vdir, "calibration_thresholds.csv"),
       models = file.path(vdir, "calibration_models.csv"),
       used = file.path(vdir, "calibration_settings.json"),
       plots = file.path(vdir, "calibration_plots"),
       manual = file.path(vdir, "calibration_manual.csv"),
       species_file = file.path(vdir, "species_thresholds.csv"))
}

# The calibration settings: the project's settings, with any the screen sent for this run.
calibration_settings <- function(cfg, over = list()) {
  cc <- cfg$calibration
  pick <- function(key, default) over[[key]] %||% cc[[key]] %||% default
  list(target_precision = as.numeric(pick("target_precision", 0.9)),
       min_judged = as.integer(pick("min_judged", 30)),
       min_per_class = as.integer(pick("min_per_class", 5)),
       own_max_p = as.numeric(pick("own_max_p", 0.05)),
       score_scale = as.character(pick("score_scale", "logit")),
       # "per_species": a model per species; "hierarchical": one model shared by all species (needs lme4)
       engine = if (identical(as.character(pick("engine", "per_species")), "hierarchical")) "hierarchical" else "per_species",
       min_judged_shared = as.integer(pick("min_judged_shared", 5)),
       pooled_fallback = isTRUE(over$pooled_fallback %||% FALSE),
       # "logistic": a target precision per species; "plateau": no target (see job_calibrate)
       method = pd_cal_method(over$method),
       tolerance = as.numeric(over$tolerance %||% 0.05),
       min_coverage = as.numeric(over$min_coverage %||% 0.5))
}

# What has been reviewed so far, and how many species could have a model of their own.
calibration_review <- function(cfg, s) {
  val <- tryCatch(pamline::pam_validation_import(cfg), error = function(e) NULL)
  empty <- list(n_judged = 0L, n_unsure = 0L, n_species = 0L, n_ready = 0L, species = list())
  if (is.null(val) || !nrow(val)) return(empty)
  v <- tolower(trimws(val$verdict))
  val <- val[v %in% c("correct", "incorrect", "unsure")][, verdict := tolower(trimws(verdict))]
  by <- val[, .(n_correct = sum(verdict == "correct"), n_incorrect = sum(verdict == "incorrect"),
                n_unsure = sum(verdict == "unsure")), by = scientific_name]
  by[, n_judged := n_correct + n_incorrect]
  by[, ready := n_judged >= s$min_judged & n_correct >= s$min_per_class & n_incorrect >= s$min_per_class]
  data.table::setorder(by, -n_judged)
  list(n_judged = sum(by$n_judged), n_unsure = sum(by$n_unsure), n_species = sum(by$n_judged > 0),
       n_ready = sum(by$ready), species = by[n_judged > 0])
}

# The thresholds the user typed in (calibration_manual.csv); they replace the estimate of a species in the table and in
# the file Process reads, whichever method made the table.
calibration_manual <- function(cfg) {
  f <- calibration_paths(cfg)$manual
  if (!file.exists(f)) return(pd_manual_thresholds(NULL))
  tryCatch(pd_manual_thresholds(data.table::fread(f)), error = function(e) pd_manual_thresholds(NULL))
}

emit_calibration <- function(cfg, over = list()) {
  p <- calibration_paths(cfg)
  s <- calibration_settings(cfg, over)
  review <- calibration_review(cfg, s)
  used <- if (file.exists(p$used)) tryCatch(jsonlite::fromJSON(p$used), error = function(e) NULL) else NULL
  have <- file.exists(p$thresholds)
  thresholds <- if (have) data.table::fread(p$thresholds) else data.table::data.table()
  manual <- calibration_manual(cfg)
  if (have && nrow(manual)) thresholds <- data.table::as.data.table(pd_apply_manual(thresholds, manual))
  if (nrow(thresholds)) {
    for (cn in intersect(c("threshold", "ci_low", "ci_high", "p_at_threshold", "precision_est", "auc"), names(thresholds))) {
      thresholds[[cn]] <- round(thresholds[[cn]], 3)
    }
    data.table::setorder(thresholds, method, scientific_name)
  }
  plots <- if (dir.exists(p$plots)) list.files(p$plots, pattern = "[.]png$") else character()
  # the comparison of the shared models and how well the chosen one did (written by a shared calibration only)
  extra <- function(f) {
    path <- file.path(p$dir, f)
    if (!have || identical(used$method, "plateau") || !file.exists(path)) list() else data.table::fread(path)
  }
  target <- cfg$processing$species_thresholds_file
  pd_emit("calibration", selection = extra("calibration_selection.csv"), quality = extra("calibration_quality_species.csv"),
          quality_site = extra("calibration_quality_site.csv"), quality_month = extra("calibration_quality_month.csv"),
          available = have, dir = p$dir, plots_dir = if (length(plots)) p$plots else NULL, plots = I(plots),
          updated = if (have) format(file.mtime(p$thresholds), "%Y-%m-%d %H:%M") else NULL,
          settings = s, used = used, review = review, thresholds = thresholds,
          manual = lapply(seq_len(nrow(manual)), function(i) list(scientific_name = manual$scientific_name[i], threshold = manual$threshold[i])),
          species_file = p$species_file,
          applied = !is.null(target) && nzchar(target %||% "") && file.exists(p$species_file) &&
            identical(normalizePath(target, winslash = "/", mustWork = FALSE),
                      normalizePath(p$species_file, winslash = "/", mustWork = FALSE)),
          default_confidence = cfg$processing$min_confidence %||% 0.5)
  invisible(have)
}

# Save the thresholds the user typed in (an empty list removes them all).
job_calibration_manual <- function(cfg) {
  p <- calibration_paths(cfg)
  manual <- tryCatch(pd_manual_thresholds(job$manual), error = function(e) e)
  if (inherits(manual, "error")) return(list(status = "failed", message = conditionMessage(manual)))
  if (nrow(manual)) {
    dir.create(dirname(p$manual), recursive = TRUE, showWarnings = FALSE)
    data.table::fwrite(manual, p$manual)
  } else if (file.exists(p$manual)) unlink(p$manual)
  emit_calibration(cfg, job$calibration %||% list())
  list(status = "ok")
}

job_calibration_results <- function(cfg) {
  emit_calibration(cfg, job$calibration %||% list())
  list(status = "ok")
}

job_calibrate <- function(cfg) {
  p <- calibration_paths(cfg)
  s <- calibration_settings(cfg, job$calibration %||% list())
  review <- calibration_review(cfg, s)
  if (review$n_judged == 0) {
    return(list(status = "failed", message = "Nothing has been reviewed yet. Review some detections on the Validate step first."))
  }
  if (identical(s$method, "plateau")) return(job_calibrate_plateau(cfg, s, p))
  pd_emit("stage", stage = "calibrate", label = "Calibrating thresholds")
  cfg$calibration$min_judged_shared <- s$min_judged_shared
  why <- ""   # pamline's reason when it could not use a shared model
  res <- with_log_events(withCallingHandlers(pam_run_stage(
    "05c_calibration", pam_calibrate, cfg,
    target = s$target_precision, score_scale = s$score_scale, min_judged = s$min_judged,
    min_per_class = s$min_per_class, own_max_p = s$own_max_p, pooled_fallback = s$pooled_fallback,
    engine = s$engine, write = TRUE, plots = TRUE), message = function(m) {
      hit <- regmatches(conditionMessage(m), regexec("shared calibration not used: (.*)[.] Per-species models", conditionMessage(m)))[[1]]
      if (length(hit) == 2) why <<- hit[2]
    }))
  if (res$status != "ok") return(list(status = "failed", message = "The calibration failed; see the log."))
  # pamline falls back to per-species models when a shared one is not possible: say what was really used
  s$engine_used <- res$result$engine
  if (nzchar(why)) s$why <- why
  writeLines(jsonlite::toJSON(s, auto_unbox = TRUE, pretty = TRUE), p$used)
  # plots of an earlier run for species that no longer have a model would mislead
  fitted <- gsub("[^A-Za-z0-9]+", "_", unique(res$result$curve$scientific_name))
  old <- list.files(p$plots, pattern = "[.]png$", full.names = TRUE)
  stale <- old[!sub("[.]png$", "", basename(old)) %in% c(fitted, "ALL")]
  if (length(stale)) unlink(stale)
  emit_calibration(cfg, s)
  list(status = "ok", minutes = round(as.numeric(res$duration), 2), warnings = res$warnings)
}

# Thresholds without a target precision (pam_species_thresholds, "plateau" rule): each species gets the lowest
# confidence whose estimated precision is within `tolerance` of its own best, from the reviewed bands. The table is
# written to the same files as the logistic calibration (the screen and "use in Process" read those); a plateau run
# has no curves, so the pictures of an earlier logistic run are removed.
job_calibrate_plateau <- function(cfg, s, p) {
  ps <- tryCatch(pd_plateau_settings(list(tolerance = s$tolerance, min_judged = s$min_judged, min_coverage = s$min_coverage)),
                 error = function(e) e)
  if (inherits(ps, "error")) return(list(status = "failed", message = conditionMessage(ps)))
  pd_emit("stage", stage = "calibrate", label = "Choosing thresholds per species")
  res <- with_log_events(pam_run_stage(
    "05c_calibration", function(cfg) pamline::pam_species_thresholds(
      cfg, method = "plateau", tolerance = ps$tolerance, min_judged = ps$min_judged, min_coverage = ps$min_coverage, write = TRUE), cfg))
  if (res$status != "ok") return(list(status = "failed", message = "Choosing the thresholds failed; see the log."))
  data.table::fwrite(res$result, p$thresholds)
  old <- list.files(p$plots, pattern = "[.]png$", full.names = TRUE)
  if (length(old)) unlink(old)
  s$min_judged <- ps$min_judged
  writeLines(jsonlite::toJSON(s, auto_unbox = TRUE, pretty = TRUE), p$used)
  emit_calibration(cfg, s)
  list(status = "ok", minutes = round(as.numeric(res$duration), 2), warnings = res$warnings)
}

# A calibrated probability for every detection (pam_calibrated_probability): the chance that a detection with that
# score is correct, from the species' own logistic model (or the pooled one). The calibration is fitted again, with
# the settings of the last run, and applied to the cleaned detections of Process; the table is written next to the
# reviews. Species without a model get NA. Needs the target-precision method (plateau has no model).
job_calibration_probabilities <- function(cfg) {
  p <- calibration_paths(cfg)
  used <- if (file.exists(p$used)) tryCatch(jsonlite::fromJSON(p$used), error = function(e) NULL) else NULL
  if (is.null(used) || !file.exists(p$thresholds)) return(list(status = "failed", message = "Calibrate first (the target precision method)."))
  s <- calibration_settings(cfg, used)
  if (!identical(s$method, "logistic")) {
    return(list(status = "failed", message = "A probability for each detection needs the target precision method: choose it and calibrate again."))
  }
  clean_path <- file.path(processed_dir(cfg), "detections_clean.csv")
  if (!file.exists(clean_path)) return(list(status = "failed", message = "Run the Process step first: the probabilities are added to its cleaned detections."))
  pd_emit("stage", stage = "calibrate", label = "Adding calibrated probabilities")
  cfg$calibration$min_judged_shared <- s$min_judged_shared
  cal <- tryCatch(with_log_events(pamline::pam_calibrate(
    cfg, target = s$target_precision, score_scale = s$score_scale, min_judged = s$min_judged, min_per_class = s$min_per_class,
    own_max_p = s$own_max_p, pooled_fallback = s$pooled_fallback, engine = s$engine, write = FALSE, plots = FALSE)), error = function(e) e)
  if (inherits(cal, "error")) return(list(status = "failed", message = conditionMessage(cal)))
  det <- data.table::fread(clean_path)
  lacking <- pd_missing_probability_columns(names(det))
  if (length(lacking)) return(list(status = "failed", message = sprintf("The cleaned detections have no %s column.", paste(lacking, collapse = " or "))))
  out <- tryCatch(pamline::pam_calibrated_probability(cal, det), error = function(e) e)
  if (inherits(out, "error")) return(list(status = "failed", message = conditionMessage(out)))
  target <- file.path(p$dir, "detections_calibrated.csv")
  data.table::fwrite(out, target)
  sm <- pd_probability_summary(out$p_correct, out$p_model)
  pd_emit("calibration_probabilities", file = target, n = sm$n, n_with = sm$n_with, n_own = sm$n_own, n_pooled = sm$n_pooled,
          n_none = sm$n_none, mean_p = sm$mean_p)
  list(status = "ok")
}

# Use the calibrated thresholds in Process: write them as a species_thresholds.csv (the
# file Process reads: scientific_name and threshold) and point the project's settings at it.
job_calibration_apply <- function(cfg) {
  p <- calibration_paths(cfg)
  if (!file.exists(p$thresholds)) {
    return(list(status = "failed", message = "Calibrate the thresholds first."))
  }
  th <- data.table::fread(p$thresholds)
  manual <- calibration_manual(cfg)
  if (nrow(manual)) th <- data.table::as.data.table(pd_apply_manual(th, manual))
  th <- th[is.finite(threshold)]
  keep <- intersect(c("scientific_name", "threshold", "method", "precision_est", "n_judged", "n_events_kept", "reason"), names(th))
  data.table::fwrite(th[, keep, with = FALSE], p$species_file)
  pd_emit("log", level = "INFO", stage = "app", text = sprintf("Wrote %d species thresholds to %s", nrow(th), p$species_file))
  job$changes <<- list(list(section = "processing", key = "species_thresholds_file",
                            value = normalizePath(p$species_file, winslash = "/", mustWork = FALSE)))
  saved <- job_config_save(pam_config_read(found$config))
  if (!identical(saved$status, "ok")) return(saved)
  emit_calibration(pam_config_read(found$config))
  list(status = "ok")
}

# ---- activity and richness (pamline's products of the cleaned detections) ------
# Pictures are pamline's own plots, saved as PNG; the tables are pamline's, written as CSV
# next to them. All of it reads the cleaned detections of Process (detections_clean.csv).

activity_paths <- function(cfg) {
  run <- cfg$birdnet$run_id
  list(run = run, out = file.path(cfg$paths$outputs, run), plots = file.path(cfg$paths$outputs, run, "activity_plots"))
}

# What the step can offer: the species of the cleaned detections, the recorded dates and the sites.
emit_activity <- function(cfg) {
  p <- activity_paths(cfg)
  clean_path <- file.path(processed_dir(cfg), "detections_clean.csv")
  species <- data.table::data.table(scientific_name = character(), common_name = character(), events = integer())
  if (file.exists(clean_path)) {
    cols <- intersect(c("scientific_name", "common_name"), names(data.table::fread(clean_path, nrows = 0)))
    clean <- data.table::fread(clean_path, select = cols)
    if (NROW(clean) && "scientific_name" %in% names(clean)) {
      if (!"common_name" %in% names(clean)) clean[, common_name := scientific_name]
      species <- clean[, .(events = .N), by = .(scientific_name, common_name)][order(-events, scientific_name)]
    }
  }
  dates <- NULL; sites <- character()
  master <- tryCatch(pamline:::pam_site_master(cfg)$master, error = function(e) NULL)
  if (!is.null(master) && NROW(master)) {
    d <- suppressWarnings(as.Date(substr(as.character(master$start_time), 1, 10)))
    if (any(!is.na(d))) dates <- format(range(d, na.rm = TRUE))
    sites <- sort(unique(as.character(master$site_id)))
  }
  files <- if (dir.exists(p$plots)) list.files(p$plots, pattern = "[.]png$") else character()
  pd_emit("activity",
          available = NROW(species) > 0, run_id = p$run, species = species,
          default_species = I(act_default_species(species)),
          date_min = if (!is.null(dates)) dates[1] else NULL, date_max = if (!is.null(dates)) dates[2] else NULL,
          sites = I(sites), outputs_dir = p$out, plots_dir = if (length(files)) p$plots else NULL, plots = I(files))
  invisible(TRUE)
}

job_activity_state <- function(cfg) {
  emit_activity(cfg)
  list(status = "ok")
}

# Round the numbers of a table for display (the CSV pamline wrote keeps full precision).
act_tidy <- function(dt, digits = 3) {
  dt <- data.table::as.data.table(dt)
  for (cn in names(dt)) if (is.numeric(dt[[cn]]) && !is.integer(dt[[cn]])) dt[[cn]] <- round(dt[[cn]], digits)
  utils::head(dt, 300)
}

# The "one picture per species" switch: save the pictures into `dir` and say what was made, for the
# screen (how many, where, and which species had no picture).
act_per_species_result <- function(data, draw, dir) {
  pd_emit("stage", stage = "activity", label = "Making one picture per species")
  one <- act_save_per_species(data, draw, dir)
  if (length(one$skipped)) {
    pd_emit("log", level = "WARN", stage = "app",
            text = paste("No picture could be drawn for:", paste(one$skipped, collapse = ", ")))
  }
  pd_emit("log", level = "INFO", stage = "app", text = sprintf("Saved %d species pictures in %s", length(one$paths), dir))
  list(n = length(one$paths), folder = dir, skipped = I(one$skipped))
}

job_activity_run <- function(cfg) {
  a <- job$activity %||% list()
  tab <- a$tab %||% "daily"
  if (!tab %in% c("daily", "heatmap", "richness")) tab <- "daily"
  p <- activity_paths(cfg)
  if (!file.exists(file.path(processed_dir(cfg), "detections_clean.csv"))) {
    return(list(status = "failed", message = "There are no cleaned detections yet. Run Process first."))
  }
  species <- as.character(unlist(a$species))
  species <- if (length(species)) species else NULL
  if (tab != "richness" && is.null(species)) {
    return(list(status = "failed", message = "Choose at least one species."))
  }
  fail_log <- function(what) list(status = "failed", message = paste0(what, "; see the log."))
  stamp <- format(Sys.time(), "%Y-%m-%d %H:%M")
  pd_emit("stage", stage = "activity", label = "Making the plots")

  if (tab == "daily") {
    by <- a$by %||% "hour"
    if (!by %in% c("hour", "day", "week", "month")) by <- "hour"
    kind <- if (identical(a$kind, "bars")) "bars" else "density"
    bw <- as.numeric(a$bw %||% 1)
    relative <- isTRUE(a$relative)
    res <- with_log_events(pam_run_stage("07_activity", pam_activity, cfg, by = by, by_site = FALSE,
                                         species = species, write = TRUE))
    if (res$status != "ok") return(fail_log("The activity could not be counted"))
    act <- res$result
    pic <- tryCatch(pam_plot_activity(act, relative = relative, kind = kind, bw = bw), error = function(e) e)
    if (inherits(pic, "error")) return(list(status = "failed", message = conditionMessage(pic)))
    act_clear_plots(p$plots, "daily")
    name <- paste0("daily_", by, if (relative) "_relative")
    file <- act_save_plot(act_tidy_facets(pic), act_new_path(p$plots, name),
                          n_panels = data.table::uniqueN(act$species))
    per_species <- if (isTRUE(a$per_species)) {
      act_per_species_result(act, function(d) pam_plot_activity(d, relative = relative, kind = kind, bw = bw),
                             file.path(p$plots, name))
    }
    summary <- act_species_summary(act)
    if (by == "hour") {
      peaks <- act_peak_hours(pam_activity_density(act, bw = bw, min_events = 10))
      summary <- merge(summary[, .(species, n_detections)], peaks, by = "species", all.x = TRUE)[order(-n_detections)]
    }
    pd_emit("activity_result", tab = tab, by = by, plots = I(basename(file)), plots_dir = p$plots,
            per_species = per_species,
            table = act_tidy(summary), updated = stamp, n_species = data.table::uniqueN(act$species),
            csv = file.path(p$out, paste0("activity_", by, ".csv")), outputs_dir = p$out)
  } else if (tab == "heatmap") {
    pos <- function(x) if (is.null(x) || identical(x, "") || (length(x) == 1 && is.na(x))) NULL else x
    hrs <- as.integer(unlist(a$hours)); hrs <- if (length(hrs)) hrs else NULL
    by_site <- isTRUE(a$by_site)
    site <- as.character(pos(a$site))
    if (by_site && !length(site)) {
      first <- tryCatch(sort(unique(pamline:::pam_site_master(cfg)$master$site_id))[1], error = function(e) NULL)
      site <- as.character(first)
    }
    res <- with_log_events(pam_run_stage("07_activity", pam_activity_grid, cfg, species = species,
                                         min_confidence = pos(a$min_confidence), min_date = pos(a$min_date),
                                         max_date = pos(a$max_date), hours = hrs, by_site = by_site))
    if (res$status != "ok") return(fail_log("The date-by-hour table could not be made"))
    grid <- res$result
    if (!NROW(grid)) return(list(status = "failed", message = "No recordings fall inside these dates and hours."))
    pic <- tryCatch(pam_plot_heatmap(grid, value = if (identical(a$value, "count")) "count" else "rate",
                                     relative = isTRUE(a$relative) && !identical(a$value, "count"),
                                     site = if (by_site) site else NULL),
                    error = function(e) e)
    if (inherits(pic, "error")) return(list(status = "failed", message = conditionMessage(pic)))
    act_clear_plots(p$plots, "heatmap")
    file <- act_save_plot(act_tidy_facets(pic), act_new_path(p$plots, "heatmap"), n_panels = data.table::uniqueN(grid$species))
    per_species <- if (isTRUE(a$per_species)) {
      draw <- function(d) pam_plot_heatmap(d, value = if (identical(a$value, "count")) "count" else "rate",
                                           relative = isTRUE(a$relative) && !identical(a$value, "count"),
                                           site = if (by_site) site else NULL)
      act_per_species_result(grid, draw, file.path(p$plots, if (by_site && length(site)) paste0("heatmap_", act_species_file(site)) else "heatmap"))
    }
    dir.create(p$out, recursive = TRUE, showWarnings = FALSE)
    csv <- file.path(p$out, "activity_grid.csv")
    data.table::fwrite(grid, csv)
    g <- data.table::as.data.table(grid)
    if (by_site && length(site)) g <- g[site_id == site]
    per_hour <- g[, .(rate = sum(n_detections) / max(sum(effort_hours), 1e-9)), by = .(species, hour)]
    summary <- g[, .(n_detections = sum(n_detections), n_dates = data.table::uniqueN(date[n_detections > 0])), by = species]
    summary <- merge(summary, per_hour[, .(peak_hour = hour[which.max(rate)]), by = species], by = "species")[order(-n_detections)]
    pd_emit("activity_result", tab = tab, plots = I(basename(file)), plots_dir = p$plots, table = act_tidy(summary),
            per_species = per_species,
            updated = stamp, n_species = data.table::uniqueN(g$species), csv = csv, outputs_dir = p$out,
            site = if (by_site) site else NULL)
  } else {
    bin_days <- as.integer(a$bin_days %||% cfg$occupancy$occasion_length_days %||% 1)
    res <- with_log_events(pam_run_stage("07_richness", pam_richness, cfg, bin_days = bin_days,
                                         min_events = as.integer(a$min_events %||% 1),
                                         abundance = if (identical(a$abundance, "presence")) "presence" else "counts",
                                         write = TRUE))
    if (res$status != "ok") return(fail_log("Richness could not be computed"))
    rich <- res$result
    p1 <- tryCatch(pam_plot_richness(rich, "accumulation"), error = function(e) e)
    p2 <- tryCatch(pam_plot_richness(rich, "sites"), error = function(e) e)
    for (pic in list(p1, p2)) if (inherits(pic, "error")) return(list(status = "failed", message = conditionMessage(pic)))
    act_clear_plots(p$plots, "richness")
    f1 <- act_save_plot(p1, act_new_path(p$plots, "richness_accumulation"), width = 7, height = 4.2)
    f2 <- act_save_plot(p2, act_new_path(p$plots, "richness_sites"), width = 7,
                        height = min(14, max(3.5, 0.28 * NROW(rich$sites) + 1.5)))
    keep <- intersect(c("site_id", "richness", "hill_q1", "hill_q2", "n_events", "n_occasions_surveyed", "effort_hours"), names(rich$sites))
    pd_emit("activity_result", tab = tab, plots = I(basename(c(f1, f2))), plots_dir = p$plots,
            table = act_tidy(rich$sites[, keep, with = FALSE]), estimates = act_tidy(rich$estimates),
            updated = stamp, csv = file.path(p$out, "richness_sites.csv"), outputs_dir = p$out)
  }
  list(status = "ok")
}

# ---- export (pamline's pamDP data package and Darwin Core) ----------------------
# Both read the scan (audio_master.csv) and the cleaned events of Process. The people list of the
# dataset is kept in the project (metadata/contributors.csv) so it fills in again next time.

export_paths <- function(cfg) {
  list(people = file.path(cfg$paths$metadata, "contributors.csv"), dirs = exp_default_dirs(cfg),
       clean = file.path(processed_dir(cfg), "detections_clean.csv"),
       master = file.path(cfg$paths$metadata, "audio_master.csv"))
}

emit_export <- function(cfg) {
  p <- export_paths(cfg)
  have_clean <- file.exists(p$clean); have_master <- file.exists(p$master)
  n_events <- NA_integer_; n_species <- NA_integer_
  if (have_clean && "scientific_name" %in% names(data.table::fread(p$clean, nrows = 0))) {
    d <- data.table::fread(p$clean, select = "scientific_name")
    n_events <- nrow(d); n_species <- data.table::uniqueN(d$scientific_name)
  }
  ec <- cfg$export
  txt <- function(x) if (is.null(x) || is.na(x) || !nzchar(as.character(x))) NA_character_ else as.character(x)
  pd_emit("export",
          ready = have_clean && have_master, has_master = have_master, has_clean = have_clean,
          n_events = n_events, n_species = n_species,
          defaults = list(license = txt(ec$license), file_public = isTRUE(ec$file_public),
                          media_url = txt(ec$media_url), title = txt(ec$title)),
          calibrated = calibrated_info(cfg),
          people = exp_contributors_read(p$people), dirs = p$dirs,
          existing = list(pamdp = exp_files_info(p$dirs$pamdp), darwincore = exp_files_info(p$dirs$darwincore)))
  invisible(TRUE)
}

job_export_state <- function(cfg) {
  emit_export(cfg)
  list(status = "ok")
}

# The calibrated probabilities as a separate file next to the export. pamDP and Darwin Core have their own fixed tables,
# so the probabilities are not mixed into them (the package still validates); the file says what it is.
export_copy_probabilities <- function(cfg, out_dir) {
  f <- calibrated_file(cfg)
  if (!file.exists(f)) return(NULL)
  target <- file.path(out_dir, "detections_calibrated.csv")
  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  if (isTRUE(file.copy(f, target, overwrite = TRUE))) target else NULL
}

job_export_run <- function(cfg) {
  a <- job$export %||% list()
  fmt <- a$format %||% "pamdp"
  if (!fmt %in% c("pamdp", "darwincore")) fmt <- "pamdp"
  p <- export_paths(cfg)
  if (!file.exists(p$master)) return(list(status = "failed", message = "The recordings have not been scanned yet. Scan them first."))
  if (!file.exists(p$clean)) return(list(status = "failed", message = "There are no cleaned detections yet. Run Process first."))

  out_dir <- exp_clean_text(a$out_dir) %||% p$dirs[[fmt]]
  people <- exp_people_table(a$contributors)
  exp_contributors_write(people, p$people)          # remember the people for next time
  archive <- fmt == "darwincore" && isTRUE(a$archive)
  if (archive && !nrow(people)) {
    return(list(status = "failed", message = "A Darwin Core Archive needs at least one person (a name) for its metadata. Add someone under People."))
  }
  people_arg <- if (nrow(people)) people else NULL
  use_validation <- !identical(a$use_validation, FALSE)
  common <- list(out_dir = out_dir, use_validation = use_validation, qc_only = isTRUE(a$qc_only),
                 file_public = isTRUE(a$file_public), media_url = exp_clean_text(a$media_url),
                 classified_by = exp_clean_text(a$classified_by) %||% "BirdNET",
                 license = exp_clean_text(a$license), title = exp_clean_text(a$title),
                 description = exp_clean_text(a$description), contributors = people_arg)
  stamp <- format(Sys.time(), "%Y-%m-%d %H:%M")
  pd_emit("stage", stage = "export", label = if (fmt == "pamdp") "Writing the data package" else "Writing the Darwin Core files")

  if (fmt == "pamdp") {
    res <- with_log_events(do.call(pam_run_stage, c(list("09_export", pam_export_pamdp, cfg), common)))
    if (res$status != "ok") return(list(status = "failed", message = "The export failed; see the log."))
    v <- tryCatch(pam_validate_datapackage(out_dir), error = function(e) list(valid = NA, problems = conditionMessage(e)))
    prob_file <- if (isTRUE(a$probabilities)) export_copy_probabilities(cfg, out_dir) else NULL   # after the validation
    pd_emit("export_result", format = fmt, out_dir = out_dir, files = exp_files_info(out_dir), probabilities_file = prob_file,
            rows = as.list(res$result$rows), valid = if (is.na(v$valid)) NA else isTRUE(v$valid),
            problems = I(as.character(v$problems)), updated = stamp)
  } else {
    res <- with_log_events(do.call(pam_run_stage, c(list("09_export", pam_export_darwincore, cfg), common, list(archive = archive))))
    if (res$status != "ok") return(list(status = "failed", message = "The export failed; see the log."))
    out <- res$result
    zip_path <- NULL; zip_error <- NULL
    if (archive) {
      runtime <- if (length(job$runtime) == 1 && nzchar(job$runtime)) job$runtime else Sys.getenv("CONDA_PREFIX")
      python <- if (.Platform$OS.type == "windows") file.path(runtime, "python.exe") else file.path(runtime, "bin", "python")
      zip_path <- file.path(dirname(out_dir), paste0(basename(out_dir), ".zip"))
      zipped <- tryCatch(exp_zip_files(c(out$file, out$meta, out$eml), zip_path, python), error = function(e) e)
      if (inherits(zipped, "error")) { zip_error <- conditionMessage(zipped); zip_path <- NULL }
    }
    prob_file <- if (isTRUE(a$probabilities)) export_copy_probabilities(cfg, out_dir) else NULL
    pd_emit("export_result", format = fmt, archive = archive, out_dir = out_dir, files = exp_files_info(out_dir), probabilities_file = prob_file,
            rows = list(occurrence = out$rows), zip = zip_path, zip_error = zip_error, updated = stamp)
  }
  list(status = "ok")
}

# ---- scan (pamline Stage 1) and filter (Stage 2) ---------------------------

# Summary of the last scan, from the files pamline wrote.
emit_scan <- function(cfg) {
  master_path <- file.path(cfg$paths$metadata, "audio_master.csv")
  if (!file.exists(master_path)) {
    pd_emit("scan", available = FALSE, audio_folder = cfg$paths$audio_standardized)
    return(invisible(FALSE))
  }
  m <- data.table::fread(master_path)
  col <- function(name, default = FALSE) if (name %in% names(m)) m[[name]] else rep(default, nrow(m))
  count <- function(name) sum(col(name) %in% TRUE)
  per_grid_path <- file.path(cfg$paths$outputs, "audio_summary_per_grid.csv")
  issues_path <- file.path(cfg$paths$outputs, "deployment_issues.csv")
  per_grid <- if (file.exists(per_grid_path)) data.table::fread(per_grid_path) else data.table::data.table()
  if (nrow(per_grid)) {
    for (cn in intersect(c("hours", "median_file_min"), names(per_grid))) per_grid[[cn]] <- round(per_grid[[cn]], 1)
  }
  pd_emit("scan",
          available = TRUE,
          updated = format(file.mtime(master_path), "%Y-%m-%d %H:%M"),
          stale = pd_scan_stale(if (nrow(m)) as.character(m$file_path[1]) else NA_character_, cfg$paths$audio_standardized),
          audio_folder = cfg$paths$audio_standardized,
          metadata_folder = cfg$paths$metadata,
          n_files = nrow(m),
          n_grids = data.table::uniqueN(col("grid", NA)),
          total_hours = round(sum(pmax(col("duration_s", 0), 0)[col("duration_s", 0) < 1e7], na.rm = TRUE) / 3600, 1),  # a corrupt file can hold a huge negative length
          n_qc_pass = count("qc_pass"),
          issues = list(invalid_name = sum(!(col("valid_name", TRUE) %in% TRUE)),
                        unreadable = sum(!(col("readable", TRUE) %in% TRUE)),
                        truncated = count("truncated"), short = count("short"),
                        duplicate = count("duplicate"), gaps = count("gap_before"),
                        outside_deployment = sum(!(col("in_deployment", TRUE) %in% TRUE))),
          per_grid = per_grid,
          deployment_issues = if (file.exists(issues_path)) utils::head(data.table::fread(issues_path), 50) else list())
  invisible(TRUE)
}

job_scan <- function(cfg) {
  pd_emit("stage", stage = "scan", label = "Scanning recordings")
  res <- with_log_events(pam_run_stage("01_scan", pam_scan_audio, cfg, force = isTRUE(job$force)))
  if (res$status != "ok") return(list(status = "failed", message = "Scanning the recordings failed; see the log."))
  emit_scan(cfg)
  list(status = "ok", minutes = round(as.numeric(res$duration), 2))
}

job_scan_results <- function(cfg) {
  emit_scan(cfg)
  list(status = "ok")
}

# Deployment-sheet checkpoint (pamline 1.0.0): read-only unless job$fix, which
# writes <sheet>_fixed.csv and <sheet>_fixed_changes.csv next to the original.
job_check_deployments <- function(cfg) {
  pd_emit("stage", stage = "scan", label = "Checking the deployment sheet")
  rep <- pamline::pam_check_deployment_sheet(cfg, fix = isTRUE(job$fix))
  iss <- as.data.frame(rep$issues)
  if (nrow(iss)) {
    for (cn in names(iss)) {
      if (is.list(iss[[cn]])) iss[[cn]] <- vapply(iss[[cn]], function(z) paste(z, collapse = ", "), character(1))
      iss[[cn]] <- as.character(iss[[cn]])
    }
  }
  sev <- if (nrow(iss)) iss$severity else character()
  pd_emit("deployment_check",
          ok = isTRUE(rep$ok),
          n_error = sum(sev == "ERROR"), n_warn = sum(sev == "WARN"), n_info = sum(sev == "INFO"),
          issues = iss,
          suggested_pattern = rep$suggested_pattern %||% NULL,
          suggested_columns = rep$suggested_columns %||% NULL,
          fixed = if (length(rep$fixed)) Filter(function(z) endsWith(z, ".csv"), as.character(unlist(rep$fixed, use.names = FALSE))) else NULL)
  list(status = "ok")
}

filter_settings <- function(cfg) {
  fc <- cfg$filter
  master_path <- file.path(cfg$paths$metadata, "audio_master.csv")
  input_gb <- if (file.exists(master_path)) {
    m <- data.table::fread(master_path, select = intersect(c("file_size_b", "qc_pass"),
                                                          names(data.table::fread(master_path, nrows = 0))))
    if (all(c("file_size_b", "qc_pass") %in% names(m))) round(sum(m[qc_pass %in% TRUE, file_size_b], na.rm = TRUE) / 1024^3, 1) else NA
  } else NA
  list(enabled = isTRUE(fc$enabled), highpass_hz = fc$highpass_hz, order = fc$order,
       workers = fc$workers, chunk_size = fc$chunk_size, output_folder = cfg$paths$filtered,
       scanned = file.exists(master_path), input_gb = input_gb,
       already_done = pd_checkpoint_count(file.path(cfg$paths$metadata, "02_filter.done")))
}

job_filter_info <- function(cfg) {
  pd_emit("filter_info", settings = filter_settings(cfg))
  list(status = "ok")
}

# High-pass filter all QC-passed recordings; progress like Detect.
job_filter <- function(cfg) {
  if (!file.exists(file.path(cfg$paths$metadata, "audio_master.csv"))) {
    pd_emit("stage", stage = "scan", label = "Scanning recordings")
    scan <- with_log_events(pam_run_stage("01_scan", pam_scan_audio, cfg))
    if (scan$status != "ok") return(list(status = "failed", message = "Scanning the recordings failed; see the log."))
  }
  if (!isTRUE(cfg$filter$enabled)) {
    return(list(status = "failed", message = "Filtering is turned off in config.yml (filter: enabled: false)."))
  }
  results_path <- file.path(cfg$paths$metadata, "02_filter_results.csv")
  seen <- if (file.exists(results_path)) nrow(utils::read.csv(results_path)) else 0L
  pd_emit("stage", stage = "filter", label = "Filtering recordings", run_dir = cfg$paths$filtered,
          already_done = pd_checkpoint_count(file.path(cfg$paths$metadata, "02_filter.done")))
  totals <- list(done = 0L, failed = 0L)
  on_batch <- function(p) {
    new <- pd_new_results(results_path, seen)
    seen <<- new$seen
    totals$done <<- totals$done + p$ok
    totals$failed <<- totals$failed + p$failed
    rows <- new$rows
    if (!is.null(rows) && nrow(rows)) {
      rows$ok <- rows$verified %in% TRUE
      rows <- rows[, intersect(c("rel", "ok", "message"), names(rows)), drop = FALSE]
    }
    pd_emit("files", batch = p$batch, batches = p$batches,
            done = totals$done, failed = totals$failed, detections = 0L, rows = rows)
  }
  res <- with_log_events(pam_run_stage("02_filter", pam_filter_audio, cfg), on_batch = on_batch)
  out <- res$result
  list(status = res$status,
       message = if (res$status != "ok") "Filtering failed; see the log." else "",
       run_dir = cfg$paths$filtered,
       n_pending = out$n_pending, n_done = out$n_ok, n_failed = out$n_failed,
       minutes = round(as.numeric(res$duration), 2))
}

job_detect <- function(cfg) {
  # Stage 1 first, if this project has not been scanned yet
  if (!file.exists(file.path(cfg$paths$metadata, "audio_master.csv"))) {
    pd_emit("stage", stage = "scan", label = "Scanning recordings")
    scan <- with_log_events(pam_run_stage("01_scan", pam_scan_audio, cfg))
    if (scan$status != "ok") return(list(status = "failed", message = "Scanning the recordings failed; see the log."))
  }

  run_dir <- file.path(cfg$paths$detections, cfg$birdnet$run_id)
  results_path <- file.path(run_dir, "file_results.csv")
  seen <- if (file.exists(results_path)) nrow(utils::read.csv(results_path)) else 0L
  pd_emit("stage", stage = "detect", label = "Detecting calls", run_dir = run_dir,
          already_done = pd_checkpoint_count(file.path(run_dir, "done.txt")))

  # parallel processes: pamline's half of the physical cores, but at most 12 (see model_helpers.R)
  if (is.null(cfg$birdnet$workers)) {
    cfg$birdnet$workers <- pd_default_workers(parallel::detectCores(logical = FALSE))
  }

  # The hours of audio still to do, for the time left (the files differ a lot in length). A test on a few
  # files has no such total: the screen then counts files.
  master <- tryCatch(data.table::fread(file.path(cfg$paths$metadata, "audio_master.csv"), colClasses = list(character = "file_path")),
                     error = function(e) NULL)
  input_dir <- if (identical(cfg$birdnet$input, "filtered")) cfg$paths$filtered else cfg$paths$audio_standardized
  done_path <- file.path(run_dir, "done.txt")
  done_rels <- if (file.exists(done_path)) readLines(done_path, warn = FALSE) else character()
  audio_total <- if (is.null(job$sample_n)) pd_pending_audio_seconds(master, input_dir, done_rels) else NA_real_
  if (!is.na(audio_total)) pd_emit("audio", total_s = round(audio_total))

  totals <- list(done = 0L, failed = 0L, detections = 0L, audio_s = 0)
  on_batch <- function(p) {
    new <- pd_new_results(results_path, seen)
    seen <<- new$seen
    totals$done <<- totals$done + p$ok
    totals$failed <<- totals$failed + p$failed
    totals$detections <<- totals$detections + p$detections
    rels <- tryCatch(as.character(new$rows$rel), error = function(e) character())
    totals$audio_s <<- totals$audio_s + pd_audio_seconds_of(rels, master, input_dir)
    pd_emit("files", batch = p$batch, batches = p$batches,
            done = totals$done, failed = totals$failed, detections = totals$detections,
            audio_s = round(totals$audio_s), rows = new$rows)
  }

  res <- with_log_events(
    pam_run_stage("03_detect", pam_detect, cfg, sample_n = job$sample_n),
    on_batch = on_batch)
  out <- res$result
  list(status = res$status,
       message = if (res$status != "ok") "Detection failed; see the log." else "",
       run_dir = run_dir,
       n_pending = out$n_pending, n_done = out$n_done, n_failed = out$n_failed,
       n_detections = out$n_detections,
       minutes = round(as.numeric(res$duration), 2),
       warnings = res$warnings)
}

# ---- Species for my study area (BirdNET's location model) --------------------------
# The BirdNET+ Geomodel V4.0 (about 36 MB) lives in the app's models folder, shared by all
# projects, and is downloaded when the user asks. The Process step then keeps only the
# species of the saved list (processing: species_list_file). See location_helpers.R for the
# small pieces. (The older v2.4 location model, which pamline's pam_species_list() loads
# through TensorFlow, is no longer offered: the bundled engine has no TensorFlow. A request
# for it is answered with V4.0, so a project that used it keeps working.)
location_has_pamline <- function() exists("pam_species_list", envir = asNamespace("pamline"), inherits = FALSE)

# BirdNET+ Geomodel V4.0 (the app runs it itself, with bridge/geomodel_v4.py in the bundled
# Python, on LiteRT). Its folder in the models
# folder holds the model, its labels and model.json (written last, so it marks a complete copy).
GEOMODEL_V4_DIR <- "birdnet-geomodel-v4.0"
geomodel_v4_dir <- function() global_model_dir(GEOMODEL_V4_DIR)
geomodel_v4_model_file <- function() file.path(geomodel_v4_dir(), "geomodel-v4.0-fp32.tflite")
geomodel_v4_ready <- function() {
  d <- geomodel_v4_dir()
  file.exists(file.path(d, "model.json")) && file.exists(geomodel_v4_model_file()) && file.exists(file.path(d, "labels.txt"))
}

# The location models the card offers, for the state event (one: the Geomodel V4.0).
location_models <- function() {
  list(list(id = "v4.0", label = "BirdNET Geomodel V4.0", ready = geomodel_v4_ready(), mb = 36, available = TRUE))
}

# The bundled Python's path, or NULL.
bundled_python <- function() {
  runtime <- if (length(job$runtime) == 1 && nzchar(job$runtime)) job$runtime else Sys.getenv("CONDA_PREFIX")
  python <- if (.Platform$OS.type == "windows") file.path(runtime, "python.exe") else file.path(runtime, "bin", "python")
  if (nzchar(runtime) && file.exists(python)) python else NULL
}

# Months (1-12) as the weeks of the geomodel (48 a year, four per month); NULL = the whole year.
location_weeks <- function(months) {
  months <- unique(as.integer(unlist(months)))
  months <- months[!is.na(months) & months >= 1L & months <= 12L]
  if (!length(months)) return(NULL)
  sort(unique(as.integer(outer(1:4, (months - 1L) * 4L, "+"))))
}

# The species names of the detection model, to check the list against.
location_labels_file <- function(cfg) {
  bc <- cfg$birdnet
  if (identical(bc$model, "birdnet_v2.4")) {
    return(file.path(pd_norm(bc$model_dir %||% global_model_dir()), "labels", paste0(bc$lang %||% "en_us", ".txt")))
  }
  if (identical(bc$model, "birdnet_v3.0")) {   # written by the app after the download (write_v3_labels.py)
    return(pd_v3_labels_path(pd_norm(bc$model_dir %||% global_model_dir(BIRDNET_V3_DIR)), bc$lang %||% "en_us"))
  }
  if (!is.null(bc$labels_file)) return(pd_norm(bc$labels_file))
  if (!is.null(bc$model_dir) && !is.null(bc$classifier_name)) {
    return(file.path(pd_norm(bc$model_dir), paste0(bc$classifier_name, "_Labels.txt")))
  }
  NULL
}

# Absolute path of processing.species_list_file (relative paths are from the project folder).
location_list_path <- function(cfg) {
  p <- cfg$processing$species_list_file
  if (is.null(p) || length(p) != 1L || is.na(p) || !nzchar(p)) return(NULL)
  if (fs::is_absolute_path(p)) as.character(p) else as.character(fs::path(cfg$paths$project_root, p))
}

location_list_count <- function(cfg) {
  p <- location_list_path(cfg)
  if (is.null(p) || !file.exists(p) || !location_has_pamline()) return(NA_integer_)
  reader <- get("pam_read_species_list_file", envir = asNamespace("pamline"))
  tryCatch(length(reader(p)), error = function(e) NA_integer_)
}

job_location_state <- function(cfg) {
  places <- tryCatch(suppressWarnings(loc_places(pamline::pam_read_deployments(cfg))), error = function(e) NULL)
  pts <- if (is.null(places)) data.frame(latitude = numeric(), longitude = numeric()) else places$points
  list_path <- location_list_path(cfg)
  pd_emit("location_state",
          available = TRUE,                      # the V4.0 model needs only the bundled Python
          models = location_models(),
          model_ready = geomodel_v4_ready(), model_dir = geomodel_v4_dir(), model_mb = 36,
          n_places = nrow(pts), places_dropped = places$dropped %||% 0L, n_rows = places$n_rows %||% 0L,
          center_lat = if (nrow(pts)) round(mean(pts$latitude), 2) else NULL,
          center_lon = if (nrow(pts)) round(mean(pts$longitude), 2) else NULL,
          months = I(loc_months_of_range(cfg$processing$date_range) %||% integer()),
          list_file = cfg$processing$species_list_file, list_exists = !is.null(list_path) && file.exists(list_path),
          n_list = location_list_count(cfg), n_whitelist = length(unlist(cfg$processing$species_whitelist)))
  list(status = "ok")
}

# Download the Geomodel V4.0 with a progress bar (download_location_model.py, run in
# the bundled Python; it resumes after a dropped connection).
job_location_download <- function(cfg) {
  python <- bundled_python()
  if (is.null(python)) return(list(status = "failed", message = "The bundled Python was not found."))
  problem <- NULL
  relay <- function(line, proc) {
    cat(line, "\n", sep = "")                      # progress lines already use the app's protocol
    flush(stdout())
    if (grepl('"type": "download_failed"', line, fixed = TRUE)) {
      problem <<- tryCatch(jsonlite::fromJSON(sub("^@@PAM ", "", line))$message, error = function(e) line)
    }
  }
  args <- c("-u", file.path(bridge_dir, "download_location_model.py"), "--dest", geomodel_v4_dir())
  res <- tryCatch(
    processx::run(python, args, error_on_status = FALSE, stderr_to_stdout = TRUE,
                  stdout_line_callback = relay, echo_cmd = FALSE),
    error = function(e) list(status = 1L, error = conditionMessage(e)))
  if (!identical(res$status, 0L)) {
    return(list(status = "failed", message = problem %||% res$error %||% "The location model could not be downloaded."))
  }
  job_location_state(cfg)
}

job_location_find <- function(cfg) {
  l <- job$location %||% list()
  threshold <- suppressWarnings(as.numeric(l$threshold %||% 0.1))
  if (length(threshold) != 1L || is.na(threshold) || threshold < 0 || threshold > 1) {
    return(list(status = "failed", message = "The threshold must be a number from 0 to 1."))
  }
  months <- as.integer(unlist(l$months)); months <- if (length(months)) months else NULL
  lat <- lon <- NULL
  if (identical(l$mode, "place")) {
    lat <- suppressWarnings(as.numeric(l$latitude)); lon <- suppressWarnings(as.numeric(l$longitude))
    if (length(lat) != 1L || length(lon) != 1L || is.na(lat) || is.na(lon)) {
      return(list(status = "failed", message = "Enter a latitude and a longitude."))
    }
  }
  location_find_v4(cfg, l, threshold)
}

# The species of the study area from the BirdNET+ Geomodel V4.0: bridge/geomodel_v4.py runs
# the model (all 48 weeks for the whole year), then the species are put into the names of the
# detection model (see location_helpers.R) so that Process, which compares names, matches them.
# The card gets only the species the detection model can detect, and how many were left out.
location_find_v4 <- function(cfg, l, threshold) {
  if (!geomodel_v4_ready()) {
    return(list(status = "failed", message = "The BirdNET Geomodel V4.0 is not downloaded yet. Use \"Download the location model\" first."))
  }
  python <- bundled_python()
  if (is.null(python)) return(list(status = "failed", message = "The bundled Python was not found."))

  if (identical(l$mode, "place")) {
    pts <- data.frame(latitude = round(as.numeric(l$latitude), 2), longitude = round(as.numeric(l$longitude), 2))
    if (abs(pts$latitude) > 90 || abs(pts$longitude) > 180) {
      return(list(status = "failed", message = "The latitude must be from -90 to 90 and the longitude from -180 to 180."))
    }
  } else {
    dep <- tryCatch(suppressWarnings(pamline::pam_read_deployments(cfg)), error = function(e) NULL)
    pts <- if (is.null(dep)) NULL else loc_places(dep)$points
    if (is.null(pts) || !nrow(pts)) {
      return(list(status = "failed", message = "There are no usable places (latitude and longitude) in the deployment sheet."))
    }
  }
  weeks <- location_weeks(l$months)
  pd_emit("stage", stage = "location", label = "Finding the species")

  pts_file <- tempfile(fileext = ".csv"); out_file <- tempfile(fileext = ".csv")
  on.exit(unlink(c(pts_file, out_file)), add = TRUE)
  utils::write.csv(pts, pts_file, row.names = FALSE)
  args <- c("-u", file.path(bridge_dir, "geomodel_v4.py"), "--model-file", geomodel_v4_model_file(),
            "--labels-file", file.path(geomodel_v4_dir(), "labels.txt"), "--points-file", pts_file,
            "--weeks", paste(weeks, collapse = ","), "--threshold", format(threshold, scientific = FALSE),
            "--out", out_file)
  res <- tryCatch(processx::run(python, args, error_on_status = FALSE, stderr_to_stdout = TRUE, echo_cmd = FALSE),
                  error = function(e) list(status = 1L, stdout = conditionMessage(e)))
  if (!identical(res$status, 0L) || !file.exists(out_file)) {
    out <- strsplit(res$stdout %||% "", "\n", fixed = TRUE)[[1]]
    problem <- grep("^error:", out, value = TRUE)
    return(list(status = "failed", message = paste("The geomodel could not be run.",
                if (length(problem)) paste(problem, collapse = "\n") else paste(utils::tail(out, 6L), collapse = "\n"))))
  }
  found <- utils::read.csv(out_file, stringsAsFactors = FALSE, fileEncoding = "UTF-8",
                           colClasses = c(birdnet_id = "character", scientific_name = "character", common_name = "character"))
  found$common_name[!nzchar(found$common_name)] <- NA_character_

  det <- loc_read_labels(location_labels_file(cfg))
  known <- !is.null(det)
  aliases <- loc_read_aliases(file.path(bridge_dir, "data", "birdnet_taxonomy_aliases.csv"))
  if (known && !nrow(aliases)) {
    # without the former names about 300 species would not be matched and Process would remove their detections
    return(list(status = "failed", message = "The table of former species names (bridge/data/birdnet_taxonomy_aliases.csv) was not found. Reinstall pamline Desktop."))
  }
  cross <- if (known) loc_v4_crosswalk(det, loc_read_v4_labels(file.path(geomodel_v4_dir(), "labels.txt")), aliases) else NULL
  rows <- loc_v4_rows(found, cross)
  n_not_in_model <- if (known) sum(!rows$in_model) else NA_integer_
  if (known) rows <- rows[rows$in_model, , drop = FALSE]
  rows$probability <- round(rows$probability, 4)
  rows <- rows[, c("scientific_name", "common_name", "probability", "n_points", "birdnet_id", "v4_scientific_name"), drop = FALSE]
  # species of the detection model that the geomodel does not know: the list can never hold them
  unmatched <- if (known) cross$scientific[is.na(cross$how)] else character()
  pd_emit("location_species", rows = rows, model = "v4.0", n_places = nrow(pts), weeks = I(weeks %||% integer()),
          threshold = threshold, mode = l$mode %||% "sites", model_downloaded = FALSE,
          labels_read = known, n_match = if (known) nrow(rows) else NA_integer_, not_in_model = I(character()),
          n_found = nrow(found), n_not_in_model = n_not_in_model,
          n_unmatched = length(unmatched), unmatched = I(utils::head(unmatched, 30L)))
  list(status = "ok")
}

# Write the species the user kept (metadata/species_list.csv and .json). The app then
# sets processing.species_list_file to the path returned here.
job_location_apply <- function(cfg) {
  l <- job$location %||% list()
  rows <- l$rows
  if (!is.data.frame(rows)) rows <- tryCatch(data.table::rbindlist(lapply(rows, as.data.frame), fill = TRUE), error = function(e) NULL)
  if (is.null(rows) || !nrow(rows) || !"scientific_name" %in% names(rows)) {
    return(list(status = "failed", message = "Choose at least one species."))
  }
  params <- list(mode = l$mode %||% "sites", latitude = l$latitude %||% NA, longitude = l$longitude %||% NA,
                 months = I(as.integer(unlist(l$months))), threshold = l$threshold %||% 0.1)
  # the model version and file format are recorded so the result can be reproduced (BirdNET's acceptable use policy asks for it)
  meta <- tryCatch(jsonlite::read_json(file.path(geomodel_v4_dir(), "model.json")), error = function(e) list())
  params <- c(params, list(model = "BirdNET+ Geomodel V4.0 (FP32 TFLite)", model_version = "4.0",
                           model_sha256 = meta$sha256, source = meta$source,
                           weeks = if (length(unlist(l$months))) "chosen months" else "all 48 weeks, highest score",
                           names_matched_to = "the detection model's species list, by scientific name, former name (BirdNET+ Taxonomy v0.5) or common name"))
  csv <- loc_write_list(rows, params, cfg$paths$metadata)
  pd_emit("location_applied", file = csv, config_value = loc_rel_path(csv, cfg$paths$project_root), n = nrow(rows))
  list(status = "ok")
}

# ---- Workflow C (Training): annotation tables and training clips ----------
# The boxes live in <project>/training/label_project/annotations.csv, the same file
# pamline's pam_label_app() reads and writes, so the app and R can be used in turn.

tr_project_dirs <- function(cfg) tr_dirs(cfg$paths$project_root %||% getwd(), job$label)

tr_load <- function(path) {
  if (!file.exists(path)) return(pam_label_table())
  pam_label_table(data.table::fread(path, encoding = "UTF-8", colClasses = "character"))
}

tr_save <- function(tbl, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  tmp <- paste0(path, ".tmp")
  pam_label_write(tbl, tmp, format = "csv")
  if (!file.rename(tmp, path)) {
    unlink(tmp)
    stop("Could not replace ", path, call. = FALSE)
  }
  invisible(path)
}

emit_label_state <- function(cfg, d = tr_project_dirs(cfg)) {
  tbl <- tr_load(d$annotations)
  s <- pam_label_summary(tbl)
  chk <- if (nrow(tbl)) tryCatch(pam_label_check(tbl), error = function(e) NULL) else NULL
  issues <- if (is.data.frame(chk)) chk else chk$issues
  pd_emit("label_state", dirs = d, exists = file.exists(d$annotations), n = nrow(tbl),
          n_files = length(unique(stats::na.omit(tbl$file))),
          by_species = tr_rows(s$by_species), by_file = tr_rows(s$by_file),
          issues = tr_rows(issues), n_issues = NROW(issues),
          audio_dir = tr_session_audio_dir(d$label_dir),
          complete = I(tr_session_done(d$label_dir)),
          clips_manifest = file.exists(file.path(d$clips, "manifest.csv")))
}

job_label_state <- function(cfg) {
  emit_label_state(cfg)
  # Names suggested on the Label step: the project's model labels (as on Validate and Recall), then
  # the stock BirdNET v2.4 list. A training project often has no model of its own yet, so the stock
  # list (bundled with the engine) keeps the suggestions working.
  lab <- tryCatch(model_labels_info(cfg), error = function(e) list(labels = character(), file = ""))
  lang <- as.character(cfg$birdnet$lang %||% "en_us")
  stock_dir <- tryCatch(global_model_dir(), error = function(e) NULL)
  stock <- character()
  if (!is.null(stock_dir)) {
    for (f in unique(file.path(stock_dir, "labels", paste0(c(lang, "en_us"), ".txt")))) {
      stock <- loc_label_lines(f)
      if (length(stock)) break
    }
  }
  # the species list the user chose (first), and the geomodel V4.0 list when it is downloaded (it
  # names many more species than the v2.4 detection model)
  user_file <- tr_get(job$label, "species_file", "")
  user <- tr_species_file_labels(user_file)
  geo_file <- tryCatch(file.path(geomodel_v4_dir(), "labels.txt"), error = function(e) "")
  geo <- tr_species_file_labels(geo_file)
  labels <- unique(c(user, lab$labels, stock, geo))
  pd_emit("label_species", labels = I(labels), n = length(labels), file = lab$file,
          n_user = length(user), user_file = as.character(user_file), user_ok = !nzchar(user_file) || length(user) > 0L,
          n_model = length(lab$labels), n_stock = length(stock), n_geo = length(geo))
  list(status = "ok")
}

# Read a table from other software (Raven, Audacity, CSV) and add it to the project's boxes.
job_label_import <- function(cfg) {
  l <- job$label %||% list()
  path <- tr_get(l, "path")
  if (is.null(path) || !file.exists(path)) return(list(status = "failed", message = "Choose a table file to import."))
  d <- tr_project_dirs(cfg)
  fmt <- tr_get(l, "format")
  audio_dir <- tr_get(l, "audio_dir")
  if (!is.null(audio_dir) && !dir.exists(audio_dir)) audio_dir <- NULL
  new <- pam_label_read(path, format = fmt, audio_dir = audio_dir)
  rep <- attr(new, "import_report") %||% list()
  mode <- tr_choice(l, "mode", c("merge", "replace"), "merge")
  if (!isTRUE(l$preview)) {
    tr_save(pam_label_merge(tr_load(d$annotations), new, mode = mode), d$annotations)
  }
  pd_emit("label_imported", path = path, format = rep$format %||% fmt, rows_read = rep$rows_read %||% nrow(new),
          n_flagged = rep$n_flagged %||% 0L, flags = tr_rows(rep$flags, 100L),
          unmatched_files = I(utils::head(as.character(rep$unmatched_files %||% character()), 50L)),
          preview = tr_rows(new, 20L), saved = !isTRUE(l$preview), mode = mode)
  emit_label_state(cfg, d)
  list(status = "ok")
}

# Rename labels, or merge several into one (fixes typos such as "Malabar Grey Hornbill3").
# The file before the change is kept in label_project/backups/.
job_label_rename <- function(cfg) {
  l <- job$label %||% list()
  d <- tr_project_dirs(cfg)
  if (!file.exists(d$annotations)) return(list(status = "failed", message = "There are no boxes yet."))
  tbl <- tr_load(d$annotations)
  res <- tryCatch(tr_rename_labels(tbl, unlist(l$from), l$to), error = function(e) e)
  if (inherits(res, "error")) return(list(status = "failed", message = conditionMessage(res)))
  if (res$n > 0L) {
    bdir <- file.path(d$label_dir, "backups")
    dir.create(bdir, recursive = TRUE, showWarnings = FALSE)
    backup <- file.path(bdir, paste0("annotations.", format(Sys.time(), "%Y%m%d-%H%M%S"), ".csv"))
    file.copy(d$annotations, backup)
    tr_save(res$tbl, d$annotations)
  }
  pd_emit("label_renamed", n = res$n, to = trimws(l$to), from = I(as.character(unlist(l$from))))
  emit_label_state(cfg, d)
  list(status = "ok")
}

# Write the project's boxes as Raven, Audacity or CSV.
job_label_export <- function(cfg) {
  l <- job$label %||% list()
  d <- tr_project_dirs(cfg)
  tbl <- tr_load(d$annotations)
  if (!nrow(tbl)) return(list(status = "failed", message = "There are no boxes to export yet."))
  fmt <- tr_choice(l, "format", c("raven", "audacity", "csv"), "raven")
  by_file <- tr_flag(l, "by_file", FALSE)
  target <- tr_get(l, "path", tr_export_target(d$label_dir, fmt, by_file))
  files <- pam_label_write(tbl, target, format = fmt, by_file = by_file)
  pd_emit("label_exported", format = fmt, files = I(as.character(files)))
  list(status = "ok")
}

# Plan (dry run) or cut the training clips with pam_label_clips().
job_label_clips <- function(cfg, dry_run) {
  d <- tr_project_dirs(cfg)
  if (!file.exists(d$annotations)) return(list(status = "failed", message = "There are no boxes yet: label recordings or import a table first."))
  args <- tryCatch(tr_clips_args(job$label, dry_run = dry_run), error = function(e) e)
  if (inherits(args, "error")) return(list(status = "failed", message = conditionMessage(args)))
  audio_dir <- tr_get(job$label, "audio_dir", tr_session_audio_dir(d$label_dir))
  if (is.null(audio_dir) || !dir.exists(audio_dir)) {
    return(list(status = "failed", message = "Choose the folder that holds the recordings."))
  }
  pd_emit("stage", stage = "clips", label = if (dry_run) "Planning clips" else "Cutting clips")
  res <- with_log_events(do.call(pam_label_clips, c(list(annotations = tr_load(d$annotations), audio_dir = audio_dir,
                                                       out_dir = d$clips, test_dir = d$test, quiet = FALSE), args)))
  status <- table(factor(res$clips$status %||% character(), levels = c("created", "existing", "failed")))
  tc <- res$train_check
  pd_emit("clips_plan", dry_run = dry_run, out_dir = res$out_dir, test_dir = res$test_dir,
          summary = tr_rows(res$summary), skipped = tr_rows(res$skipped), n_skipped = NROW(res$skipped),
          n_clips = NROW(res$clips), created = status[["created"]], existing = status[["existing"]], failed = status[["failed"]],
          train_check = if (is.null(tc)) NULL else list(ok = isTRUE(tc$ok), classes = tr_rows(tc$classes), issues = I(as.character(tc$issues))))
  if (!dry_run && status[["failed"]] > 0L) {
    return(list(status = "failed", message = sprintf("%d clip(s) could not be cut. See the log.", status[["failed"]])))
  }
  list(status = "ok")
}

# ---- Workflow C (Training): the Train step ------------------------------------
# BirdNET-Analyzer's trainer runs in its own Python environment, made once with uv when the
# user asks (it downloads about 1 GB). A run uses pamline's own pieces: pam_train_plan() checks
# everything and builds the command, pam_job_*() runs it without blocking R (so progress can be
# reported while it trains) and pam_train_finish() writes the run record, as pam_birdnet_train() does.
tr_pam <- function(name) get(name, envir = asNamespace("pamline"))

train_env_dir <- function() tr_train_env_dir(job$models_dir, tr_pam("pam_birdnet_env_dir")("training"))
train_models_dir <- function(cfg) file.path(tr_project_dirs(cfg)$root, "models")

train_env_info <- function() {
  envdir <- train_env_dir()
  ready <- file.exists(tr_pam("pam_birdnet_train_bin")(envdir))
  version <- NA_character_
  if (ready) {
    py <- tr_pam("pam_birdnet_python_path")(envdir)
    out <- tryCatch(processx::run(py, c("-c", "import importlib.metadata as m; print(m.version('birdnet-analyzer'))"),
                                  error_on_status = FALSE, timeout = 60)$stdout, error = function(e) "")
    v <- trimws(strsplit(out, "\n", fixed = TRUE)[[1]])
    v <- v[grepl("^[0-9]", v)]
    if (length(v)) version <- v[length(v)]
  }
  uv <- tr_pam("pam_find_uv")()
  list(dir = envdir, exists = dir.exists(envdir), ready = ready, version = version,
       model_ready = ready && analyzer_model_ready(envdir), model_mb = 125,
       uv = !is.na(uv), uv_path = if (is.na(uv)) NULL else uv)
}

# BirdNET-Analyzer 3.0 trains on top of a BirdNET base model, which the `birdnet` package in the
# environment downloads (from Zenodo) into its own app data folder the first time. pamline
# trains on the 2.4 model (--birdnet 2.4, about 125 MB). The app fetches it during setup with
# train_base_model.py, which uses that same downloader with a progress callback, so the
# download shows a percentage and the trainer finds the model where it looks for it.
analyzer_base_model <- function(envdir, fetch = FALSE) {
  py <- tr_pam("pam_birdnet_python_path")(envdir)
  if (!file.exists(py)) return(list(ok = FALSE, problem = "The training environment is not set up."))
  problem <- NULL
  relay <- function(line, proc) {
    if (!fetch) return(invisible())
    cat(line, "\n", sep = "")                       # progress lines already use the app's protocol
    flush(stdout())
    if (grepl('"type": "download_failed"', line, fixed = TRUE)) {
      problem <<- tryCatch(jsonlite::fromJSON(sub("^@@PAM ", "", line))$message, error = function(e) line)
    }
  }
  res <- tryCatch(
    processx::run(py, c("-u", file.path(bridge_dir, "train_base_model.py"), if (fetch) "--fetch" else "--check"),
                  error_on_status = FALSE, stderr_to_stdout = TRUE, stdout_line_callback = relay, echo_cmd = FALSE,
                  timeout = if (fetch) Inf else 120),
    error = function(e) list(status = 127L))
  list(ok = identical(res$status, 0L), problem = problem)
}
analyzer_model_ready <- function(envdir) analyzer_base_model(envdir)$ok

# Download the base model; stops with a message when it fails.
fetch_analyzer_model <- function(envdir) {
  res <- analyzer_base_model(envdir, fetch = TRUE)
  if (!res$ok) stop(res$problem %||% "BirdNET's base model could not be downloaded.", call. = FALSE)
  invisible(TRUE)
}

# The training folder (the Clips step's by default) and the test folder (used when it holds clips).
train_folders <- function(cfg) {
  tr <- job$train %||% list()
  d <- tr_project_dirs(cfg)
  data_dir <- tr_get(tr, "data_dir", d$clips)
  test_dir <- tr_get(tr, "test_dir", d$test)
  has_test <- dir.exists(test_dir) && length(list.dirs(test_dir, recursive = FALSE)) > 0L
  list(data_dir = data_dir, test_dir = test_dir, has_test = has_test, models_dir = train_models_dir(cfg))
}

job_train_state <- function(cfg) {
  f <- train_folders(cfg)
  prep <- if (dir.exists(f$data_dir)) {
    tryCatch(pamline::pam_birdnet_train_prepare(f$data_dir, quiet = TRUE), error = function(e) list(error = conditionMessage(e)))
  } else NULL
  bc <- cfg$birdnet
  in_use <- if (!is.null(bc$model_dir) && !is.null(bc$classifier_name)) {
    md <- bc$model_dir
    if (!fs::is_absolute_path(md)) md <- file.path(cfg$paths$project_root, md)
    file.path(pd_norm(md), sub("\\.tflite$", "", bc$classifier_name, ignore.case = TRUE))
  } else NULL
  pd_emit("train_state", env = train_env_info(),
          data_dir = f$data_dir, test_dir = f$test_dir, has_test = f$has_test, data_exists = dir.exists(f$data_dir),
          dataset = if (is.null(prep)) NULL else list(ok = isTRUE(prep$ok), error = prep$error,
                                                      classes = tr_rows(prep$classes, 500L), issues = I(as.character(prep$issues))),
          models_dir = f$models_dir, models = tr_models_list(f$models_dir), caches = tr_caches_list(f$models_dir),
          in_use = in_use)
  list(status = "ok")
}

# The BirdNET-Analyzer version the app installs: pamline's training options are written for it
# (pam_train_param_spec()), and another Analyzer may name its options differently. The train
# extra brings Optuna, for autotune.
TRAIN_PACKAGES <- "birdnet-analyzer[train]==3.0.0"

# Run uv; its messages go to the log. Stops with a clear message when it fails.
run_uv <- function(uv, args, what) {
  res <- tryCatch(
    processx::run(uv, args, error_on_status = FALSE, stderr_to_stdout = TRUE, echo_cmd = FALSE,
                  env = c("current", UV_NO_PROGRESS = "1"),
                  stdout_line_callback = function(line, proc) {
                    if (nzchar(trimws(line))) pd_emit("log", level = "INFO", stage = "train_setup", text = line)
                  }),
    error = function(e) list(status = 127L, stdout = conditionMessage(e)))
  if (!identical(res$status, 0L)) stop(sprintf("uv failed while %s (exit status %s). See the log.", what, res$status), call. = FALSE)
  invisible(res)
}

# Make (or remake) the training environment, in the folder and with the Python version of
# pamline's pam_birdnet_setup("training") plan. The steps are done here, not by
# pam_birdnet_setup() itself, so the download can show a percentage: uv works out the exact
# packages and their sizes (pylock.toml), fetch_wheels.py downloads them with one progress bar
# (and carries on after a stop), then uv installs them without going online again.
job_train_setup <- function(cfg) {
  info <- train_env_info()
  if (!info$uv) {
    return(list(status = "failed", message = "uv, the tool that builds the training environment, was not found. Update the app's runtime (pixi install), or install uv."))
  }
  python <- bundled_python()
  if (is.null(python)) return(list(status = "failed", message = "The bundled Python was not found."))
  plan <- pamline::pam_birdnet_setup("training", packages = TRAIN_PACKAGES, envdir = info$dir, dry_run = TRUE)
  recreate <- isTRUE((job$train %||% list())$recreate)
  model_only <- isTRUE((job$train %||% list())$model_only) && info$ready
  wheels <- file.path(dirname(info$dir), "downloads", "birdnet-training")
  phase <- function(p) pd_emit("setup_phase", phase = p)
  pd_emit("stage", stage = "train_setup", label = "Setting up the training environment", run_dir = info$dir)

  problem <- NULL
  err <- if (model_only) NULL else tryCatch({
    if (recreate || (dir.exists(info$dir) && !file.exists(plan$python))) {
      phase("python")
      run_uv(info$uv_path, c("venv", "--clear", "--python", plan$python_version, info$dir), "creating the environment")
    } else if (!file.exists(plan$python)) {
      phase("python")
      run_uv(info$uv_path, c("venv", "--python", plan$python_version, info$dir), "creating the environment")
    }
    phase("resolve")
    req <- tempfile(fileext = ".in")
    writeLines(plan$packages, req)
    lock <- file.path(tempdir(), "pylock.toml")
    run_uv(info$uv_path, c("pip", "compile", req, "--python", plan$python, "--format", "pylock.toml", "-o", lock, "--quiet"),
           "working out the packages")
    phase("download")
    relay <- function(line, proc) {
      cat(line, "\n", sep = "")                     # progress lines already use the app's protocol
      flush(stdout())
      if (grepl('"type": "download_failed"', line, fixed = TRUE)) {
        problem <<- tryCatch(jsonlite::fromJSON(sub("^@@PAM ", "", line))$message, error = function(e) line)
      }
    }
    res <- processx::run(python, c("-u", file.path(bridge_dir, "fetch_wheels.py"), "--pylock", lock, "--dest", wheels),
                         error_on_status = FALSE, stderr_to_stdout = TRUE, stdout_line_callback = relay, echo_cmd = FALSE)
    if (!identical(res$status, 0L)) stop(problem %||% "The packages could not be downloaded.", call. = FALSE)
    phase("install")
    run_uv(info$uv_path, c("pip", "install", "--python", plan$python, "--no-index", "--find-links", wheels, plan$packages),
           "installing the packages")
    NULL
  }, error = function(e) conditionMessage(e))
  if (!is.null(err)) return(list(status = "failed", message = paste("The training environment could not be made.", err)))
  phase("check")
  if (!file.exists(tr_pam("pam_birdnet_train_bin")(info$dir))) {
    return(list(status = "failed", message = "The environment was made, but birdnet-train is missing from it. Try again with \"Set up again\"."))
  }
  unlink(wheels, recursive = TRUE)                   # installed: the downloads are not needed any more
  if (!analyzer_model_ready(info$dir)) {
    phase("model")
    err <- tryCatch({ fetch_analyzer_model(info$dir); NULL }, error = function(e) conditionMessage(e))
    if (!is.null(err)) return(list(status = "failed", message = paste("BirdNET's base model (125 MB) could not be set up.", err)))
  }
  job_train_state(cfg)
}

# One trained model in detail: scores per epoch, the test evaluation per class and its files.
emit_train_model <- function(output) {
  run <- tryCatch(yaml::read_yaml(paste0(output, "_run.yml")), error = function(e) NULL)
  metric <- if (identical(run$params$autotune_metric, "val_AUROC")) "val_AUROC" else "val_AUPRC"
  metrics <- tryCatch(pamline::pam_birdnet_train_metrics(paste0(output, "_train.log"), metric), error = function(e) NULL)
  ev <- tryCatch(tr_pam("pam_train_read_evaluation")(output), error = function(e) NULL)
  files <- c(model = ".tflite", labels = "_Labels.txt", params = ".birdnet.train-params.csv", log = "_train.log",
             evaluation = "_evaluation.csv", record = "_run.yml")
  pd_emit("train_model", output = output, name = basename(output), dir = dirname(output),
          files = lapply(files, function(s) { p <- paste0(output, s); if (file.exists(p)) p else NULL }),
          history = tr_rows(metrics$history, 2000L), best = metrics$best,
          n_train = metrics$n_train, n_val = metrics$n_val, n_labels = metrics$n_labels,
          evaluated_on = metrics$evaluated_on,
          overall = if (is.null(ev$overall)) NULL else as.list(ev$overall),
          classes = tr_rows(ev$classes, 1000L),
          finished = run$finished, elapsed_min = run$elapsed_min, exit_status = run$exit_status,
          params = run$params, data_dir = run$data_dir, test_data = run$test_data, cache_mode = run$cache_mode)
}

job_train_results <- function(cfg) {
  output <- tr_get(job$train, "output")
  if (is.null(output)) return(list(status = "failed", message = "Choose a model."))
  emit_train_model(output)
  list(status = "ok")
}

# Progress from the kept trainer lines (and the line being written now).
emit_train_progress <- function(kept, carry, n_classes) {
  text <- paste(c(kept, carry), collapse = "\n")
  p <- tr_pam("pam_train_progress")(text, n_classes)
  m <- tryCatch(tr_pam("pam_train_parse_metrics")(text), error = function(e) NULL)
  pd_emit("train_progress", phase = p$phase, epoch = p$epoch, n_epochs = p$n_epochs,
          classes_done = p$classes_done, n_classes = p$n_classes, download_pct = p$download_pct,
          fraction = round(p$fraction, 4), stopped_early = p$stopped_early,
          history = tr_rows(m$history, 2000L))
}

# One training run (one model); `tr` holds the settings of the Train screen.
train_once <- function(cfg, tr) {
  f <- train_folders(cfg)
  checked <- tryCatch(list(
    name = tr_model_name(tr$name %||% "CustomClassifier"),
    params = tr_train_params(tr$params, tr_pam("pam_train_param_spec")()),
    overwrite = tr_flag(tr, "overwrite", FALSE),
    use_test = tr_flag(tr, "use_test", f$has_test),
    cache = tr_cache_args(tr)), error = function(e) e)
  if (inherits(checked, "error")) return(list(status = "failed", message = conditionMessage(checked)))
  loading_cache <- identical(checked$cache$mode, "load")
  if (!loading_cache && !dir.exists(f$data_dir)) return(list(status = "failed", message = "The training folder was not found. Cut the clips in the Clips step first."))
  if (!analyzer_model_ready(train_env_dir())) {
    return(list(status = "failed", message = "BirdNET's base model is not in the training environment yet. Download it on the Training environment card first."))
  }
  # a cache holds the test clips too (when it was saved with them), so no test folder is passed with one
  test_dir <- if (checked$use_test && f$has_test && !loading_cache) f$test_dir else NULL
  output <- tr_train_output(f$models_dir, checked$name)
  plan <- tryCatch(tr_pam("pam_train_plan")(if (loading_cache) NULL else f$data_dir, output, checked$params, test_data = test_dir,
                                            cache_mode = checked$cache$mode, cache_file = checked$cache$file,
                                            envdir = train_env_dir(), overwrite = checked$overwrite),
                   error = function(e) e)
  if (inherits(plan, "error")) return(list(status = "failed", message = paste(conditionMessage(plan), collapse = " ")))
  n_classes <- if (loading_cache) NA_integer_ else length(list.dirs(f$data_dir, recursive = FALSE))
  pd_emit("stage", stage = "train", label = "Training", run_dir = dirname(output), output = output)
  pd_emit("log", level = "INFO", stage = "train", text = paste("birdnet-train", paste(plan$args, collapse = " ")))

  t0 <- Sys.time()
  jb <- tr_pam("pam_job_start")(plan$bin, plan$args, plan$log_file)
  on.exit({ tr_pam("pam_job_stop")(jb); tr_pam("pam_job_close")(jb) }, add = TRUE)   # Stop or an error ends the trainer too
  kept <- character(); carry <- ""; changed <- TRUE; last <- 0
  take <- function(txt) {
    if (!nzchar(txt)) return(invisible())
    sp <- tr_split_chunk(carry, txt)
    carry <<- sp$carry
    new <- tr_train_keep(sp$lines)
    for (line in new) pd_emit("log", level = if (grepl("Error|Traceback|Exception", line)) "WARN" else "INFO", stage = "train", text = line)
    kept <<- c(kept, new)
    changed <<- TRUE
  }
  while (tr_pam("pam_job_alive")(jb)) {
    take(tr_pam("pam_job_poll")(jb, 1000L))
    now <- as.numeric(Sys.time())
    if (changed && now - last >= 2) {
      emit_train_progress(kept, carry, n_classes)
      changed <- FALSE; last <- now
    }
  }
  take(tr_pam("pam_job_drain")(jb))
  take("\n")
  status <- tr_pam("pam_job_close")(jb)
  emit_train_progress(kept, "", n_classes)
  res <- tr_pam("pam_train_finish")(plan, status, difftime(Sys.time(), t0, units = "mins"), quiet = TRUE)
  if (!is.null(res$cache)) {
    pd_emit("train_cache", mode = plan$cache_mode, file = plan$cache_file, used = isTRUE(res$cache$used),
            mismatch = isTRUE(res$cache$mismatch), missing = isTRUE(res$cache$missing),
            saved = identical(plan$cache_mode, "save") && file.exists(plan$cache_file),
            notes = I(as.character(res$cache$cache_settings)))
  }
  emit_train_model(output)
  if (!identical(res$status, "ok")) {
    tail_lines <- if (file.exists(plan$log_file)) utils::tail(tr_train_keep(readLines(plan$log_file, warn = FALSE)), 4L) else character()
    return(list(status = "failed", output = output,
                message = paste(c(sprintf("Training stopped with exit status %s. The full log is %s.", status, plan$log_file), tail_lines), collapse = "\n")))
  }
  list(status = "ok", output = output, minutes = round(as.numeric(res$elapsed, units = "mins"), 2))
}

# ---- BirdNET worker processes and the speed test ------------------------------
# Leftover workers: an interrupted run or a crash can leave the Python workers of BirdNET running (each holds
# about 260 MB). pam_birdnet_cleanup() finds the ones whose parent process no longer exists and can stop them;
# workers of a run that is still going are never touched. `job$kill` false only looks.
job_birdnet_workers <- function(cfg) {
  kill <- isTRUE(job$kill)
  found <- tryCatch(pamline::pam_birdnet_cleanup(kill = kill, quiet = TRUE), error = function(e) e)
  if (inherits(found, "error")) return(list(status = "failed", message = conditionMessage(found)))
  rows <- pd_orphan_rows(found)
  pd_emit("orphans", stopped_workers = kill, rows = rows, n = length(rows),
          n_killed = sum(vapply(rows, function(r) isTRUE(r$killed), logical(1))))
  list(status = "ok")
}

# The speed test: the same sample of recordings is detected once per worker count
# (pam_birdnet_benchmark()). Each run is a separate detection run (`bench_<time>_w<workers>`) that is deleted
# afterwards, so the project's own detection runs, and the files a resumed run has already done, are never touched.
# A stopped test can leave such folders; the next test removes them first.
job_benchmark <- function(cfg) {
  if (!file.exists(file.path(cfg$paths$metadata, "audio_master.csv"))) {
    return(list(status = "failed", message = "Scan the recordings first (the Scan step): the speed test picks its files from the scan."))
  }
  b <- job$bench %||% list()
  logical <- parallel::detectCores(logical = TRUE)
  checked <- tryCatch(list(workers = pd_benchmark_workers(b$workers, if (is.na(logical)) Inf else logical),
                           n_files = pd_benchmark_files(b$n_files)), error = function(e) e)
  if (inherits(checked, "error")) return(list(status = "failed", message = conditionMessage(checked)))
  for (d in pd_bench_leftovers(cfg$paths$detections)) unlink(d, recursive = TRUE)
  pd_emit("stage", stage = "benchmark", label = "Speed test", run_dir = cfg$paths$logs, already_done = 0L)
  res <- tryCatch(
    with_log_events(pamline::pam_birdnet_benchmark(cfg, workers = checked$workers, n_files = checked$n_files, seed = 1L)),
    error = function(e) e)
  if (inherits(res, "error")) return(list(status = "failed", message = conditionMessage(res)))
  rows <- pd_benchmark_rows(res)
  pd_emit("benchmark", rows = rows, best = pd_benchmark_best(rows), n_files = checked$n_files,
          workers = I(checked$workers), csv = file.path(cfg$paths$logs, "birdnet_benchmark.csv"))
  list(status = "ok")
}

# "Repeat": the same classifier trained several times (each run has its own random validation split and
# starting weights), so the spread of the scores shows how far a single score can be trusted. The runs are
# <name>_run01, <name>_run02, ... as in pamline's pam_birdnet_train_repeat(), each a model of its own. A failed run is
# recorded and does not stop the others; Stop ends the whole repeat.
job_train_run <- function(cfg) {
  tr <- job$train %||% list()
  n <- tryCatch(tr_repeat_count(tr$repeat_n), error = function(e) e)
  if (inherits(n, "error")) return(list(status = "failed", message = conditionMessage(n)))
  if (n == 1L) return(train_once(cfg, tr))
  base <- tryCatch(tr_model_name(tr$name %||% "CustomClassifier"), error = function(e) e)
  if (inherits(base, "error")) return(list(status = "failed", message = conditionMessage(base)))
  names_k <- tryCatch(tr_repeat_names(base, n), error = function(e) e)
  if (inherits(names_k, "error")) return(list(status = "failed", message = conditionMessage(names_k)))
  models_dir <- train_folders(cfg)$models_dir
  rows <- list(); last_message <- NULL
  for (k in seq_len(n)) {
    pd_emit("train_repeat", k = k, n = n, name = names_k[k])
    tr_k <- tr; tr_k$name <- names_k[k]
    res <- tryCatch(train_once(cfg, tr_k), error = function(e) list(status = "failed", message = conditionMessage(e)))
    if (!identical(res$status, "ok")) last_message <- res$message
    output <- tr_train_output(models_dir, names_k[k])
    record <- tryCatch(yaml::read_yaml(paste0(output, "_run.yml")), error = function(e) NULL)
    rows[[k]] <- tr_repeat_row(k, output, if (identical(res$status, "ok")) "ok" else "error", record)
    pd_emit("train_repeat_run", row = rows[[k]], message = if (identical(res$status, "ok")) NULL else res$message)
  }
  pd_emit("train_repeat_done", n = n, runs = rows, summary = tr_repeat_summary(rows))
  n_ok <- sum(vapply(rows, function(r) identical(r$status, "ok"), logical(1)))
  if (n_ok == 0L) return(list(status = "failed", message = paste(c(sprintf("None of the %d runs finished.", n), last_message), collapse = "\n")))
  list(status = "ok", minutes = round(sum(vapply(rows, function(r) if (is.na(r$elapsed_min)) 0 else r$elapsed_min, numeric(1))), 2),
       message = if (n_ok < n) sprintf("%d of %d runs finished.", n_ok, n) else NULL)
}

# Turn pamline's log messages into events while `expr` runs.
# Last ERROR line pamline logged, so a failure message can say what went wrong.
pd_state <- new.env()
pd_state$last_error <- NULL

with_log_events <- function(expr, on_batch = NULL) {
  withCallingHandlers(expr, message = function(m) {
    for (line in strsplit(sub("\n$", "", conditionMessage(m)), "\n", fixed = TRUE)[[1]]) {
      if (!nzchar(trimws(line))) next
      parts <- pd_split_log_line(line)
      pd_emit("log", level = parts$level, stage = parts$stage, text = parts$text)
      if (identical(parts$level, "ERROR")) {
        pd_state$last_error <- parts$text
        tryCatch(std_on_error(parts$text), error = function(e) NULL)
      }
      # progress reporting must never be able to stop pamline's own work
      tryCatch({
        p <- pd_parse_log(parts$text)
        if (p$kind == "total") { pd_state$total <- p$n; pd_emit("total", n = p$n + (pd_state$total_offset %||% 0L)) }
        if (p$kind == "batch" && !is.null(on_batch)) on_batch(p)
      }, error = function(e) pd_emit("log", level = "WARN", stage = "app",
                                     text = paste("progress update skipped:", conditionMessage(e))))
    }
    invokeRestart("muffleMessage")
  })
}

# ---- run ------------------------------------------------------------------
pd_emit("started", job = job$job, project = found$root,
        pamline = as.character(utils::packageVersion("pamline")), pid = Sys.getpid())

# Workflow C jobs also write <project>/logs/training_<date>.log (see training_log.R): every message that goes to
# the screen is appended to it. Writing the file can never stop a job.
if (job$job %in% PD_TRAINING_LOG_JOBS) {
  tr_log_file <- tryCatch(pd_training_log_path(cfg$paths$logs), error = function(e) NULL)
  if (!is.null(tr_log_file)) {
    pd_training_log_append(tr_log_file, pd_training_log_line("INFO", job$job, sprintf("job %s started (pamline %s)", job$job, utils::packageVersion("pamline"))))
    pd_emit_screen <- pd_emit
    pd_emit <- function(type, ..., con = stdout()) {
      tryCatch(pd_training_log_append(tr_log_file, pd_training_log_event(type, list(...), job$job)), error = function(e) NULL)
      pd_emit_screen(type, ..., con = con)
    }
  }
}

result <- tryCatch(
  switch(job$job,
         inspect = job_inspect(cfg),
         config_save = job_config_save(cfg),
         config_save_as = job_config_save_as(cfg),
         model_info = job_model_info(cfg),
         model_download = job_model_download(cfg),
         std_state = job_std_state(cfg),
         std_plan = job_std_plan(cfg),
         standardize = job_standardize(cfg),
         scan = job_scan(cfg),
         scan_results = job_scan_results(cfg),
         check_deployments = job_check_deployments(cfg),
         filter_info = job_filter_info(cfg),
         filter = job_filter(cfg),
         detect = job_detect(cfg),
         process = job_process(cfg),
         process_results = job_process_results(cfg),
         validation_state = job_validation_state(cfg),
         validation_draw = job_validation_draw(cfg),
         validation_metrics = job_validation_metrics(cfg),
         validation_preview = job_validation_preview(cfg),
         validation_share = job_validation_share(cfg),
         validation_packs = job_validation_packs(cfg),
         validation_import = job_validation_import(cfg),
         recall_state = job_recall_state(cfg),
         recall_draw = job_recall_draw(cfg),
         recall_report = job_recall_report(cfg),
         calibration_results = job_calibration_results(cfg),
         calibrate = job_calibrate(cfg),
         calibration_apply = job_calibration_apply(cfg),
         activity_state = job_activity_state(cfg),
         activity_run = job_activity_run(cfg),
         export_state = job_export_state(cfg),
         export_run = job_export_run(cfg),
         location_state = job_location_state(cfg),
         location_download = job_location_download(cfg),
         location_find = job_location_find(cfg),
         location_apply = job_location_apply(cfg),
         occupancy_build = job_occupancy_build(cfg),
         occupancy_results = job_occupancy_results(cfg),
         occupancy_fp = job_occupancy_fp(cfg),
         model_input = job_model_input(cfg),
         soundscape = job_soundscape(cfg),
         soundscape_results = job_soundscape_results(cfg),
         soundscape_vis = job_soundscape_vis(cfg),
         report_preview = job_report_preview(cfg),
         report = job_report(cfg),
         label_state = job_label_state(cfg),
         label_import = job_label_import(cfg),
         label_export = job_label_export(cfg),
         label_rename = job_label_rename(cfg),
         label_clips_plan = job_label_clips(cfg, dry_run = TRUE),
         label_clips_run = job_label_clips(cfg, dry_run = FALSE),
         train_state = job_train_state(cfg),
         train_setup = job_train_setup(cfg),
         train_run = job_train_run(cfg),
         train_results = job_train_results(cfg),
         birdnet_workers = job_birdnet_workers(cfg),
         calibration_probabilities = job_calibration_probabilities(cfg),
         calibration_manual = job_calibration_manual(cfg),
         benchmark = job_benchmark(cfg),
         list(status = "failed", message = paste("unknown job:", job$job))),
  error = function(e) list(status = "failed", message = conditionMessage(e)))

if (!identical(result$status, "ok") && !is.null(pd_state$last_error) &&
    grepl("see the log", result$message %||% "", fixed = TRUE)) {
  result$message <- sub("see the log.", paste0("pamline said: ", pd_state$last_error),
                        result$message, fixed = TRUE)
}
do.call(pd_emit, c(list("finished"), result))
quit(status = if (identical(result$status, "ok")) 0L else 1L)
