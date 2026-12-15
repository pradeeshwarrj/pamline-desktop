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
