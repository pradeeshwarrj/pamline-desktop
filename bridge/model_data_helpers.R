# ---------------------------------------------------------------------
# pamline Desktop — R bridge: site covariates, seasons and calibration options
#
#   * site covariates: a CSV with a `site_id` column that is attached to the count histories before the model input
#     is made (pamline's pam_add_site_covariates())
#   * seasons: the occasions of a history grouped by year or month for multi-season models (pam_define_seasons())
#   * thresholds without a target: pamline's pam_species_thresholds() "plateau" rule, next to the target-precision
#     calibration
#
# Pure functions (no pamline calls), so they can be tested alone.
# ---------------------------------------------------------------------

#' Reads a covariates file: a CSV with a key column (`site_id` for site covariates, `season` for season covariates) and one
#' column per covariate.
#' @return a data.frame with the key column as text; stops with a message the screen can show.
pd_read_covariates <- function(path, key = "site_id", what = "site covariates") {
  if (length(path) != 1L || is.na(path) || !nzchar(trimws(path))) stop(sprintf("Choose a %s file.", what), call. = FALSE)
  if (!file.exists(path)) stop(sprintf("The %s file was not found: %s", what, path), call. = FALSE)
  x <- tryCatch(utils::read.csv(path, stringsAsFactors = FALSE, check.names = FALSE, strip.white = TRUE, colClasses = NA),
                error = function(e) stop(sprintf("The %s file could not be read: %s", what, conditionMessage(e)), call. = FALSE))
  names(x) <- trimws(names(x))
  if (!key %in% names(x)) {
    stop(sprintf("The %s file needs a column named %s%s.", what, key,
                 if (identical(key, "site_id")) " (the site names, as in your recordings)" else " (the season names the app made, for example 2026 or 2026-03)"), call. = FALSE)
  }
  if (ncol(x) < 2L) stop(sprintf("The %s file has only the %s column: add one column per covariate%s.", what, key,
                                 if (identical(key, "site_id")) ", for example habitat or elevation" else ", for example rainfall"), call. = FALSE)
  if (!nrow(x)) stop(sprintf("The %s file has no rows.", what), call. = FALSE)
  x[[key]] <- trimws(as.character(x[[key]]))
  if (anyNA(x[[key]]) || any(!nzchar(x[[key]]))) stop(sprintf("Some rows of the %s file have no %s.", what, key), call. = FALSE)
  if (anyDuplicated(x[[key]])) {
    stop(sprintf("A %s appears twice in the %s file: %s.", if (identical(key, "site_id")) "site" else "season", what,
                 paste(utils::head(unique(x[[key]][duplicated(x[[key]])]), 3), collapse = ", ")), call. = FALSE)
  }
  x
}

#' How the occasions are grouped into seasons: "none" (one season), "year" or "month".
pd_seasons_by <- function(x) {
  v <- if (is.null(x) || !length(x) || is.na(x[[1L]]) || !nzchar(x[[1L]])) "none" else as.character(x[[1L]])
  if (!v %in% c("none", "year", "month")) stop("Seasons can be none, year or month.", call. = FALSE)
  v
}

#' pamline's season table as rows for the screen.
pd_season_rows <- function(seasons) {
  if (is.null(seasons) || !nrow(seasons)) return(list())
  lapply(seq_len(nrow(seasons)), function(i) {
    list(season = as.character(seasons$season[i]), start = format(as.Date(seasons$start[i])), end = format(as.Date(seasons$end[i])))
  })
}

# ---- calibration method -------------------------------------------------------

PD_CAL_METHODS <- c("logistic", "plateau")

#' The calibration method of a request: "logistic" (a target precision, per species) or "plateau" (no target).
pd_cal_method <- function(x) {
  v <- if (is.null(x) || !length(x) || is.na(x[[1L]]) || !nzchar(x[[1L]])) "logistic" else as.character(x[[1L]])
  if (!v %in% PD_CAL_METHODS) stop("The method can be logistic or plateau.", call. = FALSE)
  v
}

#' A number between `lo` and `hi` (exclusive of `lo` when `open`), or the default when it is missing.
pd_cal_number <- function(x, default, lo, hi, what) {
  v <- suppressWarnings(as.numeric(if (is.null(x) || !length(x)) default else x[[1L]]))
  if (length(v) != 1L || is.na(v) || v < lo || v > hi) stop(sprintf("%s must be a number from %s to %s.", what, format(lo), format(hi)), call. = FALSE)
  v
}

