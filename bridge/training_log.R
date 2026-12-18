# ---------------------------------------------------------------------
# pamline Desktop — R bridge: the log file of Workflow C (Label, Clips, Train)
#
# pamline's own stages write <project>/logs/<stage>_<date>.log. The Workflow C jobs (cutting clips, setting up the
# training environment, training) do not go through pamline's stage runner, so their messages only reached the
# screen. The app now also appends them, in pamline's line format, to <project>/logs/training_<date>.log, where
# "Save diagnostics" finds them (it reads the newest .log files of that folder).
#
# Pure functions (no pamline calls), so they can be tested alone.
# ---------------------------------------------------------------------

# the jobs that are written to the log: the ones that do work (not the ones that only read the state)
PD_TRAINING_LOG_JOBS <- c("label_import", "label_export", "label_rename", "label_clips_plan", "label_clips_run",
                          "train_setup", "train_run")

pd_training_log_path <- function(logs_dir, date = Sys.Date()) {
  file.path(logs_dir, paste0("training_", format(date, "%Y-%m-%d"), ".log"))
}

#' One log line as pamline writes them: "2026-12-18 11:12:58 [INFO] [train] text".
pd_training_log_line <- function(level, stage, text, time = Sys.time()) {
  text <- gsub("[\r\n]+", " ", paste(as.character(text), collapse = " "))
  sprintf("%s [%s] [%s] %s", format(time, "%Y-%m-%d %H:%M:%S"), toupper(level %||% "INFO"), stage %||% "app", text)
}

#' The log line for an event the app sends to the screen, or NULL when it is not worth a line.
#' @param type event type ("log", "text", "stage", "finished", ...)
#' @param fields the event's other fields (a list)
#' @param job the job's name, used as the stage when the event names none
pd_training_log_event <- function(type, fields, job = "training", time = Sys.time()) {
  stage <- fields$stage %||% job
  if (identical(type, "log") && length(fields$text) == 1 && nzchar(trimws(fields$text))) {
    return(pd_training_log_line(fields$level %||% "INFO", stage, fields$text, time))
  }
  if (identical(type, "text") && length(fields$text) == 1 && nzchar(trimws(fields$text))) {
    return(pd_training_log_line("INFO", job, fields$text, time))
  }
  if (identical(type, "stage")) {
    return(pd_training_log_line("INFO", stage, paste("stage started:", fields$label %||% stage), time))
  }
  if (identical(type, "finished")) {
    ok <- identical(fields$status, "ok")
    msg <- paste0("finished: ", fields$status %||% "unknown", if (length(fields$message) == 1 && nzchar(fields$message)) paste0(" - ", fields$message) else "")
    return(pd_training_log_line(if (ok) "INFO" else "ERROR", job, msg, time))
  }
  NULL
}

#' Appends lines to the log file; a failure to write must never stop a job.
pd_training_log_append <- function(path, lines) {
  if (!length(lines)) return(invisible(FALSE))
  tryCatch({
    dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
    cat(enc2utf8(lines), file = path, sep = "\n", append = TRUE)
    TRUE
  }, error = function(e) FALSE, warning = function(w) FALSE)
}

#' The newest of some files, newest first.
pd_newest_files <- function(files, n) {
  if (!length(files)) return(character())
  utils::head(files[order(file.mtime(files), decreasing = TRUE)], n)
}

#' The training runs' own logs (`<name>_train.log`, next to each model): the newest ones, for "Save diagnostics".
#' @param project_root the project folder (`paths$project_root`).
pd_training_run_logs <- function(project_root, n = 3L) {
  dir <- file.path(project_root, "training", "models")
  if (!dir.exists(dir)) return(character())
  pd_newest_files(list.files(dir, pattern = "_train\\.log$", recursive = TRUE, full.names = TRUE), n)
}
