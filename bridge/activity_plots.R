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
#   act_species_file(species)             file name for a species: Genus_species__Common_name
#   act_save_per_species(data, draw, dir) one picture per species in its own folder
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

# A file name (without .png) for a species label "Genus species_Common name": the scientific name and
# the common name joined by a double underscore, every other character that is not a letter or digit
# replaced by "_": "Gracula religiosa_Common Hill Myna" -> "Gracula_religiosa__Common_Hill_Myna".
act_species_file <- function(species) {
  clean <- function(x) gsub("^_+|_+$", "", gsub("[^[:alnum:]]+", "_", x))
  vapply(as.character(species), function(s) {
    sci <- clean(sub("_.*$", "", s))
    com <- if (grepl("_", s, fixed = TRUE)) clean(sub("^[^_]*_", "", s)) else ""
    out <- if (nzchar(com)) paste0(sci, "__", com) else sci
    if (nzchar(out)) out else "species"
  }, character(1), USE.NAMES = FALSE)
}

# One picture per species (the "one picture per species" switch), in its own folder `dir`, whose older
# pictures are removed first. `draw` gets the rows of one species and returns a ggplot. Pictures are
# 6 x 4 inches at 300 dpi, for papers and slides. A species whose plot cannot be drawn (too few
# detections for a curve, say) is skipped and returned in `skipped`, not an error.
# Returns list(dir, paths, skipped).
act_save_per_species <- function(data, draw, dir, width = 6, height = 4, dpi = 300) {
  if (dir.exists(dir)) unlink(list.files(dir, pattern = "[.]png$", full.names = TRUE))
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  # The row numbers are worked out outside `data[ ]`: inside a data.table's brackets a name such as
  # `species` means the table's column, not a variable of this function.
  labels <- as.character(data$species)
  names_all <- sort(unique(labels))
  files <- make.unique(act_species_file(names_all), sep = "_")
  paths <- character()
  skipped <- character()
  for (k in seq_along(names_all)) {
    this <- names_all[k]
    row_ids <- which(labels == this)
    rows <- data[row_ids, ]
    p <- tryCatch(draw(rows), error = function(e) NULL)
    if (is.null(p)) {
      skipped <- c(skipped, this)
      next
    }
    path <- file.path(dir, paste0(files[k], ".png"))
    ok <- tryCatch({
      act_save_plot(act_tidy_facets(p, columns = 1L), path, width = width, height = height, dpi = dpi)
      TRUE
    }, error = function(e) FALSE)
    if (ok) paths <- c(paths, path) else skipped <- c(skipped, this)
  }
  list(dir = dir, paths = paths, skipped = skipped)
}
