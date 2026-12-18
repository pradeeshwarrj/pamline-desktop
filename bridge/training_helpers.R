# ---------------------------------------------------------------------
# pamline Desktop: Workflow C (Training), helpers for the Label and Clips steps.
#
# Pure functions (no pamline calls, no printing) so they can be tested alone
# with bridge/tests/test_training_helpers.R. The jobs in run_job.R call
# pamline's own pam_label_*() functions; nothing here re-implements them.
#
# Folder layout inside the open project (all of it can be changed on screen):
#   <project>/training/label_project/annotations.csv   the boxes (same file pam_label_app() uses)
#   <project>/training/clips/                          one folder of clips per label
#   <project>/training/clips_test/                     held-out clips
# ---------------------------------------------------------------------

TR_AUDIO_FORMATS <- c("wav", "flac")

#' A value from a job's `label` list, or a default when missing, empty or NA.
tr_get <- function(x, name, default = NULL) {
  v <- if (is.list(x)) x[[name]] else NULL
  if (is.null(v) || length(v) == 0L) return(default)
  if (length(v) == 1L && (is.na(v) || (is.character(v) && !nzchar(trimws(v))))) return(default)
  v
}

#' The folders of the training workflow for one project.
#' @param project_root The project folder.
#' @param label The job's `label` settings (may be NULL).
tr_dirs <- function(project_root, label = NULL) {
  root <- tr_get(label, "training_dir", file.path(project_root, "training"))
  label_dir <- tr_get(label, "label_dir", file.path(root, "label_project"))
  clips <- tr_get(label, "clips_dir", file.path(root, "clips"))
  test <- tr_get(label, "test_dir", paste0(sub("[/\\\\]+$", "", clips), "_test"))
  list(root = root, label_dir = label_dir,
       annotations = file.path(label_dir, "annotations.csv"),
       clips = clips, test = test)
}

tr_number <- function(x, name, default, min = -Inf, max = Inf) {
  v <- tr_get(x, name, default)
  v <- suppressWarnings(as.numeric(v))
  if (length(v) != 1L || is.na(v) || v < min || v > max) {
    stop(sprintf("%s must be a number from %s to %s.", name, format(min), format(max)), call. = FALSE)
  }
  v
}

tr_choice <- function(x, name, choices, default) {
  v <- as.character(tr_get(x, name, default))
  if (length(v) != 1L || !v %in% choices) {
    stop(sprintf("%s must be one of: %s.", name, paste(choices, collapse = ", ")), call. = FALSE)
  }
  v
}

tr_flag <- function(x, name, default) {
  v <- tr_get(x, name, default)
  if (!is.logical(v) || length(v) != 1L || is.na(v)) stop(sprintf("%s must be true or false.", name), call. = FALSE)
  v
}

#' The arguments for pam_label_clips() from the Clips screen's settings.
#'
#' Only known settings are passed on, each checked, so a typo or a bad value
#' gives a clear message instead of a half-run job. Defaults are the ones of
#' pam_label_clips().
#' @param label The job's `label` settings.
#' @param dry_run TRUE for the plan only.
tr_clips_args <- function(label, dry_run = FALSE) {
  noise <- tr_choice(label, "noise", c("none", "per_file"), "none")
  list(
    mode = tr_choice(label, "mode", c("annotation", "tile"), "annotation"),
    clip_s = tr_number(label, "clip_s", 3, min = 0.5, max = 60),
    merge_gap_s = tr_number(label, "merge_gap_s", 1, min = 0),
    min_overlap_s = tr_number(label, "min_overlap_s", 1, min = 0),
    overlap_s = tr_number(label, "overlap_s", 0, min = 0),
    keep_last = tr_flag(label, "keep_last", FALSE),
    class_name = tr_choice(label, "class_name", c("label", "scientific_common", "scientific", "common"), "label"),
    multi_species = tr_choice(label, "multi_species", c("each", "skip"), "each"),
    noise = noise,
    noise_per_file = tr_number(label, "noise_per_file", 1, min = 0),
    noise_margin_s = tr_number(label, "noise_margin_s", 1, min = 0),
    test_fraction = tr_number(label, "test_fraction", 0, min = 0, max = 0.9),
    seed = tr_number(label, "seed", 1),
    complete_files = tr_files(label, "complete_files"),
    format = tr_choice(label, "format", TR_AUDIO_FORMATS, "wav"),
    mono = tr_flag(label, "mono", TRUE),
    on_existing = tr_choice(label, "on_existing", c("skip", "overwrite", "replace"), "skip"),
    dry_run = isTRUE(dry_run)
  )
}

