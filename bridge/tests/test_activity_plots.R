# Tests for the Activity step helpers. Run from the project folder:
#   Rscript bridge/tests/test_activity_plots.R
source(file.path("bridge", "activity_plots.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
if (!requireNamespace("data.table", quietly = TRUE)) { cat("SKIP: needs data.table\n"); quit(status = 0L) }

# default species: the most detected first, ties by name, at most n
sp <- data.table::data.table(scientific_name = c("C c", "A a", "B b", "D d"), events = c(5, 50, 50, 1))
ok(identical(act_default_species(sp, 2L), c("A a", "B b")), "the most detected species come first, ties by name")
ok(identical(act_default_species(sp, 10L), c("A a", "B b", "C c", "D d")), "fewer species than n: all of them")
ok(length(act_default_species(NULL)) == 0 && length(act_default_species(sp[0])) == 0, "no species: nothing")

# height follows the number of panels, three to a row
ok(act_plot_height(1) == act_plot_height(3), "one to three species share a row")
ok(act_plot_height(4) > act_plot_height(3), "a fourth species adds a row")
ok(abs(act_plot_height(12) - (4 * 2.3 + 1)) < 1e-9, "twelve species: four rows")
ok(act_plot_height(0) >= 3.2 && act_plot_height(1000) <= 40, "the height stays between 3.2 and 40 inches")

# peak hour from a density table
dens <- data.table::data.table(
  species = rep(c("A", "B"), each = 4), hour = rep(c(5, 6, 7, 8), 2),
  density = c(0.1, 0.4, 0.2, 0.1, 0.3, 0.2, 0.1, 0.05), reliable = c(rep(TRUE, 4), rep(FALSE, 4)))
pk <- act_peak_hours(dens)
ok(pk[species == "A", peak_hour] == 6 && pk[species == "B", peak_hour] == 5, "peak hour is where the density is highest")
ok(pk[species == "A", reliable] && !pk[species == "B", reliable], "a curve is reliable only when all its points are")
ok(NROW(act_peak_hours(dens[0])) == 0, "an empty density gives an empty table")

# per-species summary of a pooled activity table
act <- data.table::data.table(
  species = rep("A", 3), scientific_name = "A a", period = c(5L, 6L, 7L),
  n_detections = c(2L, 9L, 4L), detections_per_hour = c(0.5, 3, 1))
sm <- act_species_summary(act)
ok(sm$n_detections == 15 && sm$busiest == 6L, "summary: total detections and the busiest period")

# panel titles and the three-column layout
lab <- act_panel_label(c("Psittacula columboides_Malabar Parakeet (n = 80)", "Other species", "Gracula indica_Southern Hill Myna"), width = 20)
ok(startsWith(lab[1], "Psittacula columboides\n") && grepl("\n", lab[1], fixed = TRUE), "title: scientific name, then the wrapped common name on new lines")
ok(identical(lab[2], "Other species"), "a title without an underscore is kept")
if (requireNamespace("ggplot2", quietly = TRUE)) {
  d <- data.frame(x = rep(1:3, 8), y = rep(1:3, 8), species = rep(paste0("Genus sp", 1:8, "_Common name ", 1:8), each = 3))
  f <- ggplot2::ggplot(d, ggplot2::aes(x, y)) + ggplot2::geom_line() + ggplot2::facet_wrap(~ species, scales = "free_y")
  g <- act_tidy_facets(f)
  lay <- ggplot2::ggplot_build(g)$layout$layout
  ok(max(lay$COL) == 3 && max(lay$ROW) == 3, "eight panels are laid out in three columns")
  ok(identical(g$facet$params$free$y, TRUE) && identical(g$facet$params$free$x, FALSE), "the facet keeps its free y scale")
  plain <- ggplot2::ggplot(d, ggplot2::aes(x, y)) + ggplot2::geom_line()
  ok(identical(act_tidy_facets(plain), plain), "a plot without facets is returned unchanged")
}

# saving a picture
if (requireNamespace("ggplot2", quietly = TRUE)) {
  p <- ggplot2::ggplot(data.frame(x = 1:3, y = c(1, 3, 2)), ggplot2::aes(x, y)) + ggplot2::geom_line()
  f <- file.path(tempdir(), "act_test", "plot.png")
  out <- act_save_plot(p, f, n_panels = 6)
  ok(identical(out, f) && file.exists(f) && file.size(f) > 1000, "a picture is saved, creating its folder")
}
# fresh picture names, and clearing the older ones of a group
d <- file.path(tempdir(), "act_names"); dir.create(d, showWarnings = FALSE)
for (f in c("daily_hour_101010.png", "daily_day_101011.png", "heatmap_101012.png", "keep.txt")) file.create(file.path(d, f))
act_clear_plots(d, "daily")
ok(identical(sort(list.files(d)), c("heatmap_101012.png", "keep.txt")), "clearing a group removes only its pictures")
ok(grepl("^daily_hour_[0-9]{6}[.]png$", basename(act_new_path(d, "daily_hour"))), "a new picture name carries the time")

# one picture per species: file names carry the scientific and the common name
ok(identical(act_species_file(c("Gracula religiosa_Common Hill Myna", "Aplonis panayensis albiris_Asian Glossy Starling",
                                "Psittacula columboides_Malabar Parakeet", "Otus alius")),
             c("Gracula_religiosa__Common_Hill_Myna", "Aplonis_panayensis_albiris__Asian_Glossy_Starling",
               "Psittacula_columboides__Malabar_Parakeet", "Otus_alius")),
   "species file names: Genus_species__Common_name, scientific name alone when there is no common name")
ok(identical(act_species_file("Myophonus horsfieldii_Malabar Whistling-Thrush"), "Myophonus_horsfieldii__Malabar_Whistling_Thrush"),
   "other characters become underscores")

if (requireNamespace("ggplot2", quietly = TRUE)) {
  d <- data.frame(species = rep(c("Gracula religiosa_Common Hill Myna", "Ocyceros griseus_Malabar Grey Hornbill",
                                  "Eumyias albicaudatus_Nilgiri Flycatcher"), each = 4),
                  x = rep(1:4, 3), y = c(1, 3, 2, 4, 2, 2, 3, 1, 5, 1, 1, 2))
  draw <- function(rows) {
    if (any(grepl("Nilgiri", rows$species))) stop("too few detections")   # a species that cannot be drawn
    ggplot2::ggplot(rows, ggplot2::aes(x, y)) + ggplot2::geom_line() + ggplot2::facet_wrap(~ species)
  }
  dir <- file.path(tempdir(), "act_per_species", "daily_hour")
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  file.create(file.path(dir, "Old_species__Old.png"))
  one <- act_save_per_species(d, draw, dir, dpi = 72)
  ok(identical(sort(basename(one$paths)), c("Gracula_religiosa__Common_Hill_Myna.png", "Ocyceros_griseus__Malabar_Grey_Hornbill.png")),
     "one picture per species that can be drawn")
  ok(identical(sort(list.files(dir)), sort(basename(one$paths))), "older pictures of that folder are removed")
  ok(identical(one$skipped, "Eumyias albicaudatus_Nilgiri Flycatcher"), "a species that cannot be drawn is skipped and named")
  ok(all(file.size(one$paths) > 1000), "the pictures are real PNG files")

  # pamline hands over data.tables with a `species` column and several rows per species: each picture
  # must get its own species' rows (inside a data.table's brackets `species` is the column).
  dt <- data.table::as.data.table(d)
  attr(dt, "by") <- "hour"
  seen <- list()
  draw_dt <- function(rows) {
    seen[[length(seen) + 1L]] <<- list(species = unique(as.character(rows$species)), n = nrow(rows), by = attr(rows, "by"))
    ggplot2::ggplot(rows, ggplot2::aes(x, y)) + ggplot2::geom_line()
  }
  dir2 <- file.path(tempdir(), "act_per_species", "daily_dt")
  two <- act_save_per_species(dt, draw_dt, dir2, dpi = 72)
  ok(length(two$paths) == 3L, "data.table: one picture for each of the three species")
  ok(identical(vapply(seen, `[[`, "", "species"), sort(unique(d$species))), "data.table: each picture gets its own species")
  ok(all(vapply(seen, `[[`, 0L, "n") == 4L), "data.table: each picture gets all rows of its species and no others")
  ok(all(vapply(seen, function(s) identical(s$by, "hour"), TRUE)), "data.table: pamline's `by` attribute is kept")
  ok(length(unique(tools::md5sum(two$paths))) == 3L, "data.table: the three pictures differ")
}
cat("all activity helper tests passed\n")
