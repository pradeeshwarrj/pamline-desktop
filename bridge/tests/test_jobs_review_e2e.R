# End-to-end test of the review jobs of the Validate, Calibrate, Occupancy and Report screens, on pamline's example
# project in a temporary folder. Run from the project folder:
#   Rscript bridge/tests/test_jobs_review_e2e.R
source(file.path("bridge", "tests", "e2e_helpers.R"))
first <- function(r, type) r$type(type)[[1]]
conf <- function() yaml::read_yaml(cfg_path)
val_dir <- file.path(ex$cfg$paths$detections, ex$cfg$birdnet$run_id, "validation")
samples_csv <- file.path(val_dir, "validation_samples.csv")

step(list(job = "scan"), "scan the example recordings")
step(list(job = "process"), "process the example detections")

# ---- how many events a round would draw, before it is drawn ----
for (st in c("stratified", "random", "rare", "gaps", "occasion")) {
  r <- step(list(job = "validation_preview", strategy = st, n = 5L), paste("count the events of a round:", st))
  pv <- first(r, "validation_preview")
  ok(is.numeric(pv$n_new) && pv$n_drawn == 0L && !file.exists(samples_csv), paste0("  ", pv$n_new, " new events; nothing is drawn yet"))
}
ok(length(pv$occasions) > 0, "a by-day round lists its days per site and month")
pv <- first(step(list(job = "validation_preview", strategy = "random", n = 6L), "count a random round"), "validation_preview")
one <- pv$species[[1]]$scientific_name
only <- first(step(list(job = "validation_preview", strategy = "stratified", species = list(one)), "count a round of one species"), "validation_preview")
ok(only$n_species == 1L && identical(only$species[[1]]$scientific_name, one), "only the chosen species is counted")
d <- step(list(job = "validation_draw", strategy = "random", n = 6L), "draw the random round")
ok(first(d, "drawn")$n == pv$n_new, "the round has as many events as were counted")
step(list(job = "validation_draw", strategy = "stratified"), "draw a second round")

# ---- several reviewers ----
r <- run_job(list(job = "validation_share", reviewers = list("Asha"), overlap = 0.5))
ok(identical(r$finished$status, "failed") && grepl("at least two", r$finished$message), "one reviewer is not a shared review")
r <- step(list(job = "validation_share", reviewers = list("Asha", "Ravi"), overlap = 0.5), "share the review between two people")
st <- first(r, "validation")
ok(length(st$team$reviewers) == 2L && length(st$samples) == 0L && identical(st$team$current, ""), "without a name no clips are sent")
ok(identical(unlist(conf()$validation$reviewers), c("Asha", "Ravi")) && conf()$validation$overlap == 0.5, "the names and the overlap are in config.yml")
judge <- function(who, verdict) {
  st <- first(step(list(job = "validation_state", review_as = who), paste("read the clips of", who)), "validation")
  ids <- vapply(st$samples, function(x) x$sample_id, 1L)
  ok(length(ids) > 0 && basename(st$results_path) == sprintf("validation_results_%s.csv", who), paste("  own clips and own file:", who))
  data.table::fwrite(data.table::data.table(sample_id = ids, verdict = verdict(ids), true_species = "", note = "",
                                            reviewer = who, reviewed_at = "2026-12-01 10:00:00"), st$results_path)
  ids
}
a <- judge("Asha", function(i) ifelse(i %% 3 == 0, "incorrect", "correct"))
b <- judge("Ravi", function(i) ifelse(i %% 2 == 0, "incorrect", "correct"))
n_all <- nrow(data.table::fread(samples_csv))
ok(setequal(union(a, b), seq_len(n_all)) && length(intersect(a, b)) > 0, "together they have every clip, and some twice")
st <- first(step(list(job = "validation_state", settle = TRUE), "read the clips to settle"), "validation")
ids <- vapply(st$samples, function(x) x$sample_id, 1L)
ok(isTRUE(st$team$settle) && length(ids) > 0 && all(ids %in% intersect(a, b)) && length(st$team$opinions) == 2L * length(ids),
   "only clips they disagree on, with both opinions")
data.table::fwrite(data.table::data.table(sample_id = ids[1], verdict = "correct", true_species = "", note = "", reviewer = "Asha",
                                          reviewed_at = "2026-12-02 10:00:00"), st$results_path)
st <- first(step(list(job = "validation_state", review_as = "Asha"), "read the state again"), "validation")
ok(st$team$n_open == length(ids) - 1L && st$team$n_disagreed == length(ids), "a settled clip is counted")

m <- first(step(list(job = "validation_metrics"), "calculate precision of a shared review"), "metrics")
ok(length(m$species) > 0 && !is.null(m$species[[1]]$n_eff) && length(m$agreement$pairs) == 1L, "weighted precision and agreement are reported")
sup <- data.table::fread(file.path(val_dir, "still_to_review.csv"))
ok(length(m$support) == sum(sup$status != "enough") && m$n_enough == sum(sup$status == "enough"), "what still needs review matches pamline's table")
s1 <- m$species[[1]]
ok(abs(s1$precision - sup[scientific_name == s1$scientific_name, precision_est]) < 1e-3, "the precision is pamline's weighted estimate")

