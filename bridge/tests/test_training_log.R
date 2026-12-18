# Tests for the Workflow C log file. Run from the project folder:
#   Rscript bridge/tests/test_training_log.R
`%||%` <- function(a, b) if (is.null(a)) b else a
source(file.path("bridge", "training_log.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
t0 <- as.POSIXct("2026-12-18 11:12:58", tz = "UTC")

ok(basename(pd_training_log_path("P/logs", as.Date("2026-12-18"))) == "training_2026-12-18.log", "one log file per day, named training_<date>.log")
ok(pd_training_log_line("info", "train", "epoch 1", t0) == "2026-12-18 11:12:58 [INFO] [train] epoch 1", "a line is written the way pamline writes its own")
ok(!grepl("\n", pd_training_log_line("INFO", "train", "a\nb\r\nc", t0), fixed = TRUE), "a message of several lines stays on one line")

ok(pd_training_log_event("log", list(level = "WARN", stage = "train", text = "low memory"), "train_run", t0) ==
     "2026-12-18 11:12:58 [WARN] [train] low memory", "log events keep their level and stage")
ok(grepl("[train_run] stage started: Training", pd_training_log_event("stage", list(label = "Training"), "train_run", t0), fixed = TRUE), "a stage start is written, with the job as its stage")
ok(grepl("[INFO] [train_run] finished: ok", pd_training_log_event("finished", list(status = "ok"), "train_run", t0), fixed = TRUE), "a finished job is written")
failed <- pd_training_log_event("finished", list(status = "failed", message = "No clips"), "label_clips_run", t0)
ok(grepl("[ERROR]", failed, fixed = TRUE) && grepl("failed - No clips", failed, fixed = TRUE), "a failed job is an ERROR line with its message")
ok(is.null(pd_training_log_event("files", list(done = 3), "train_run", t0)) && is.null(pd_training_log_event("log", list(text = "  "), "train_run", t0)),
   "progress events and empty messages are not written")
ok("train_run" %in% PD_TRAINING_LOG_JOBS && "label_clips_run" %in% PD_TRAINING_LOG_JOBS && !("train_state" %in% PD_TRAINING_LOG_JOBS),
   "the jobs that do work are logged, the ones that only read the state are not")

d <- file.path(tempfile(), "logs")
p <- pd_training_log_path(d, as.Date("2026-12-18"))
ok(pd_training_log_append(p, c("one", "two")) && pd_training_log_append(p, "three") && identical(readLines(p), c("one", "two", "three")), "lines are appended, and the folder is made")
ok(isFALSE(pd_training_log_append(file.path(tempfile(), "x.log"), character())) && !file.exists(file.path(tempfile(), "x.log")), "nothing to write writes nothing")
blocker <- tempfile(); writeLines("a file, not a folder", blocker)
ok(isFALSE(pd_training_log_append(file.path(blocker, "logs", "x.log"), "x")), "a log that cannot be written returns FALSE instead of raising an error")

# ---- the training runs' own logs, for Save diagnostics ----
root <- tempfile(); m <- file.path(root, "training", "models")
for (nm in c("A", "B", "C", "D")) {
  dir.create(file.path(m, nm), recursive = TRUE)
  f <- file.path(m, nm, paste0(nm, "_train.log")); writeLines(nm, f)
  Sys.setFileTime(f, Sys.time() - c(A = 400, B = 300, C = 200, D = 100)[[nm]])
}
writeLines("not a log", file.path(m, "A", "A_run.yml"))
got <- pd_training_run_logs(root, 3L)
ok(identical(basename(got), c("D_train.log", "C_train.log", "B_train.log")), "the newest training logs come first, at most the number asked for, and only _train.log files")
ok(identical(pd_training_run_logs(file.path(tempdir(), "no_such_project")), character()) && identical(pd_newest_files(character(), 2), character()), "no training folder, no logs")
cat("\nAll training log tests passed.\n")
