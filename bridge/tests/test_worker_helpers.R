# Tests for the worker helpers (leftover workers, speed test). Run from the project folder:
#   Rscript bridge/tests/test_worker_helpers.R
`%||%` <- function(a, b) if (is.null(a)) b else a
source(file.path("bridge", "worker_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }

# ---- leftover workers ----
ok(identical(pd_orphan_rows(NULL), list()) && identical(pd_orphan_rows(data.frame(pid = integer(), name = character())), list()), "no leftovers gives no rows")
o <- data.frame(pid = c(101L, 202L), name = c("python.exe", "python.exe"), parent_pid = c(7L, 8L), killed = c(TRUE, FALSE))
r <- pd_orphan_rows(o)
ok(length(r) == 2 && r[[1]]$pid == 101L && r[[1]]$parent_pid == 7L && isTRUE(r[[1]]$killed) && !r[[2]]$killed, "a leftover worker is listed with pid, parent and whether it was stopped")
ok(is.na(pd_orphan_rows(data.frame(pid = 5L, name = "python.exe", killed = FALSE))[[1]]$parent_pid), "a table without a parent column still lists the worker")

# ---- worker counts ----
ok(identical(pd_benchmark_choices(12L, 24L), c(1L, 2L, 4L, 6L, 8L, 12L)), "12 workers: counts up to the default, with half of it")
ok(identical(pd_benchmark_choices(4L, 8L), c(1L, 2L, 4L)), "4 workers: 1, 2 and 4")
ok(identical(pd_benchmark_choices(1L, 2L), 1L) && identical(pd_benchmark_choices(2L, 1L), 1L), "one worker, or one logical core, leaves just 1")
ok(max(pd_benchmark_choices(30L, 64L)) <= 12L, "no count above 12")
ok(identical(pd_benchmark_workers(c(4, 2, 2, 8)), c(2L, 4L, 8L)), "a request is sorted, without repeats")
ok(identical(pd_benchmark_workers(c(1, 16, 0, NA), logical = 8), 1L), "counts above the cap or the logical cores, or below 1, are dropped")
ok(inherits(try(pd_benchmark_workers(c(0, 99)), silent = TRUE), "try-error"), "no valid count is an error")
ok(pd_benchmark_files(NULL) == 8L && pd_benchmark_files(20) == 20L && inherits(try(pd_benchmark_files(0), silent = TRUE), "try-error") &&
     inherits(try(pd_benchmark_files(500), silent = TRUE), "try-error"), "files per run: 8 by default, 1 to 50")
ok(pd_benchmark_minutes(c(1, 4), 8) == (8 / 1 + 0.5) + (8 / 4 + 0.5), "the time estimate adds a minute per file shared among the workers and half a minute per run")

# ---- results ----
s <- data.frame(workers = c(1L, 4L), n_done = c(8L, 8L), n_failed = c(0L, 0L), elapsed_s = c(480, 150),
                files_per_hour = c(60, 192), speedup = c(1, 3.2), efficiency = c(1, 0.8), est_hours_full = c(10, 3.1))
rows <- pd_benchmark_rows(s)
ok(length(rows) == 2 && rows[[2]]$workers == 4L && rows[[2]]$files_per_hour == 192 && rows[[2]]$est_hours_full == 3.1, "results become rows")
ok(pd_benchmark_best(rows) == 4L && is.na(pd_benchmark_best(list())), "the best count is the one with the most files per hour")
ok(identical(pd_benchmark_rows(NULL), list()), "no results, no rows")

# ---- stopped speed tests ----
d <- file.path(tempfile(), "detections"); dir.create(file.path(d, "bench_20261218112233_w4"), recursive = TRUE)
for (x in c("run01", "bench_notmine", "bench_20261218112233_w4x")) dir.create(file.path(d, x))
ok(identical(basename(pd_bench_leftovers(d)), "bench_20261218112233_w4"), "only pamline's own speed-test folders are leftovers; a real run is never matched")
ok(identical(pd_bench_leftovers(file.path(d, "missing")), character()), "no detections folder, no leftovers")
cat("\nAll worker helper tests passed.\n")
