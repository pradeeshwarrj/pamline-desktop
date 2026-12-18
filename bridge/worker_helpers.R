# ---------------------------------------------------------------------
# pamline Desktop — R bridge: BirdNET worker processes
#
#   * leftover workers: an interrupted run or a crash can leave the Python workers of BirdNET running in the
#     background, each holding about 260 MB. pamline finds (and can stop) the ones whose parent no longer exists.
#   * the speed test: the same files are run with several worker counts (pamline's pam_birdnet_benchmark()).
#
# Pure functions (no pamline calls), so they can be tested alone.
# ---------------------------------------------------------------------

#' The leftover workers pamline found, as rows the screen can list.
#' @param orphans pamline's table (`pid`, `name`, `parent_pid`, `killed`), or NULL.
pd_orphan_rows <- function(orphans) {
  if (is.null(orphans) || !nrow(orphans)) return(list())
  lapply(seq_len(nrow(orphans)), function(i) {
    list(pid = as.integer(orphans$pid[i]), name = as.character(orphans$name[i]),
         parent_pid = if ("parent_pid" %in% names(orphans)) as.integer(orphans$parent_pid[i]) else NA_integer_,
         killed = isTRUE(orphans$killed[i]))
  })
}

# Worker counts the speed test offers: a few below the app's default (half the physical cores, at most 12) and
# the default itself; never more than the logical cores.
PD_BENCH_MAX_WORKERS <- 12L

#' @param default_workers the app's default (see pd_default_workers()).
#' @param logical number of logical cores.
pd_benchmark_choices <- function(default_workers, logical = default_workers) {
  default_workers <- max(1L, as.integer(default_workers))
  logical <- if (length(logical) != 1L || is.na(logical) || logical < 1) default_workers else as.integer(logical)
  pool <- unique(c(1L, 2L, 4L, 8L, default_workers %/% 2L, default_workers))
  pool <- pool[pool >= 1L & pool <= min(default_workers, PD_BENCH_MAX_WORKERS, logical)]
  sort(unique(pool))
}

#' The worker counts of a request, checked: whole numbers from 1 to the cap, without repeats, at most the logical cores.
pd_benchmark_workers <- function(workers, logical = Inf, cap = PD_BENCH_MAX_WORKERS) {
  w <- suppressWarnings(as.integer(unlist(workers)))
  w <- sort(unique(w[!is.na(w) & w >= 1L & w <= cap & w <= logical]))
  if (!length(w)) stop("Choose at least one worker count.", call. = FALSE)
  w
}

#' Files per run: a whole number from 1 to 50.
pd_benchmark_files <- function(n_files, default = 8L) {
  n <- suppressWarnings(as.integer(n_files %||% default))
  if (length(n) != 1L || is.na(n) || n < 1L || n > 50L) stop("Files per run must be a whole number from 1 to 50.", call. = FALSE)
  n
}

#' A rough upper bound of the minutes the speed test takes: about a minute per 60-minute file on one worker
#' (pamline's own figure), shared among the workers, plus about half a minute to start each run.
pd_benchmark_minutes <- function(workers, n_files, minutes_per_file = 1) {
  sum(n_files * minutes_per_file / pmax(1, workers) + 0.5)
}

#' pamline's benchmark table as rows for the screen.
pd_benchmark_rows <- function(summary) {
  if (is.null(summary) || !nrow(summary)) return(list())
  num <- function(x) if (is.null(x)) NA_real_ else as.numeric(x)
  lapply(seq_len(nrow(summary)), function(i) {
    list(workers = as.integer(summary$workers[i]), n_done = as.integer(summary$n_done[i]), n_failed = as.integer(summary$n_failed[i]),
         elapsed_s = num(summary$elapsed_s)[i], files_per_hour = num(summary$files_per_hour)[i],
         speedup = num(summary$speedup)[i], efficiency = num(summary$efficiency)[i], est_hours_full = num(summary$est_hours_full)[i])
  })
}

#' The worker count with the highest throughput (the first of equals), or NA.
pd_benchmark_best <- function(rows) {
  if (!length(rows)) return(NA_integer_)
  fph <- vapply(rows, function(r) r$files_per_hour, numeric(1))
  if (all(is.na(fph))) return(NA_integer_)
  rows[[which.max(fph)]]$workers
}

#' Folders a stopped speed test may have left in the detections folder: pamline's `bench_<14 digits>_w<workers>`.
#' Nothing else matches, so a real run is never touched.
pd_bench_leftovers <- function(detections_dir) {
  if (!dir.exists(detections_dir)) return(character())
  d <- list.dirs(detections_dir, recursive = FALSE, full.names = TRUE)
  d[grepl("^bench_[0-9]{14}_w[0-9]+$", basename(d))]
}