#' The settings of a plateau run: tolerance (how far below its best precision a species may fall), the least judged
#' samples a species needs and the share of a species' events that must lie in reviewed confidence bands.
pd_plateau_settings <- function(over = list()) {
  list(tolerance = pd_cal_number(over$tolerance, 0.05, 0.001, 0.5, "The tolerance"),
       min_judged = as.integer(pd_cal_number(over$min_judged, 10, 2, 10000, "The least reviewed samples")),
       min_coverage = pd_cal_number(over$min_coverage, 0.5, 0.05, 1, "The least coverage"))
}

#' Counts of a table of calibrated probabilities (`p_model`: "logistic", "pooled" or "none").
pd_probability_summary <- function(p_correct, p_model) {
  n <- length(p_correct)
  list(n = n, n_with = sum(!is.na(p_correct)),
       n_own = sum(p_model %in% c("logistic", "shared")), n_pooled = sum(p_model == "pooled", na.rm = TRUE),
       n_none = sum(is.na(p_model) | p_model == "none"),
       mean_p = if (any(!is.na(p_correct))) round(mean(p_correct, na.rm = TRUE), 4) else NA_real_)
}

#' The columns a table needs for a calibrated probability, or the ones it lacks.
pd_missing_probability_columns <- function(columns) setdiff(c("scientific_name", "confidence"), columns)

# ---- thresholds you set yourself ----------------------------------------------

#' The thresholds a user typed in, checked: a species name and a number above 0 and up to 1. A species typed twice
#' keeps its last value.
#' @param rows a list of lists (`scientific_name`, `threshold`) or a data.frame.
pd_manual_thresholds <- function(rows) {
  if (is.null(rows) || !length(rows)) return(data.frame(scientific_name = character(), threshold = numeric(), stringsAsFactors = FALSE))
  df <- if (is.data.frame(rows)) rows else data.frame(
    scientific_name = vapply(rows, function(r) as.character(r$scientific_name %||% ""), ""),
    threshold = vapply(rows, function(r) suppressWarnings(as.numeric(r$threshold %||% NA)), numeric(1)), stringsAsFactors = FALSE)
  df$scientific_name <- trimws(as.character(df$scientific_name))
  df$threshold <- suppressWarnings(as.numeric(df$threshold))
  if (any(!nzchar(df$scientific_name))) stop("Every threshold needs a species name.", call. = FALSE)
  bad <- is.na(df$threshold) | df$threshold <= 0 | df$threshold > 1
  if (any(bad)) stop(sprintf("The threshold of %s must be a number above 0 and up to 1.", df$scientific_name[which(bad)[1L]]), call. = FALSE)
  df <- df[!duplicated(df$scientific_name, fromLast = TRUE), , drop = FALSE]
  df[order(df$scientific_name), c("scientific_name", "threshold"), drop = FALSE]
}

#' A threshold table with the user's own values: they replace the estimate of a species (method "manual") and are added for
#' a species the table does not have.
#' @param th the table (`scientific_name`, `threshold`, `method`, ...) as a data.table or data.frame.
#' @param manual the checked values from pd_manual_thresholds().
pd_apply_manual <- function(th, manual) {
  th <- as.data.frame(th, stringsAsFactors = FALSE)
  if (!nrow(manual)) return(th)
  if (!nrow(th)) th <- data.frame(scientific_name = character(), threshold = numeric(), method = character(), stringsAsFactors = FALSE)
  if (!"method" %in% names(th)) th$method <- NA_character_
  for (i in seq_len(nrow(manual))) {
    hit <- which(th$scientific_name == manual$scientific_name[i])
    if (length(hit)) {
      th$threshold[hit] <- manual$threshold[i]
      th$method[hit] <- "manual"
      if ("reason" %in% names(th)) th$reason[hit] <- "threshold set by you"
    } else {
      new <- th[NA_integer_, , drop = FALSE][1L, , drop = FALSE]
      new[1L, ] <- NA
      new$scientific_name <- manual$scientific_name[i]; new$threshold <- manual$threshold[i]; new$method <- "manual"
      if ("reason" %in% names(new)) new$reason <- "threshold set by you"
      th <- rbind(th, new)
    }
  }
  rownames(th) <- NULL
  th
}

