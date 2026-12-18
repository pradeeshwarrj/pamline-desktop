# End-to-end test of bridge jobs: runs bridge/run_job.R (as the app does) on pamline's example project, in a
# temporary folder (never a project of yours). Run from the project folder:
#   Rscript bridge/tests/test_jobs_e2e.R
# It covers the jobs added for site covariates, seasons, plateau thresholds, calibrated probabilities and leftover
# BirdNET workers. No BirdNET detection is run: the example project comes with detections.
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

step(list(job = "scan"), "scan the example recordings")
step(list(job = "process"), "process the example detections")

# ---- review: draw events and write verdicts the way the Validate screen would ----
d <- step(list(job = "validation_draw", strategy = "random", n = 40L), "draw events to review")
val_dir <- file.path(ex$cfg$paths$detections, ex$cfg$birdnet$run_id, "validation")
samples <- data.table::fread(file.path(val_dir, "validation_samples.csv"))
ok(nrow(samples) > 10, "events were drawn")
set.seed(3)
verdict <- ifelse(runif(nrow(samples)) < pmin(0.95, pmax(0.05, samples$confidence)), "correct", "incorrect")
utils::write.csv(data.frame(sample_id = samples$sample_id, verdict = verdict, true_species = NA_character_, note = "",
                            reviewer = "test", reviewed_at = format(Sys.time())),
                 file.path(val_dir, "validation_results.csv"), row.names = FALSE)

# ---- calibrate: no target (plateau) ----
r <- step(list(job = "calibrate", calibration = list(method = "plateau", min_judged = 2L, tolerance = 0.05, min_coverage = 0.5)),
          "calibrate with the plateau rule (no target)")
cal <- r$type("calibration")[[1]]
ok(isTRUE(cal$available) && length(cal$thresholds) > 0 && identical(cal$used$method, "plateau"), "the plateau result is reported, with its method")
ok(all(vapply(cal$thresholds, function(x) x$method %in% c("plateau", "default", "manual"), logical(1))), "the thresholds are plateau, default or manual")
ok(file.exists(file.path(val_dir, "calibration_thresholds.csv")) && file.exists(file.path(val_dir, "species_thresholds.csv")), "the thresholds files were written")
p <- step(list(job = "calibration_apply"), "use the plateau thresholds in Process")
ok(!is.null(p$type("calibration")[[1]]$applied), "applying reports whether the thresholds are in use")

# ---- thresholds typed in by the user ----
sp <- cal$thresholds[[1]]$scientific_name
r <- step(list(job = "calibration_manual", manual = list(list(scientific_name = sp, threshold = 0.77),
                                                         list(scientific_name = "Not a reviewed species", threshold = 0.6))),
          "save thresholds typed in by the user")
cal2 <- r$type("calibration")[[1]]
mine <- Filter(function(x) identical(x$scientific_name, sp), cal2$thresholds)[[1]]
ok(identical(mine$method, "manual") && mine$threshold == 0.77 && length(cal2$manual) == 2L, "a typed-in threshold replaces the estimate of its species in the table")
ok(any(vapply(cal2$thresholds, function(x) identical(x$scientific_name, "Not a reviewed species"), logical(1))), "a typed-in species the table lacks is added")
step(list(job = "calibration_apply"), "use the thresholds, with the typed-in ones, in Process")
applied <- data.table::fread(file.path(val_dir, "species_thresholds.csv"))
ok(applied[scientific_name == sp, threshold] == 0.77 && applied[scientific_name == sp, method] == "manual", "the file Process reads holds the typed-in threshold")
r <- run_job(list(job = "calibration_manual", manual = list(list(scientific_name = sp, threshold = 2))))
ok(identical(r$finished$status, "failed") && grepl("up to 1", r$finished$message, fixed = TRUE), "a typed-in threshold above 1 is refused")
r <- step(list(job = "calibration_manual", manual = list()), "remove the typed-in thresholds")
ok(length(r$type("calibration")[[1]]$manual) == 0L && !file.exists(file.path(val_dir, "calibration_manual.csv")), "removing them deletes the file")

# ---- calibrated probabilities need the target-precision method ----
r <- run_job(list(job = "calibration_probabilities"))
ok(identical(r$finished$status, "failed") && grepl("target precision", r$finished$message, fixed = TRUE), "probabilities after a plateau run ask for the target precision method")
step(list(job = "calibrate", calibration = list(method = "logistic", min_judged = 5L, min_per_class = 1L, target_precision = 0.9)),
     "calibrate with a target precision")
r <- step(list(job = "calibration_probabilities"), "add calibrated probabilities to the cleaned detections")
pr <- r$type("calibration_probabilities")[[1]]
ok(file.exists(pr$file) && pr$n > 0, "the probabilities file was written")
out <- data.table::fread(pr$file)
ok(all(c("p_correct", "p_model") %in% names(out)) && nrow(out) == pr$n, "the table has p_correct and p_model for every detection")

