# Shared by the end-to-end tests: a copy of pamline's example project in a temporary folder and run_job(), which runs
# bridge/run_job.R like the app does.
suppressMessages({ library(pamline); library(jsonlite) })
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
runner <- normalizePath(file.path("bridge", "run_job.R"), winslash = "/")

ex <- pam_example_project()
root <- ex$root
cfg_path <- ex$config

# Runs one job like the app does and returns its events and exit status.
run_job <- function(job) {
  f <- tempfile(fileext = ".json")
  writeLines(toJSON(c(list(project = root, config = cfg_path), job), auto_unbox = TRUE, null = "null"), f)
  res <- processx::run(rscript, c(runner, f), error_on_status = FALSE, timeout = 300)
  lines <- strsplit(res$stdout, "\n", fixed = TRUE)[[1]]
  lines <- sub("\r$", "", lines[startsWith(lines, "@@PAM ")])
  events <- lapply(sub("^@@PAM ", "", lines), function(l) fromJSON(l, simplifyVector = FALSE))
  list(events = events, status = res$status, stderr = res$stderr,
       type = function(t) Filter(function(e) identical(e$type, t), events),
       finished = (Filter(function(e) identical(e$type, "finished"), events) %||% list())[[1]])
}
`%||%` <- function(a, b) if (is.null(a)) b else a
step <- function(job, what) {
  r <- run_job(job)
  f <- r$finished
  if (!identical(f$status, "ok")) stop("FAILED: ", what, " -> ", f$message %||% substr(r$stderr, 1, 400))
  cat("ok  ", what, "\n")
  invisible(r)
}