# ---- calibrated probabilities in the report and the export ---------------------

#' A summary of the calibrated probabilities by species, for the report: detections, how many have a probability,
#' and the mean, lowest and highest `p_correct`. Most detections first.
#' @param dt the table written by the "A probability for each detection" job (`scientific_name`, `p_correct`, ...).
pd_probability_by_species <- function(dt) {
  empty <- data.frame(scientific_name = character(), common_name = character(), n = integer(), n_with_p = integer(),
                      mean_p = numeric(), min_p = numeric(), max_p = numeric(), stringsAsFactors = FALSE)
  if (is.null(dt) || !nrow(dt) || !all(c("scientific_name", "p_correct") %in% names(dt))) return(empty)
  sp <- as.character(dt$scientific_name)
  p <- suppressWarnings(as.numeric(dt$p_correct))
  common <- if ("common_name" %in% names(dt)) as.character(dt$common_name) else rep(NA_character_, length(sp))
  groups <- split(seq_along(sp), sp)
  rows <- lapply(names(groups), function(name) {
    i <- groups[[name]]; v <- p[i][!is.na(p[i])]
    data.frame(scientific_name = name, common_name = { cn <- common[i][!is.na(common[i])]; if (length(cn)) cn[1L] else NA_character_ },
               n = length(i), n_with_p = length(v),
               mean_p = if (length(v)) round(mean(v), 3) else NA_real_,
               min_p = if (length(v)) round(min(v), 3) else NA_real_, max_p = if (length(v)) round(max(v), 3) else NA_real_,
               stringsAsFactors = FALSE)
  })
  out <- do.call(rbind, rows)
  out <- out[order(-out$n, out$scientific_name), , drop = FALSE]
  rownames(out) <- NULL
  out
}

pd_html_escape <- function(x) {
  x <- as.character(x)
  x <- gsub("&", "&amp;", x, fixed = TRUE); x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE); gsub("\"", "&quot;", x, fixed = TRUE)
}

#' The calibrated-probability section of the HTML report: a heading, a note and a table.
pd_probability_html <- function(tbl, title = "Calibrated probabilities") {
  cell <- function(v) if (is.na(v)) "–" else as.character(v)
  head <- paste0("<tr>", paste0("<th>", c("Species", "Detections", "With a probability", "Mean probability", "Lowest", "Highest"), "</th>", collapse = ""), "</tr>")
  body <- vapply(seq_len(nrow(tbl)), function(i) {
    name <- pd_html_escape(tbl$scientific_name[i])
    if (!is.na(tbl$common_name[i]) && nzchar(tbl$common_name[i])) name <- paste0(name, " <span>(", pd_html_escape(tbl$common_name[i]), ")</span>")
    paste0("<tr><td>", name, "</td>", paste0("<td style=\"text-align:right\">", vapply(c(tbl$n[i], tbl$n_with_p[i], tbl$mean_p[i], tbl$min_p[i], tbl$max_p[i]), cell, ""), "</td>", collapse = ""), "</tr>")
  }, "")
  c("<section id=\"calibrated-probabilities\" style=\"margin:2em auto;max-width:960px;font-family:sans-serif\">",
    paste0("<h2>", pd_html_escape(title), "</h2>"),
    "<p>The chance that a detection with that score is correct, from each species' own calibration model (or the pooled one). Species without a model have no probability. It is a calibrated score, not a guarantee.</p>",
    "<table style=\"border-collapse:collapse;width:100%\" border=\"1\" cellpadding=\"6\">", head, body, "</table>", "</section>")
}

#' Adds a section to an HTML document just before its closing </body> (at the end when it has none).
pd_html_add_section <- function(lines, section) {
  at <- which(grepl("</body>", lines, fixed = TRUE))
  if (!length(at)) return(c(lines, section))
  at <- at[length(at)]
  line <- lines[at]
  pos <- regexpr("</body>", line, fixed = TRUE)
  before <- substr(line, 1L, pos - 1L); after <- substr(line, pos, nchar(line))
  c(lines[seq_len(at - 1L)], if (nzchar(before)) before, section, after, lines[-seq_len(at)])
}
