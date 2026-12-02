# ---------------------------------------------------------------------
# Does the "Try with example data" path work through the app's engine?
#
#   pixi run Rscript scripts/check_example_project.R
#
# Does what the app does: makes pamline's example project in a "Documents"
# folder, reads it, scans it and cleans its sample detections, all through
# bridge/run_job.R. Also writes a diagnostics file.
# ---------------------------------------------------------------------
bridge <- normalizePath(file.path("..", "bridge", "run_job.R"), winslash = "/", mustWork = TRUE)
prefix <- Sys.getenv("CONDA_PREFIX")
rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
ok <- function(cond, what, detail = "") {
  cat(sprintf("%-4s  %s %s\n", if (isTRUE(cond)) "OK" else "FAIL", what, detail))
  if (!isTRUE(cond)) quit(status = 1L)
}
run <- function(job) {
  job$runtime <- prefix
  f <- tempfile(fileext = ".json")
  writeLines(jsonlite::toJSON(job, auto_unbox = TRUE, null = "null"), f)
  # through a file: system2(stdout = TRUE) cuts lines longer than about 8,000 characters on Windows
  log <- tempfile(fileext = ".log")
  suppressWarnings(system2(rscript, c(shQuote(bridge), shQuote(f)), stdout = log, stderr = log))
  out <- readLines(log, warn = FALSE, encoding = "UTF-8")
  events <- lapply(grep("^@@PAM ", out, value = TRUE), function(l) jsonlite::fromJSON(sub("^@@PAM ", "", l), simplifyVector = FALSE))
  list(out = out, of = function(type) Filter(function(e) identical(e$type, type), events),
       finished = Filter(function(e) identical(e$type, "finished"), events))
}
status <- function(r) if (length(r$finished)) r$finished[[1]]$status else "none"

docs <- file.path(tempdir(), "Documents"); dir.create(docs)
r <- run(list(job = "example_project", project = "", documents_dir = docs))
ok(length(r$of("example_created")) == 1 && status(r) == "ok", "example project made and read")
p <- r$of("project")[[1]]
ok(identical(p$n_audio, 6L) || identical(p$n_audio, 6), "the project has the six example recordings", sprintf("(%s)", p$n_audio))
root <- r$of("example_created")[[1]]$root
# pamline 1.0.0's example sits in the Anamalai hills (about 10.3 N, 76.95 E); any point in the Western Ghats will do
dep <- utils::read.csv(file.path(root, "metadata", "deployments.csv"))
in_ghats <- is.numeric(dep$latitude) && is.numeric(dep$longitude) && nrow(dep) > 0 &&
  all(dep$latitude >= 8 & dep$latitude <= 21 & dep$longitude >= 73 & dep$longitude <= 78)
ok(in_ghats, "the example is set in the Western Ghats", sprintf("(%s)", paste(sprintf("%.2f N %.2f E", dep$latitude, dep$longitude), collapse = ", ")))

r2 <- run(list(job = "example_project", project = "", documents_dir = docs))
ok(grepl("pamline example 2$", r2$of("example_created")[[1]]$root), "a second example gets its own folder")

r <- run(list(job = "scan", project = root))
cat(tail(r$out, 8), sep = "\n")
ok(status(r) == "ok", "Scan on the example project")
r <- run(list(job = "process", project = root))
cat(tail(r$out, 8), sep = "\n")
ok(status(r) == "ok", "Process on the example detections")
ok(any(grepl("Malabar Parakeet", vapply(r$of("processed")[[1]]$species, function(x) x$common_name, ""))), "cleaned detections have the Western Ghats species")

diag <- file.path(tempdir(), "diag", "diagnostics.txt")
r <- run(list(job = "diagnostics", project = root, target = diag, app_version = "test", models_dir = file.path(docs, "models")))
saved <- r$of("diagnostics_saved")
ok(length(saved) == 1 && file.exists(diag) && file.size(diag) > 500, "diagnostics file written", sprintf("(%s bytes)", file.size(diag)))
txt <- readLines(diag, warn = FALSE)
ok(any(grepl("^pamline: ", txt)) && any(grepl("^== Settings file", txt)), "diagnostics has versions and the settings file")
cat("\nThe example project works end to end.\n")
