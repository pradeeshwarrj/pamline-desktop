# ---------------------------------------------------------------------
# Helpers for the Activity step: activity patterns, the date-by-hour heatmap and
# richness (pamline's pam_activity, pam_activity_grid and pam_richness, and their
# plots). pamline draws one panel per species, so the pictures need a height that
# follows the number of species, and a sensible default species selection.
#
#   act_default_species(species_tab, n)   the n most detected species
#   act_plot_height(n_panels)             picture height in inches for that many panels
#   act_save_plot(p, path, n_panels)      save a ggplot as PNG; returns the path
#   act_peak_hours(density)               the hour at which each species peaks
#   act_species_summary(act)              one row per species from a pam_activity table
# ---------------------------------------------------------------------

ACT_COLUMNS <- 3L          # panels per row in pamline's faceted plots

# The names of the n most detected species. `species_tab` has scientific_name and events.
act_default_species <- function(species_tab, n = 12L) {
  if (is.null(species_tab) || !NROW(species_tab)) return(character())
  tab <- data.table::as.data.table(species_tab)
  tab <- tab[order(-events, scientific_name)]
  utils::head(tab$scientific_name, n)
}

# Height of a faceted picture: 3 panels per row, about 2.3 inches a row, plus room for the axis.
act_plot_height <- function(n_panels, columns = ACT_COLUMNS, row_in = 2.3, base_in = 1) {
  rows <- max(1L, ceiling(max(1L, n_panels) / columns))
  min(40, max(3.2, rows * row_in + base_in))
}

# Pictures get a new file name each time (name_HHMMSS.png) so the window never shows a stale one
# from its cache; the older pictures of the same group (daily, heatmap, richness) are removed first.
act_clear_plots <- function(dir, group) {
  if (dir.exists(dir)) unlink(list.files(dir, pattern = paste0("^", group, "_.*[.]png$"), full.names = TRUE))
  invisible(TRUE)
}
act_new_path <- function(dir, name) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  file.path(dir, sprintf("%s_%s.png", name, format(Sys.time(), "%H%M%S")))
}

act_save_plot <- function(p, path, n_panels = 1L, width = 9, dpi = 150, height = act_plot_height(n_panels)) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  ggplot2::ggsave(path, plot = p, width = width, height = height, dpi = dpi, limitsize = FALSE)
  path
}

# A panel title "Genus species_Common name (n = 80)" on lines that fit a panel: the scientific name,
# then the common name wrapped.
act_panel_label <- function(x, width = 26) {
  vapply(as.character(x), function(s) {
    parts <- strsplit(s, "_", fixed = TRUE)[[1]]
    if (length(parts) < 2) return(paste(strwrap(s, width), collapse = "\n"))
    paste(c(parts[1], paste(strwrap(paste(parts[-1], collapse = " "), width), collapse = "\n")), collapse = "\n")
  }, character(1), USE.NAMES = FALSE)
}

# pamline lets ggplot2 choose the number of columns, which squeezes long titles. Lay a faceted plot out
# in 3 columns with wrapped titles, keeping its scales; a plot without facets is returned as it is.
act_tidy_facets <- function(p, columns = ACT_COLUMNS) {
  fac <- p$facet
  vars <- names(fac$params$facets)
  if (!inherits(fac, "FacetWrap") || !length(vars)) return(p)
  free <- fac$params$free
  scales <- if (isTRUE(free$x) && isTRUE(free$y)) "free" else if (isTRUE(free$y)) "free_y" else if (isTRUE(free$x)) "free_x" else "fixed"
  p + ggplot2::facet_wrap(vars, ncol = columns, scales = scales,
                          labeller = ggplot2::as_labeller(act_panel_label))
}

# The hour at which each species' density curve is highest. `density` is the table from
# pam_activity_density() (species, hour, rate, density, n_detections, reliable).
act_peak_hours <- function(density) {
  d <- data.table::as.data.table(density)
  if (!NROW(d)) return(data.table::data.table(species = character(), peak_hour = numeric(), reliable = logical()))
  d <- d[is.finite(density)]
  if (!NROW(d)) return(data.table::data.table(species = character(), peak_hour = numeric(), reliable = logical()))
  d[, .(peak_hour = round(hour[which.max(density)], 1), reliable = all(reliable %in% TRUE)), by = species]
}

# One row per species from a pooled pam_activity() table: detections, and the busiest period.
act_species_summary <- function(act) {
  a <- data.table::as.data.table(act)
  if (!NROW(a)) return(data.table::data.table())
  a[, .(n_detections = sum(n_detections),
        busiest = period[which.max(ifelse(is.finite(detections_per_hour), detections_per_hour, -Inf))][1]),
    by = .(species, scientific_name)][order(-n_detections)]
}
