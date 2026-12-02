# ---------------------------------------------------------------------
# Day vs night box plots for the Visualize step.
#
# pamline draws the day/night comparison as bars of the mean. The app draws
# it as box-and-whisker plots of every analysed window instead, so the
# spread of each index is visible and not only its mean. pamline itself is
# not changed: the summaries come from pamline, and this only reads the raw
# window values pamline wrote (soundscape_raw.csv) and assigns Day/Night the
# same way pam_soundscape_summarise() does.
#
#   sc_window_phase(raw, master, cfg)   one row per window with grid, hour, diel_phase
#   sc_phase_boxplots(win, out_dir)     writes diel_phase_<index>.png, returns the plots
# ---------------------------------------------------------------------

SC_INDICES <- c("aci", "adi", "aeve", "bio", "h", "m", "ndsi")   # as in pam_soundscape_summarise()

# Raw window values with the local hour and Day/Night of every window.
sc_window_phase <- function(raw, master, cfg) {
  dt_raw <- data.table::copy(data.table::as.data.table(raw))
  dt_master <- data.table::copy(data.table::as.data.table(master))
  if (!"file_id" %in% names(dt_master)) {
    nm <- intersect(c("file_name", "filename"), names(dt_master))[1]
    if (is.na(nm)) stop("The scan table has no file_id, file_name or filename column.")
    dt_master[, file_id := tools::file_path_sans_ext(get(nm))]
  }
  if (!"start_time" %in% names(dt_master)) stop("The scan table has no start_time column.")

  meta_cols <- intersect(c("file_id", "grid", "start_time"), names(dt_master))
  dt <- merge(dt_raw, unique(dt_master[, meta_cols, with = FALSE], by = "file_id"), by = "file_id", all.x = TRUE)

  sc <- cfg$soundscape %||% cfg$settings$soundscape
  tz <- cfg$filenames$timezone %||% sc$timezone %||% "Asia/Kolkata"
  day_hours <- as.numeric(unlist(sc$day_hours %||% c(6, 17)))

  parse_utc <- function(ts) {
    if (inherits(ts, "POSIXct")) return(ts)
    res <- suppressWarnings(as.POSIXct(ts, tz = "UTC"))
    if (any(is.na(res))) res <- suppressWarnings(as.POSIXct(ts, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
    res
  }
  dt[, window_start_sec := as.numeric(window_start_sec)]
  dt[, window_utc := parse_utc(start_time) + window_start_sec]
  dt[, hour := as.integer(format(window_utc, tz = tz, "%H"))]
  dt[, diel_phase := ifelse(hour >= day_hours[1] & hour <= day_hours[2], "Day", "Night")]
  dt[]
}

# One box plot per index: a box for Day and one for Night at each site.
# Boxes show the median and quartiles, whiskers reach the furthest value
# within 1.5 x the interquartile range, and points beyond are outliers.
sc_phase_boxplots <- function(win, out_dir = NULL, indices = NULL) {
  indices <- indices %||% intersect(SC_INDICES, names(win))
  plots <- list()
  for (idx in indices) {
    p_dt <- win[is.finite(get(idx)) & !is.na(grid), .(grid = as.character(grid), diel_phase, y_val = get(idx))]
    if (!nrow(p_dt)) next   # e.g. an index that comes out empty
    p <- ggplot2::ggplot(p_dt, ggplot2::aes(x = grid, y = y_val, fill = diel_phase)) +
      ggplot2::geom_boxplot(position = ggplot2::position_dodge2(preserve = "total"), width = 0.7,
                            outlier.size = 0.7, outlier.alpha = 0.35, linewidth = 0.4) +
      ggplot2::labs(
        title = paste0("Day vs. Night Phase Comparison: ", toupper(idx)),
        subtitle = "Box: median and quartiles. Whiskers: up to 1.5 x IQR. Points: outliers. Every analysed window.",
        x = "Grid", y = toupper(idx), fill = "Diel Phase"
      ) +
      ggplot2::scale_fill_manual(values = c("Day" = "#E69F00", "Night" = "#2B5C8F")) +
      ggplot2::theme_minimal() +
      ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 12),
                     plot.subtitle = ggplot2::element_text(size = 8, color = "grey40"))
    plots[[idx]] <- p
    if (!is.null(out_dir)) {
      dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
      ggplot2::ggsave(file.path(out_dir, paste0("diel_phase_", idx, ".png")), plot = p,
                      width = 7, height = 4.5, dpi = 300)
    }
  }
  plots
}