#' A data frame (or NULL) as a list of rows for the JSON event; at most `n` rows.
tr_rows <- function(df, n = 200L) {
  if (is.null(df) || !NROW(df)) return(list())
  df <- as.data.frame(utils::head(df, n), stringsAsFactors = FALSE)
  rownames(df) <- NULL
  df
}

#' The deepest folder that holds all `paths` (NULL when there are none).
#' pam_label_clips() searches its audio folder recursively, so this one folder finds
#' every recording the label session used.
tr_common_dir <- function(paths) {
  paths <- gsub("\\\\", "/", as.character(paths[!is.na(paths) & nzchar(paths)]))
  if (!length(paths)) return(NULL)
  parts <- strsplit(dirname(paths), "/", fixed = TRUE)
  n <- min(lengths(parts))
  common <- character()
  for (i in seq_len(n)) {
    p <- unique(vapply(parts, `[`, "", i))
    if (length(p) != 1L) break
    common <- c(common, p)
  }
  if (!length(common)) return(NULL)
  out <- paste(common, collapse = "/")
  if (!nzchar(out)) "/" else if (grepl("^[A-Za-z]:$", out)) paste0(out, "/") else out
}

#' Recordings folder of a label session (session.yml written by pam_label_app()), or NULL.
tr_session_audio_dir <- function(label_dir) {
  p <- file.path(label_dir, "session.yml")
  if (!file.exists(p)) return(NULL)
  s <- tryCatch(yaml::read_yaml(p), error = function(e) NULL)
  recs <- if (is.null(s$recordings)) list() else s$recordings
  tr_common_dir(vapply(recs, function(r) if (is.null(r$path)) NA_character_ else as.character(r$path), ""))
}

#' Where an export goes when the user did not choose: a file for Raven and CSV,
#' a folder for Audacity and for one-file-per-recording exports (pam_label_write()'s rule).
tr_export_target <- function(label_dir, format, by_file) {
  dir <- file.path(label_dir, "exports")
  if (format == "audacity" || isTRUE(by_file)) return(file.path(dir, format))
  file.path(dir, paste0("annotations", if (format == "raven") ".selections.txt" else ".csv"))
}

#' A list of file names from the job (NULL when none), for complete_files.
tr_files <- function(x, name) {
  v <- if (is.list(x)) unlist(x[[name]], use.names = FALSE) else NULL
  v <- as.character(v[!is.na(v)])
  v <- trimws(v[nzchar(trimws(v))])
  if (length(v)) unique(v) else NULL
}

#' Recordings marked done (fully labelled) in a label session, by name; character(0) when none.
tr_session_done <- function(label_dir) {
  p <- file.path(label_dir, "session.yml")
  if (!file.exists(p)) return(character())
  s <- tryCatch(yaml::read_yaml(p), error = function(e) NULL)
  recs <- if (is.null(s$recordings)) list() else s$recordings
  done <- vapply(recs, function(r) isTRUE(r$done), logical(1))
  nm <- vapply(recs, function(r) if (is.null(r$name)) NA_character_ else as.character(r$name), "")
  unique(nm[done & !is.na(nm)])
}

