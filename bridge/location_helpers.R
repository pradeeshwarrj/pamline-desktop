# ---------------------------------------------------------------------
# Helpers for the "Species for my study area" card (Process step).
#
# The species list itself is made by pamline::pam_species_list() (BirdNET's
# location model). These functions are the small pieces around it, kept apart
# from run_job.R so they can be tested without the app:
#   loc_months_of_range()  months covered by processing.date_range
#   loc_places()           the deployment places (rounded, no repeats)
#   loc_label_match()      how many listed species a model's labels contain
#   loc_rel_path()         a path relative to the project folder
#   loc_write_list()       the list the user kept, as csv, plus how it was made
# ---------------------------------------------------------------------

# Months (1-12) of a date range such as c("2026-03-26", "2026-04-20") -> 3:4.
# Wraps over the year end (Nov to Feb gives 11, 12, 1, 2); a range of a year or
# more gives every month. NULL when the range is not two valid dates.
loc_months_of_range <- function(dr) {
  dr <- unlist(dr)
  if (length(dr) != 2L) return(NULL)
  d <- tryCatch(as.Date(as.character(dr), optional = TRUE), error = function(e) as.Date(c(NA, NA)))
  if (length(d) != 2L || anyNA(d) || d[2] < d[1]) return(NULL)
  if (as.numeric(d[2] - d[1]) >= 365) return(1:12)
  m <- as.integer(format(seq(d[1], d[2], by = "day"), "%m"))
  sort(unique(m))
}

# Places of a deployment table: latitude and longitude rounded to 0.01 degrees,
# repeated places once. `dropped` counts rows without usable coordinates.
loc_places <- function(dep) {
  lat <- suppressWarnings(as.numeric(dep$latitude)); lon <- suppressWarnings(as.numeric(dep$longitude))
  ok <- !is.na(lat) & !is.na(lon) & lat >= -90 & lat <= 90 & lon >= -180 & lon <= 180
  pts <- unique(data.frame(latitude = round(lat[ok], 2), longitude = round(lon[ok], 2)))
  rownames(pts) <- NULL
  list(points = pts, dropped = sum(!ok), n_rows = length(lat))
}

# How many of the species a model's labels file contains. Labels are one species
# per line, "Genus species_Common name"; only the scientific name is compared
# (case-insensitive). Returns n_match, n_total, the names that were not found
# (first 15) and whether the file could be read.
loc_label_match <- function(scientific, labels_file) {
  scientific <- unique(as.character(scientific))
  if (is.null(labels_file) || length(labels_file) != 1L || is.na(labels_file) || !file.exists(labels_file)) {
    return(list(read = FALSE, n_match = NA_integer_, n_total = length(scientific), missing = character()))
  }
  lines <- trimws(readLines(labels_file, warn = FALSE, encoding = "UTF-8"))
  lines <- sub("^﻿", "", lines[nzchar(lines)])
  known <- tolower(sub("_.*$", "", lines))
  found <- tolower(scientific) %in% known
  list(read = TRUE, n_match = sum(found), n_total = length(scientific),
       missing = utils::head(scientific[!found], 15L))
}

# `path` relative to `root` (with forward slashes) when it is inside it, else as given.
loc_rel_path <- function(path, root) {
  p <- gsub("\\\\", "/", normalizePath(path, winslash = "/", mustWork = FALSE))
  r <- sub("/+$", "", gsub("\\\\", "/", normalizePath(root, winslash = "/", mustWork = FALSE)))
  if (startsWith(tolower(p), paste0(tolower(r), "/"))) substr(p, nchar(r) + 2L, nchar(p)) else p
}

# Write the species the user kept to <dir>/species_list.csv, and how the list was
# made to <dir>/species_list.json. `rows` is a data.frame with scientific_name,
# common_name, probability and n_points. Returns the csv path.
loc_write_list <- function(rows, params, dir) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  rows <- as.data.frame(rows, stringsAsFactors = FALSE)
  keep <- intersect(c("scientific_name", "common_name", "probability", "n_points"), names(rows))
  csv <- file.path(dir, "species_list.csv")
  utils::write.csv(rows[, keep, drop = FALSE], csv, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  jsonlite::write_json(c(params, list(n_species = nrow(rows), created = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))),
                       file.path(dir, "species_list.json"), auto_unbox = TRUE, pretty = TRUE, digits = NA, na = "null")
  csv
}
