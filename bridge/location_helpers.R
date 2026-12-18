# ---------------------------------------------------------------------
# Helpers for the "Species for my study area" card (Process step).
#
# The species list itself is made by the app (bridge/geomodel_v4.py, the BirdNET+
# Geomodel V4.0). These functions are the small pieces around it, kept apart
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
  lines <- sub(paste0("^", intToUtf8(0xFEFF)), "", lines[nzchar(lines)])
  known <- tolower(sub("_.*$", "", lines))
  found <- tolower(scientific) %in% known
  list(read = TRUE, n_match = sum(found), n_total = length(scientific),
       missing = utils::head(scientific[!found], 15L))
}

# ---- BirdNET Geomodel V4.0: matching its species to the detection model's species ----
# V4.0 names its species after BirdNET taxonomy v0.5 (BirdNET ids), the detection model
# (v2.4) after an older list, so about 300 species have a different scientific name
# (Shikra is Accipiter badius in the detection model, Tachyspiza badia in V4.0). Process
# compares names, so the list the app saves has to carry the detection model's names.
#   loc_read_labels()      the detection model's labels file as scientific/common names
#   loc_read_v4_labels()   the geomodel's labels (id, scientific name, common name; tabs)
#   loc_read_aliases()     bridge/data/birdnet_taxonomy_aliases.csv (former name -> id)
#   loc_v4_crosswalk()     which V4.0 species each detection-model species is
#   loc_v4_rows()          the geomodel's result in the detection model's names

# The lines of a labels file ("Genus species_Common name" per line), without a byte-order
# mark or blank lines. character(0) when the file is missing, NA or unreadable.
loc_label_lines <- function(labels_file) {
  if (is.null(labels_file) || length(labels_file) != 1L || is.na(labels_file) || !file.exists(labels_file)) return(character())
  lines <- tryCatch(readLines(labels_file, warn = FALSE, encoding = "UTF-8"), error = function(e) character())
  lines <- trimws(sub(paste0("^", intToUtf8(0xFEFF)), "", lines))
  lines[nzchar(lines)]
}

# The detection model's labels ("Genus species_Common name" per line) as a data.frame
# with scientific and common (NA when a line has no common name). NULL if unreadable.
loc_read_labels <- function(labels_file) {
  lines <- loc_label_lines(labels_file)
  if (!length(lines)) return(NULL)
  data.frame(scientific = sub("_.*$", "", lines),
             common = ifelse(grepl("_", lines, fixed = TRUE), sub("^[^_]*_", "", lines), NA_character_),
             stringsAsFactors = FALSE)
}

# The geomodel's labels: tab separated BirdNET id, scientific name, common name.
loc_read_v4_labels <- function(file) {
  lines <- readLines(file, warn = FALSE, encoding = "UTF-8")
  lines <- lines[nzchar(trimws(lines))]
  parts <- strsplit(lines, "\t", fixed = TRUE)
  data.frame(birdnet_id = vapply(parts, `[`, "", 1L),
             scientific_name = vapply(parts, function(p) if (length(p) >= 2L) p[2L] else NA_character_, ""),
             common_name = vapply(parts, function(p) if (length(p) >= 3L) p[3L] else NA_character_, ""),
             stringsAsFactors = FALSE)
}

# Former scientific names of the geomodel's species: columns alias (lower case), birdnet_id.
loc_read_aliases <- function(file) {
  if (!file.exists(file)) return(data.frame(alias = character(), birdnet_id = character(), stringsAsFactors = FALSE))
  utils::read.csv(file, stringsAsFactors = FALSE, colClasses = "character", fileEncoding = "UTF-8")
}