#' The label of each box as pam_label_clips() names its class folder (class_name = "label"):
#' the common name, or the scientific name when there is no common name.
tr_box_label <- function(tbl) {
  cn <- trimws(as.character(tbl$common_name))
  sn <- trimws(as.character(tbl$scientific_name))
  ifelse(!is.na(cn) & nzchar(cn), cn, ifelse(!is.na(sn) & nzchar(sn), sn, NA_character_))
}

#' Rename labels, or merge several into one, in an annotation table.
#'
#' Every box whose label (see tr_box_label()) is one of `from` gets the common
#' name `to`. When boxes already labelled `to` carry a scientific name, the
#' renamed boxes take it too, so a merged class stays one species. Nothing
#' else in the table changes.
#' @return A list: `tbl` (the changed table) and `n` (boxes changed).
tr_rename_labels <- function(tbl, from, to) {
  from <- unique(trimws(as.character(from[!is.na(from)])))
  to <- trimws(as.character(to))
  if (!length(from)) stop("Choose at least one label to rename.", call. = FALSE)
  if (length(to) != 1L || is.na(to) || !nzchar(to)) stop("Type the new label.", call. = FALSE)
  lab <- tr_box_label(tbl)
  hit <- !is.na(lab) & lab %in% from
  target <- !is.na(lab) & lab == to & !hit
  sci <- trimws(as.character(tbl$scientific_name[target]))
  sci <- sci[!is.na(sci) & nzchar(sci)]
  tbl$common_name[hit] <- to
  if (length(sci)) tbl$scientific_name[hit] <- names(sort(table(sci), decreasing = TRUE))[1L]
  list(tbl = tbl, n = sum(hit))
}

# ---- Train step ----------------------------------------------------------------
# Trained models go to <project>/training/models/<name>/<name>.tflite (with <name>_Labels.txt,
# _Params.csv, _train.log, _run.yml and, with a test folder, _evaluation.csv next to it).

#' The training environment's folder: next to the app's models folder when the app
#' gave one (shared by all projects), otherwise pamline's own default.
tr_train_env_dir <- function(models_dir, default) {
  if (is.character(models_dir) && length(models_dir) == 1L && !is.na(models_dir) && nzchar(models_dir)) {
    return(file.path(dirname(sub("/+$", "", gsub("\\\\", "/", models_dir))), "venvs", "birdnet-training"))
  }
  default
}

#' A model name that is safe as a file name: letters, numbers, - _ and . (up to 64).
tr_model_name <- function(x) {
  v <- if (is.null(x) || !length(x)) "" else trimws(as.character(x[[1L]]))
  if (is.na(v) || !grepl("^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$", v)) {
    stop("The model name may use letters, numbers, - _ and . (up to 64 characters).", call. = FALSE)
  }
  v
}

#' How many times to train the same classifier ("Repeat" on the Train screen): a whole number from 1 to 10.
tr_repeat_count <- function(x, default = 1L) {
  n <- suppressWarnings(as.integer(if (is.null(x) || !length(x)) default else x[[1L]]))
  if (length(n) != 1L || is.na(n) || n < 1L || n > 10L) stop("Repeat the training 1 to 10 times.", call. = FALSE)
  n
}

#' The names of the models of a repeated training: the name itself for one run, else <name>_run01, <name>_run02, ... as
#' pamline's pam_birdnet_train_repeat() names its runs. Each is a model of its own in the models folder.
tr_repeat_names <- function(name, n) {
  if (n <= 1L) return(name)
  out <- sprintf("%s_run%02d", name, seq_len(n))
  if (any(nchar(out) > 64L)) stop("The model name is too long to add _run01 to it (up to 58 characters).", call. = FALSE)
  out
}

#' One row of the repeat table from a run's record (<output>_run.yml; NULL when the run left none).
tr_repeat_row <- function(k, output, status, record = NULL) {
  num <- function(v) if (is.null(v) || !length(v)) NA_real_ else suppressWarnings(as.numeric(v[[1L]]))
  list(run = as.integer(k), status = status, name = basename(output), output = output,
       auprc = num(record$best$auprc), auroc = num(record$best$auroc), loss = num(record$best$loss),
       best_epoch = num(record$best$epoch), elapsed_min = num(record$elapsed_min))
}

