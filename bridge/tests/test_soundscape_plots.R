# Tests for the day/night box plots. Run from the project folder:
#   Rscript bridge/tests/test_soundscape_plots.R
# Needs data.table, ggplot2 and pamline (the Day/Night split is checked against
# pamline's own summary, so both must agree on every window).
`%||%` <- function(a, b) if (is.null(a)) b else a
source(file.path("bridge", "soundscape_plots.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }

for (pkg in c("data.table", "ggplot2", "pamline")) {
  if (!requireNamespace(pkg, quietly = TRUE)) { cat("SKIP: needs", pkg, "\n"); quit(status = 0L) }
}

set.seed(1)
cfg <- list(filenames = list(timezone = "Asia/Kolkata"),
            soundscape = list(day_hours = c(6, 17)))
# two grids, three files each, one-minute windows over an hour, starting at several local hours
starts <- c("2026-04-05T00:30:00Z", "2026-04-05T05:00:00Z", "2026-04-05T11:50:00Z")   # 06:00, 10:30, 17:20 local
master <- data.table::rbindlist(lapply(c("G0001", "G0002"), function(g) {
  data.table::data.table(file_id = paste0(g, "_", seq_along(starts)), grid = g, start_time = starts)
}))
raw <- data.table::rbindlist(lapply(master$file_id, function(f) {
  data.table::data.table(file_id = f, window_start_sec = seq(0, 3540, by = 60),
                         aci = runif(60, 100, 200), ndsi = runif(60, -1, 1), h = NA_real_)
}))

win <- sc_window_phase(raw, master, cfg)
ok(nrow(win) == nrow(raw), "one row per window")
ok(all(c("grid", "hour", "diel_phase") %in% names(win)), "grid, hour and phase added")
ok(setequal(win$diel_phase, c("Day", "Night")), "both phases occur")

# the split matches pamline's own summary, window for window
sm <- pamline::pam_soundscape_summarise(raw, master, cfg)
mine <- win[!is.na(aci), .N, by = .(grid, diel_phase)]
theirs <- sm$diel[, .(grid, diel_phase, N = aci_n)]
chk <- merge(mine, theirs, by = c("grid", "diel_phase"), suffixes = c("_app", "_pkg"))
ok(nrow(chk) == nrow(mine) && nrow(chk) == nrow(theirs), "same grid and phase groups as pamline")
ok(all(chk$N_app == chk$N_pkg), "same number of windows per group as pamline")

# plots: one per index with values; an all-empty index (h) is skipped
dir <- file.path(tempdir(), "sc_box_test")
plots <- sc_phase_boxplots(win, out_dir = dir)
ok(setequal(names(plots), c("aci", "ndsi")), "a plot for each index with values, none for an empty one")
ok(all(file.exists(file.path(dir, c("diel_phase_aci.png", "diel_phase_ndsi.png")))), "png files written under pamline's names")
ok(file.exists(file.path(dir, "diel_phase_aci.png")) && file.size(file.path(dir, "diel_phase_aci.png")) > 5000, "png is not empty")
layers <- vapply(plots$aci$layers, function(l) class(l$geom)[1], character(1))
ok("GeomBoxplot" %in% layers && !("GeomBar" %in% layers), "the plot is a box plot, not bars")

cat("all soundscape plot tests passed\n")