# For each species of the detection model (`det`: scientific, common) the BirdNET id of the
# geomodel species it is, found by (1) the same scientific name, (2) a former name from
# `aliases`, (3) the same common name when that name belongs to one geomodel species only.
# Returns det with birdnet_id (NA when none) and how ("scientific", "alias", "common",
# "sound" for classes that are not species, or NA).
loc_v4_crosswalk <- function(det, v4, aliases) {
  sci <- tolower(trimws(det$scientific))
  id <- v4$birdnet_id[match(sci, tolower(v4$scientific_name))]
  how <- ifelse(is.na(id), NA_character_, "scientific")
  need <- is.na(id)
  if (any(need) && nrow(aliases)) {
    a <- aliases$birdnet_id[match(sci, aliases$alias)]
    got <- need & !is.na(a)
    id[got] <- a[got]; how[got] <- "alias"; need <- is.na(id)
  }
  if (any(need)) {
    v4_common <- tolower(trimws(v4$common_name))
    once <- !is.na(v4_common) & nzchar(v4_common) & !(duplicated(v4_common) | duplicated(v4_common, fromLast = TRUE))
    det_common <- tolower(trimws(det$common))
    hit <- match(det_common, v4_common[once])
    got <- need & !is.na(hit)
    id[got] <- v4$birdnet_id[once][hit[got]]; how[got] <- "common"; need <- is.na(id)
  }
  # classes that are not species (Dog, Engine, Human vocal, ...) have one name for both fields
  same <- !is.na(det$common) & tolower(trimws(det$common)) == sci
  how[need & (same | !grepl(" ", sci, fixed = TRUE))] <- "sound"
  cbind(det, birdnet_id = id, how = how, stringsAsFactors = FALSE)
}

# The geomodel's species (`found`: birdnet_id, scientific_name, common_name, probability,
# n_points) in the detection model's names. A species the detection model has becomes one
# row (more than one if it has several there) with in_model TRUE; a species it lacks keeps
# the geomodel's names with in_model FALSE. Without a crosswalk (labels unreadable) every
# row keeps the geomodel's names and in_model is NA. Columns: scientific_name, common_name,
# probability, n_points, birdnet_id, v4_scientific_name, in_model.
loc_v4_rows <- function(found, cross) {
  found <- as.data.frame(found, stringsAsFactors = FALSE)
  base <- data.frame(scientific_name = found$scientific_name, common_name = found$common_name,
                     probability = found$probability, n_points = found$n_points,
                     birdnet_id = found$birdnet_id, v4_scientific_name = found$scientific_name,
                     in_model = rep(NA, nrow(found)), stringsAsFactors = FALSE)
  if (is.null(cross)) return(base)
  cross <- cross[!is.na(cross$birdnet_id), , drop = FALSE]
  out <- list()
  for (i in seq_len(nrow(found))) {
    hit <- cross[cross$birdnet_id == found$birdnet_id[i], , drop = FALSE]
    if (nrow(hit)) {
      out[[i]] <- data.frame(scientific_name = hit$scientific, common_name = hit$common,
                             probability = found$probability[i], n_points = found$n_points[i],
                             birdnet_id = found$birdnet_id[i], v4_scientific_name = found$scientific_name[i],
                             in_model = TRUE, stringsAsFactors = FALSE)
    } else {
      out[[i]] <- transform(base[i, , drop = FALSE], in_model = FALSE)
    }
  }
  res <- do.call(rbind, out)
  rownames(res) <- NULL
  res
}

# `path` relative to `root` (with forward slashes) when it is inside it, else as given.
loc_rel_path <- function(path, root) {
  # forward slashes, and no doubled slash: Linux leaves "folder//file" as it is for a path that does not exist
  # (Windows collapses it), which is what file.path("folder/", "file") makes. A leading "//" (a network path) stays.
  tidy <- function(x) gsub("(?<!^)/{2,}", "/", gsub("\\\\", "/", normalizePath(x, winslash = "/", mustWork = FALSE)), perl = TRUE)
  p <- tidy(path)
  r <- sub("/+$", "", tidy(root))
  if (startsWith(tolower(p), paste0(tolower(r), "/"))) substr(p, nchar(r) + 2L, nchar(p)) else p
}

# Write the species the user kept to <dir>/species_list.csv, and how the list was
# made to <dir>/species_list.json. `rows` is a data.frame with scientific_name,
# common_name, probability and n_points. Returns the csv path.
loc_write_list <- function(rows, params, dir) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  rows <- as.data.frame(rows, stringsAsFactors = FALSE)
  keep <- intersect(c("scientific_name", "common_name", "probability", "n_points", "birdnet_id", "v4_scientific_name"), names(rows))
  csv <- file.path(dir, "species_list.csv")
  utils::write.csv(rows[, keep, drop = FALSE], csv, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  jsonlite::write_json(c(params, list(n_species = nrow(rows), created = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))),
                       file.path(dir, "species_list.json"), auto_unbox = TRUE, pretty = TRUE, digits = NA, na = "null")
  csv
}