#' Mean, spread and range of the metrics over the runs that finished (as pamline's repeat summary).
#' @param rows rows from tr_repeat_row().
tr_repeat_summary <- function(rows) {
  ok <- Filter(function(r) identical(r$status, "ok") && !is.na(r$auprc), rows)
  lapply(c("auprc", "auroc", "loss"), function(m) {
    x <- vapply(ok, function(r) r[[m]], numeric(1))
    x <- x[!is.na(x)]
    list(metric = m, n = length(x),
         mean = if (length(x)) mean(x) else NA_real_, sd = if (length(x) > 1L) stats::sd(x) else NA_real_,
         min = if (length(x)) min(x) else NA_real_, max = if (length(x)) max(x) else NA_real_)
  })
}

#' Output prefix of a model (as birdnet-train's -o): <models_dir>/<name>/<name>.
tr_train_output <- function(models_dir, name) file.path(models_dir, name, name)

#' The training options for pam_birdnet_train() from the Train screen.
#'
#' Only options in pamline's `spec` (pam_train_param_spec()) are accepted, each
#' checked and typed. An empty value is left out, so the installed Analyzer uses
#' its own default; a switch that is off is left out too.
tr_train_params <- function(x, spec) {
  if (is.null(x) || !length(x)) return(list())
  if (!is.list(x) || is.null(names(x))) stop("The training settings must be named.", call. = FALSE)
  out <- list()
  for (nm in names(x)) {
    s <- spec[[nm]]
    if (is.null(s)) stop(sprintf("Unknown training setting: %s.", nm), call. = FALSE)
    v <- x[[nm]]
    if (is.list(v)) v <- unlist(v, use.names = FALSE)
    if (is.null(v) || !length(v)) next
    if (length(v) != 1L) stop(sprintf("%s must be a single value.", nm), call. = FALSE)
    if (is.na(v) || (is.character(v) && !nzchar(trimws(v)))) next
    v <- switch(s$type,
      lgl = {
        if (!is.logical(v)) stop(sprintf("%s must be true or false.", nm), call. = FALSE)
        if (!v) next
        TRUE
      },
      int = {
        n <- suppressWarnings(as.numeric(v))
        if (is.na(n) || !is.finite(n) || n != round(n)) stop(sprintf("%s must be a whole number.", nm), call. = FALSE)
        as.integer(n)
      },
      dbl = {
        n <- suppressWarnings(as.numeric(v))
        if (is.na(n) || !is.finite(n)) stop(sprintf("%s must be a number.", nm), call. = FALSE)
        n
      },
      chr = {
        v <- trimws(as.character(v))
        if (!is.null(s$choices) && !v %in% s$choices) {
          stop(sprintf("%s must be one of: %s.", nm, paste(s$choices, collapse = ", ")), call. = FALSE)
        }
        v
      },
      stop(sprintf("Unknown kind of setting: %s.", nm), call. = FALSE))
    out[[nm]] <- v
  }
  out
}

#' Split new trainer output into finished lines and the unfinished rest.
#' Progress bars end their lines with a carriage return, so both \r and \n end a line.
tr_split_chunk <- function(carry, txt) {
  all <- paste0(carry, txt)
  parts <- strsplit(all, "[\r\n]", perl = TRUE)[[1L]]
  ends_line <- grepl("[\r\n]$", all)
  if (!length(parts)) return(list(lines = character(), carry = ""))
  if (ends_line) {
    list(lines = parts[nzchar(trimws(parts))], carry = "")
  } else {
    done <- utils::head(parts, -1L)
    list(lines = done[nzchar(trimws(done))], carry = parts[length(parts)])
  }
}