# ---- the probabilities in the report and the export ----
pv <- step(list(job = "report_preview"), "read the report preview")
ok(isTRUE(pv$type("report_preview")[[1]]$calibrated$exists), "the report preview knows the calibrated table exists")
have_pandoc <- isTRUE(pv$type("report_preview")[[1]]$pandoc)
fmts <- if (have_pandoc) c("html", "excel") else "excel"
r <- step(list(job = "report", formats = as.list(fmts), probabilities = TRUE), "write the report with the calibrated probabilities")
rd <- r$type("report_done")[[1]]
ok("excel" %in% unlist(rd$probabilities$added), "the Excel report got the calibrated probabilities")
xl <- Filter(function(f) identical(f$format, "excel"), rd$files)[[1]]$path
ok("Calibrated probabilities" %in% openxlsx::getSheetNames(xl), "the workbook has a Calibrated probabilities sheet")
sheet <- openxlsx::read.xlsx(xl, "Calibrated probabilities", sep.names = " ")
ok(nrow(sheet) > 0 && "Mean probability" %in% names(sheet), "the sheet lists species with their mean probability")
if (have_pandoc) {
  ht <- Filter(function(f) identical(f$format, "html"), rd$files)[[1]]$path
  txt <- paste(readLines(ht, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  ok(grepl("calibrated-probabilities", txt, fixed = TRUE) && grepl("</html>", txt, fixed = TRUE), "the HTML report got the calibrated section and is still a whole page")
} else cat("skip  no pandoc here: the HTML report was not written\n")
r <- step(list(job = "report", formats = list("excel"), probabilities = FALSE), "write the report without the probabilities")
ok(length(unlist(r$type("report_done")[[1]]$probabilities$added)) == 0L, "without the option nothing is added")
exs <- step(list(job = "export_state"), "read the export state")
ok(isTRUE(exs$type("export")[[1]]$calibrated$exists), "the export state knows the calibrated table exists")
ex_out <- file.path(tempdir(), "export_with_p")
r <- step(list(job = "export_run", export = list(format = "pamdp", out_dir = ex_out, probabilities = TRUE, title = "Example")), "export a data package with the probabilities")
er <- r$type("export_result")[[1]]
ok(file.exists(file.path(ex_out, "detections_calibrated.csv")) && !is.null(er$probabilities_file), "the calibrated table was copied next to the data package")

# ---- model input: site covariates and seasons ----
step(list(job = "occupancy_build"), "build the occupancy histories")
sites <- unique(substr(basename(ex$files), 1, 5))
covs <- tempfile(fileext = ".csv")
writeLines(c("site_id,canopy,elevation", sprintf("%s,%.2f,%d", sites, seq_along(sites) / 10, 900L + seq_along(sites) * 50L)), covs)
r <- step(list(job = "model_input", response = "detection", standardize = FALSE, covariates_file = covs, seasons_by = "month"),
          "prepare the model input with site covariates and monthly seasons")
mi <- r$type("model_input")[[1]]
ok(all(c("canopy", "elevation") %in% unlist(mi$site_covariates)), "the site covariates reached the model input")
ok(identical(mi$seasons_by, "month") && length(mi$seasons) >= 1 && "season" %in% unlist(mi$layout), "the seasons were made and the layout has a season axis")
# season covariates: one row per season the app made (the season names come back with the first run)
sn <- vapply(mi$seasons, function(x) x$season, "")
scf <- tempfile(fileext = ".csv"); writeLines(c("season,rain", sprintf("%s,%d", sn, 10L * seq_along(sn))), scf)
r <- step(list(job = "model_input", response = "detection", seasons_by = "month", season_covariates_file = scf), "prepare the model input with season covariates")
ok("rain" %in% unlist(r$type("model_input")[[1]]$season_covariates), "the season covariates reached the model input")
r <- run_job(list(job = "model_input", response = "detection", seasons_by = "none", season_covariates_file = scf))
ok(identical(r$finished$status, "failed") && grepl("need seasons", r$finished$message, fixed = TRUE), "season covariates without seasons are refused")
bad <- tempfile(fileext = ".csv"); writeLines(c("site_id,canopy", sprintf("%s,0.1", sites[1])), bad)
if (length(sites) > 1) {
  r <- run_job(list(job = "model_input", response = "detection", covariates_file = bad))
  ok(identical(r$finished$status, "failed"), "a covariates file that leaves a site out is refused")
}
r <- step(list(job = "model_input", response = "detection", seasons_by = "none"), "prepare the model input without seasons")
ok(!("season" %in% unlist(r$type("model_input")[[1]]$layout)), "without seasons there is no season axis")

# ---- leftover BirdNET workers (only looks: nothing is stopped) ----
r <- step(list(job = "birdnet_workers", kill = FALSE), "look for leftover BirdNET workers")
o <- r$type("orphans")[[1]]
ok(isFALSE(o$stopped_workers) && o$n >= 0, "leftover workers are listed and none is stopped")

# ---- Save diagnostics includes the training run's own log ----
dir.create(file.path(root, "training", "models", "Check"), recursive = TRUE)
writeLines(c("epoch 1 done", "epoch 2 done"), file.path(root, "training", "models", "Check", "Check_train.log"))
diag <- tempfile(fileext = ".txt")
step(list(job = "diagnostics", target = diag), "save diagnostics")
txt <- readLines(diag, warn = FALSE)
ok(any(grepl("Training log Check_train.log", txt, fixed = TRUE)) && any(txt == "epoch 2 done"), "the diagnostics file holds the training run's log")
cat("\nAll end-to-end job tests passed.\n")