# ---- review packs ----
if (pamline::pam_ffmpeg_available()) {
  unlink(file.path(val_dir, "validation_results_Ravi.csv"))
  p <- first(step(list(job = "validation_packs", reviewers = list("Ravi")), "make a review pack"), "validation_packs")
  ok(length(p$packs) == 1L && file.exists(p$packs[[1]]$file), "the pack is a zip file")
  tmp <- tempfile(); utils::unzip(p$packs[[1]]$file, exdir = tmp)
  ok(any(basename(list.files(tmp, recursive = TRUE)) == "review.html"), "it holds the offline page")
  back <- file.path(tempdir(), "verdicts_Ravi.csv")
  data.table::fwrite(data.table::data.table(sample_id = b[1:3], verdict = "correct", true_species = "", note = "", reviewer = "Ravi",
                                            reviewed_at = "2026-12-03 10:00:00", pack_id = p$packs[[1]]$pack_id), back)
  im <- step(list(job = "validation_import", files = list(back)), "bring the verdicts back")
  ok(first(im, "validation_imported")$reviewers[[1]]$n_new == 3L, "three verdicts were added")
} else cat("skip  no FFmpeg here: review packs not tested\n")
r <- run_job(list(job = "validation_import", files = list(cfg_path)))
ok(identical(r$finished$status, "failed"), "a file that holds no verdicts is refused")

# ---- calibration with a shared model ----
r <- step(list(job = "calibrate", calibration = list(engine = "hierarchical", min_judged = 5L, min_per_class = 1L)), "calibrate with a shared model")
cal <- first(r, "calibration")
ok(identical(cal$used$engine, "hierarchical") && cal$used$engine_used %in% c("hierarchical", "per_species"), "the model asked for and the one used are reported")
if (identical(cal$used$engine_used, "hierarchical")) ok(length(cal$selection) > 0, "the comparison of the models is reported") else
  ok(length(cal$selection) == 0, "no comparison when the shared model could not be used")

# ---- occupancy: which species, what counts, false-positive tables ----
r <- step(list(job = "occupancy_results"), "read the occupancy choices")
sp <- vapply(first(r, "occupancy")$species, function(x) x$scientific_name, "")
ok(length(sp) > 1 && identical(unlist(first(r, "occupancy")$settings$species), "all"), "the species list is sent; all is the default")
names_of <- function(r) vapply(first(r, "occupancy")$histories, function(h) sub("_.*$", "", h$species), "")
changes <- list(list(section = "occupancy", key = "min_detections", value = 1L), list(section = "occupancy", key = "min_effort_hours", value = 0))
step(list(job = "config_save", changes = changes), "allow few detections")
all_h <- names_of(step(list(job = "occupancy_build", occupancy = list(species = "all")), "build histories of all species"))
r <- step(list(job = "occupancy_build", occupancy = list(species = list(all_h[1]))), "build the history of one species")
ok(identical(names_of(r), all_h[1]) && identical(unlist(conf()$occupancy$species), all_h[1]), "only that species, and config.yml remembers it")
r <- step(list(job = "occupancy_build", occupancy = list(species = "none")), "build without species")
ok(isTRUE(first(r, "occupancy")$available) && length(first(r, "occupancy")$histories) == 0L, "no histories, but the effort and covariates are there")
r <- run_job(list(job = "occupancy_build", occupancy = list(species = list())))
ok(identical(r$finished$status, "failed"), "an empty choice is refused")
r <- step(list(job = "occupancy_fp", occupancy = list(species = "all")), "write the false-positive tables")
fp <- first(r, "occupancy_fp")
ok(length(fp$summary) > 0 && fp$n_verdicts > 0 && all(file.exists(file.path(fp$dir, unlist(fp$files)))), "the tables were written")

# ---- report: sections and species ----
pv <- first(step(list(job = "report_preview"), "read the report preview"), "report_preview")
ok(setequal(names(pv$sections), pamline:::pam_report_sections()) && identical(pv$sections$effort, "") && length(pv$species_list) > 1,
   "every section says whether it has data")
if (isTRUE(pv$pandoc)) {
  rd <- first(step(list(job = "report", formats = list("html"), report = list(sections = list("effort", "species"), species = list(one), clips = FALSE)),
                   "write a report of two sections and one species"), "report_done")
  txt <- paste(readLines(Filter(function(f) identical(f$format, "html"), rd$files)[[1]]$path, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  ok(grepl(one, txt, fixed = TRUE), "the report shows the chosen species")
} else cat("skip  no pandoc here: the HTML report was not written\n")
cat("\nAll review job tests passed.\n")