TR_TRAIN_KEEP <- paste(c(
  "Epoch [0-9]+/[0-9]+", "val_AUPRC", "loading '.*':\\s*100%", "Best AUPRC", "Training model",
  "Building model", "Saving model", "Loading training data", "loading from cache", "cache file not found",
  "^Cache: ", "Cache preprocessing", "Downloading", "Training on [0-9]+", "validating on [0-9]+",
  # BirdNET-Analyzer 3.0: the final training, early stopping, evaluation and the saved model
  "Training with a learning rate", "early stopping", "end of the best epoch", "Model Evaluation",
  "The classifier is saved in", "training data cache holds", "Trial [0-9]+ finished",
  "Loaded [0-9]+ training samples", "Using validation metrics", "Evaluat", "Traceback", "Error", "error:",
  "Exception", "No such file", "Killed"), collapse = "|")

#' The lines of trainer output worth keeping: phases, epochs and their scores, the summary and
#' errors. Progress bar updates and TensorFlow start-up messages are left out.
tr_train_keep <- function(lines) {
  lines <- trimws(gsub("\033\\[[0-9;?]*[A-Za-z]", "", lines, perl = TRUE))
  lines <- lines[nzchar(lines) & grepl(TR_TRAIN_KEEP, lines, perl = TRUE)]
  # keep only the epoch's final line, not each step inside it (they lack the validation scores)
  lines[!(grepl("^[0-9]+/[0-9]+\\s", lines) & !grepl("val_", lines, fixed = TRUE))]
}

#' The models trained in a models folder, newest first: one row per run record (<name>_run.yml).
tr_models_list <- function(models_dir) {
  if (!dir.exists(models_dir)) return(list())
  recs <- list.files(models_dir, pattern = "_run\\.yml$", recursive = TRUE, full.names = TRUE)
  rows <- lapply(recs, function(p) {
    r <- tryCatch(yaml::read_yaml(p), error = function(e) NULL)
    if (is.null(r)) return(NULL)
    output <- sub("_run\\.yml$", "", p)
    num <- function(v) if (is.null(v) || !length(v)) NA_real_ else suppressWarnings(as.numeric(v[[1L]]))
    list(name = basename(output), output = output, dir = dirname(output),
         finished = if (is.null(r$finished)) NA_character_ else as.character(r$finished),
         ok = identical(if (is.null(r$exit_status)) NA_integer_ else as.integer(r$exit_status), 0L) && file.exists(paste0(output, ".tflite")),
         has_model = file.exists(paste0(output, ".tflite")),
         elapsed_min = num(r$elapsed_min), best_auprc = num(r$best$auprc), best_auroc = num(r$best$auroc),
         best_epoch = num(r$best$epoch), n_epochs = num(r$best$n_epochs),
         test_auprc = num(r$test$auprc), test_f1 = num(r$test$f1_opt),
         n_labels = num(r$effective$n_labels), best_loss = num(r$best$loss),
         n_train = num(r$effective$n_train), n_val = num(r$effective$n_val),
         # the settings that were set (empty = the Analyzer's own default), to compare runs
         hidden_units = num(r$params$hidden_units), dropout = num(r$params$dropout),
         learning_rate = num(r$params$learning_rate), batch_size = num(r$params$batch_size),
         epochs = num(r$params$epochs),
         cache_mode = if (is.null(r$cache_mode)) NA_character_ else as.character(r$cache_mode[[1L]]),
         cache_file = if (file.exists(paste0(output, "_cache.npz"))) paste0(output, "_cache.npz") else NA_character_)
  })
  rows <- Filter(Negate(is.null), rows)
  if (!length(rows)) return(list())
  rows[order(vapply(rows, function(r) if (is.na(r$finished)) "" else r$finished, ""), decreasing = TRUE)]
}

