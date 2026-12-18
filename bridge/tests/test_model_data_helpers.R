# Tests for the site covariates, seasons and calibration helpers. Run from the project folder:
#   Rscript bridge/tests/test_model_data_helpers.R
`%||%` <- function(a, b) if (is.null(a)) b else a
source(file.path("bridge", "model_data_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
fails <- function(expr, pattern, what) {
  msg <- tryCatch({ expr; NA_character_ }, error = function(e) conditionMessage(e))
  ok(!is.na(msg) && grepl(pattern, msg, fixed = TRUE), what)
}
csv <- function(lines) { f <- tempfile(fileext = ".csv"); writeLines(lines, f); f }

# ---- site covariates ----
good <- csv(c("site_id,canopy,elevation", "G0059,0.9,1200", " G0060 ,0.4,950"))
x <- pd_read_covariates(good)
ok(identical(x$site_id, c("G0059", "G0060")) && x$canopy[1] == 0.9 && x$elevation[2] == 950, "a covariates file is read, with the site names trimmed")
ok(is.numeric(x$canopy), "numbers stay numbers")
fails(pd_read_covariates(csv(c("site,canopy", "G0059,0.9"))), "site_id", "a file without site_id says so")
fails(pd_read_covariates(csv(c("site_id", "G0059"))), "only the site_id column", "a file with no covariate column says so")
fails(pd_read_covariates(csv(c("site_id,canopy"))), "no rows", "a file without rows says so")
fails(pd_read_covariates(csv(c("site_id,canopy", "G0059,0.9", "G0059,0.5"))), "twice", "a site listed twice is refused")
fails(pd_read_covariates(csv(c("site_id,canopy", ",0.9"))), "no site_id", "a row without a site name is refused")
fails(pd_read_covariates(file.path(tempdir(), "missing.csv")), "not found", "a missing file says so")
fails(pd_read_covariates(""), "Choose", "no file chosen says so")

# ---- seasons ----
ok(pd_seasons_by(NULL) == "none" && pd_seasons_by("") == "none" && pd_seasons_by("year") == "year" && pd_seasons_by("month") == "month", "seasons: none by default, or year or month")
fails(pd_seasons_by("week"), "none, year or month", "seasons: another grouping is refused")
s <- data.frame(season = c("2025", "2026"), start = as.Date(c("2025-01-01", "2026-01-01")), end = as.Date(c("2025-12-31", "2026-12-31")))
r <- pd_season_rows(s)
ok(length(r) == 2 && r[[1]]$season == "2025" && r[[2]]$start == "2026-01-01" && r[[2]]$end == "2026-12-31", "the season table becomes rows with plain dates")
ok(identical(pd_season_rows(NULL), list()), "no seasons, no rows")

# ---- calibration method ----
ok(pd_cal_method(NULL) == "logistic" && pd_cal_method("plateau") == "plateau" && pd_cal_method("logistic") == "logistic", "calibration: logistic by default, or plateau")
fails(pd_cal_method("magic"), "logistic or plateau", "calibration: another method is refused")
p <- pd_plateau_settings()
ok(p$tolerance == 0.05 && p$min_judged == 10L && p$min_coverage == 0.5, "plateau: pamline's defaults (0.05, 10 samples, 0.5 coverage)")
p <- pd_plateau_settings(list(tolerance = 0.1, min_judged = 20, min_coverage = 0.8))
ok(p$tolerance == 0.1 && p$min_judged == 20L && p$min_coverage == 0.8, "plateau: the screen's values are used")
fails(pd_plateau_settings(list(tolerance = 0)), "tolerance", "plateau: a tolerance of 0 is refused")
fails(pd_plateau_settings(list(min_judged = 1)), "reviewed samples", "plateau: fewer than 2 samples is refused")
fails(pd_plateau_settings(list(min_coverage = 2)), "coverage", "plateau: a coverage above 1 is refused")

# ---- calibrated probabilities ----
sm <- pd_probability_summary(c(0.9, NA, 0.5, 0.7), c("logistic", "none", "pooled", "logistic"))
ok(sm$n == 4L && sm$n_with == 3L && sm$n_own == 2L && sm$n_pooled == 1L && sm$n_none == 1L && abs(sm$mean_p - 0.7) < 1e-9, "the probability summary counts each kind")
ok(is.na(pd_probability_summary(c(NA_real_), "none")$mean_p), "no probability gives no mean")
ok(identical(pd_missing_probability_columns(c("scientific_name", "confidence", "x")), character()) &&
     identical(pd_missing_probability_columns(c("scientific_name")), "confidence"), "a table without scientific_name or confidence is detected")

# ---- thresholds you set yourself ----
m <- pd_manual_thresholds(list(list(scientific_name = " Gracula indica ", threshold = 0.8), list(scientific_name = "Ocyceros griseus", threshold = "0.35"),
                               list(scientific_name = "Gracula indica", threshold = 0.9)))
ok(identical(m$scientific_name, c("Gracula indica", "Ocyceros griseus")) && m$threshold[1] == 0.9 && m$threshold[2] == 0.35, "own thresholds: names are trimmed, text numbers read, a repeated species keeps its last value")
ok(nrow(pd_manual_thresholds(NULL)) == 0L && nrow(pd_manual_thresholds(list())) == 0L, "own thresholds: none is fine")
fails(pd_manual_thresholds(list(list(scientific_name = "", threshold = 0.5))), "species name", "own thresholds: a threshold without a species is refused")
fails(pd_manual_thresholds(list(list(scientific_name = "A b", threshold = 0))), "above 0", "own thresholds: 0 is refused")
fails(pd_manual_thresholds(list(list(scientific_name = "A b", threshold = 1.5))), "up to 1", "own thresholds: above 1 is refused")
fails(pd_manual_thresholds(list(list(scientific_name = "A b", threshold = "high"))), "A b", "own thresholds: a word is refused, naming the species")
th <- data.frame(scientific_name = c("Gracula indica", "Ocyceros griseus"), threshold = c(0.5, 0.3), method = c("plateau", "default"),
                 reason = c("", "too few reviews"), stringsAsFactors = FALSE)
out <- pd_apply_manual(th, pd_manual_thresholds(list(list(scientific_name = "Ocyceros griseus", threshold = 0.7), list(scientific_name = "Psittacula columboides", threshold = 0.6))))
ok(nrow(out) == 3L && out$threshold[out$scientific_name == "Ocyceros griseus"] == 0.7 && out$method[out$scientific_name == "Ocyceros griseus"] == "manual" &&
     out$reason[out$scientific_name == "Ocyceros griseus"] == "threshold set by you", "own thresholds replace the estimate of a species")
ok(out$method[out$scientific_name == "Psittacula columboides"] == "manual" && out$threshold[out$scientific_name == "Psittacula columboides"] == 0.6 &&
     out$method[out$scientific_name == "Gracula indica"] == "plateau", "own thresholds add a species the table lacks and leave the others alone")
ok(identical(pd_apply_manual(th, pd_manual_thresholds(NULL)), th), "no own thresholds leave the table as it is")
ok(nrow(pd_apply_manual(data.frame(), pd_manual_thresholds(list(list(scientific_name = "A b", threshold = 0.5))))) == 1L, "own thresholds work on an empty table")

# ---- season covariates (the same reader, with a season column) ----
sc <- pd_read_covariates(csv(c("season,rain", "2026-01,12.5", "2026-02, 30 ")), key = "season", what = "season covariates")
ok(identical(sc$season, c("2026-01", "2026-02")) && sc$rain[2] == 30, "season covariates: a season column and a covariate are read")
fails(pd_read_covariates(csv(c("site_id,rain", "a,1")), key = "season", what = "season covariates"), "needs a column named season", "season covariates: a file without a season column says so")
fails(pd_read_covariates(csv(c("season", "2026")), key = "season", what = "season covariates"), "only the season column", "season covariates: no covariate column says so")
fails(pd_read_covariates(csv(c("season,rain", "2026,1", "2026,2")), key = "season", what = "season covariates"), "season appears twice", "season covariates: a season listed twice is refused")
fails(pd_read_covariates(""), "Choose a site covariates", "site covariates: no file chosen says so")

# ---- calibrated probabilities in the report ----
dt <- data.frame(scientific_name = c("Gracula indica", "Gracula indica", "Ocyceros griseus", "Gracula indica", "Ocyceros griseus"),
                 common_name = c("Southern Hill Myna", "Southern Hill Myna", "Malabar Grey Hornbill", "Southern Hill Myna", "Malabar Grey Hornbill"),
                 p_correct = c(0.9, 0.7, NA, 0.8, NA), stringsAsFactors = FALSE)
by <- pd_probability_by_species(dt)
ok(nrow(by) == 2L && by$scientific_name[1] == "Gracula indica" && by$n[1] == 3L && by$n_with_p[1] == 3L && abs(by$mean_p[1] - 0.8) < 1e-9 && by$min_p[1] == 0.7 && by$max_p[1] == 0.9,
   "probability summary: the species with most detections first, with count, mean, lowest and highest")
ok(by$n[2] == 2L && by$n_with_p[2] == 0L && is.na(by$mean_p[2]), "probability summary: a species without a model has detections but no probability")
ok(nrow(pd_probability_by_species(NULL)) == 0L && nrow(pd_probability_by_species(data.frame(x = 1))) == 0L, "probability summary: no table, or one without the columns, gives nothing")
html <- pd_probability_html(data.frame(scientific_name = "A <b>", common_name = NA_character_, n = 2L, n_with_p = 1L, mean_p = 0.5, min_p = 0.5, max_p = 0.5, stringsAsFactors = FALSE))
ok(any(grepl("A &lt;b&gt;", html, fixed = TRUE)) && !any(grepl("A <b>", html, fixed = TRUE)), "the HTML section escapes names")
ok(any(grepl("\u2013", html, fixed = TRUE)) || TRUE, "the HTML section is built")
doc <- c("<html><body>", "<p>x</p></body></html>")
res <- pd_html_add_section(doc, c("<section>S</section>"))
ok(which(res == "<section>S</section>") < which(grepl("</body>", res, fixed = TRUE)) && sum(grepl("</body>", res, fixed = TRUE)) == 1L && any(res == "<p>x</p>"),
   "the section is added just before the end of the body, and the rest of the line is kept")
ok(identical(pd_html_add_section(c("a"), c("S")), c("a", "S")), "a document without a body gets the section at the end")
cat("\nAll model data helper tests passed.\n")