#' The training data cache for a run: NULL (off), "save" (keep the processed clips next to the
#' model, <output>_cache.npz) or "load" (train on a cache file instead of the clips folder; the
#' file must exist and end in .npz). Returns list(mode, file); file is NULL for "save" (pamline's
#' default name) and when the cache is off.
tr_cache_args <- function(x) {
  mode <- tr_choice(x, "cache_mode", c("off", "save", "load"), "off")
  if (identical(mode, "off")) return(list(mode = NULL, file = NULL))
  if (identical(mode, "save")) return(list(mode = "save", file = NULL))
  file <- tr_get(x, "cache_file", NULL)
  if (is.null(file) || !nzchar(file)) stop("Choose the cache file to train on.", call. = FALSE)
  if (!grepl("\\.npz$", file, ignore.case = TRUE)) stop("A training data cache is a .npz file.", call. = FALSE)
  if (!file.exists(file)) stop(sprintf("Cache file not found: %s", file), call. = FALSE)
  list(mode = "load", file = file)
}

#' Training data caches in a models folder (any *.npz, newest first): path, the model folder
#' it is in, size in MB and when it was written.
tr_caches_list <- function(models_dir) {
  if (!dir.exists(models_dir)) return(list())
  f <- list.files(models_dir, pattern = "\\.npz$", recursive = TRUE, full.names = TRUE, ignore.case = TRUE)
  if (!length(f)) return(list())
  info <- file.info(f)
  f <- f[order(info$mtime, decreasing = TRUE)]
  info <- info[f, , drop = FALSE]
  lapply(seq_along(f), function(i) list(path = f[[i]], model = basename(dirname(f[[i]])),
                                        mb = round(info$size[[i]] / 1024^2, 1),
                                        written = format(info$mtime[[i]], "%Y-%m-%d %H:%M")))
}

#' The names in a species list chosen on the Label step, as BirdNET labels ("Scientific_Common").
#' Reads a CSV with a scientific and/or a common name column (any column whose name contains
#' "sci" or "common"), a BirdNET labels file ("Scientific_Common" per line), a tab-separated
#' file (scientific, common; the geomodel's "id, scientific, common" too) or one name per line.
#' Lines that are only a name are kept as they are. character(0) when the file cannot be read.
tr_species_file_labels <- function(path) {
  if (is.null(path) || length(path) != 1L || is.na(path) || !nzchar(path) || !file.exists(path)) return(character())
  lines <- tryCatch(readLines(path, warn = FALSE, encoding = "UTF-8"), error = function(e) character())
  lines <- trimws(sub(paste0("^", intToUtf8(0xFEFF)), "", lines))
  lines <- lines[nzchar(lines)]
  if (!length(lines)) return(character())
  out <- character()
  if (grepl("\\.csv$", path, ignore.case = TRUE)) {
    tb <- tryCatch(utils::read.csv(text = lines, stringsAsFactors = FALSE, colClasses = "character", check.names = FALSE),
                   error = function(e) NULL)
    if (is.null(tb) || !nrow(tb)) return(character())
    nm <- tolower(names(tb))
    ic <- which(grepl("common", nm))[1L]
    is <- which(grepl("sci", nm))[1L]
    com <- if (!is.na(ic)) trimws(tb[[ic]]) else rep("", nrow(tb))
    sci <- if (!is.na(is)) trimws(tb[[is]]) else rep("", nrow(tb))
    if (is.na(ic) && is.na(is)) com <- trimws(tb[[1L]])
    com[is.na(com)] <- ""; sci[is.na(sci)] <- ""
    out <- ifelse(nzchar(sci) & nzchar(com), paste0(sci, "_", com), ifelse(nzchar(com), com, sci))
  } else {
    out <- vapply(lines, function(l) {
      if (grepl("\t", l)) {
        p <- trimws(strsplit(l, "\t", fixed = FALSE)[[1L]])
        if (length(p) >= 3L && grepl("^[A-Z]{1,4}[0-9]+$", p[1L])) p <- p[-1L]
        if (length(p) >= 2L && nzchar(p[1L]) && nzchar(p[2L])) return(paste0(p[1L], "_", p[2L]))
        return(p[1L])
      }
      l
    }, "", USE.NAMES = FALSE)
  }
  out <- out[nzchar(out)]
  unique(out)
}

