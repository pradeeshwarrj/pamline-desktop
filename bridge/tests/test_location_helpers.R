# Tests for the helpers of the "Species for my study area" card. Run from the project folder:
#   Rscript bridge/tests/test_location_helpers.R
source(file.path("bridge", "location_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }

# ---- months of a date range ----
ok(identical(loc_months_of_range(c("2026-03-26", "2026-04-20")), 3:4), "a range gives its months")
ok(identical(loc_months_of_range(c("2026-04-05", "2026-04-08")), 4L), "a range inside one month gives that month")
ok(identical(loc_months_of_range(list("2025-11-20", "2026-02-10")), c(1L, 2L, 11L, 12L)), "a range over the year end wraps")
ok(identical(loc_months_of_range(c("2025-03-01", "2026-03-01")), 1:12), "a year or more gives every month")
ok(is.null(loc_months_of_range(NULL)) && is.null(loc_months_of_range(list())), "no range gives NULL")
ok(is.null(loc_months_of_range("2026-03-26")), "one date gives NULL")
ok(is.null(loc_months_of_range(c("2026-04-20", "2026-03-26"))), "a range that ends before it starts gives NULL")
ok(is.null(loc_months_of_range(c("not a date", "2026-03-26"))), "a bad date gives NULL")

# ---- places ----
dep <- data.frame(latitude = c("10.401", "10.404", "7", NA, "95", "abc"), longitude = c("77", "77.004", "93.8", "5", "10", "1"))
p <- loc_places(dep)
ok(nrow(p$points) == 2L && identical(p$points$latitude, c(10.4, 7)), "places are rounded and repeated ones used once")
ok(p$dropped == 3L && p$n_rows == 6L, "rows without usable coordinates are counted")
ok(nrow(loc_places(data.frame(latitude = NA, longitude = NA))$points) == 0L, "no usable place gives an empty table")

# ---- labels ----
lab <- tempfile(fileext = ".txt")
writeLines(c("﻿Gracula religiosa_Common Hill Myna", "Psittacula columboides_Malabar Parakeet", "Engine_Engine", ""), lab)
m <- loc_label_match(c("Gracula religiosa", "psittacula columboides", "Aus bus", "Aus bus"), lab)
ok(m$read && m$n_match == 2L && m$n_total == 3L, "names are compared with the model's labels, ignoring case and repeats")
ok(identical(m$missing, "Aus bus"), "the names that are not in the model are listed")
ok(!loc_label_match("Aus bus", file.path(tempdir(), "no_labels.txt"))$read, "a missing labels file is reported, not an error")
ok(!loc_label_match("Aus bus", NULL)$read, "no labels file is reported, not an error")
many <- loc_label_match(sprintf("Aus bus%02d", 1:40), lab)
ok(length(many$missing) == 15L, "at most 15 missing names are returned")

# ---- paths ----
root <- file.path(tempdir(), "proj")
ok(identical(loc_rel_path(file.path(root, "metadata", "species_list.csv"), root), "metadata/species_list.csv"), "a path inside the project is made relative")
ok(identical(loc_rel_path(file.path(paste0(root, "/"), "metadata", "a.csv"), paste0(root, "/")), "metadata/a.csv"), "a trailing slash on the project folder does not matter")
other <- file.path(tempdir(), "elsewhere", "x.csv")
ok(!startsWith(loc_rel_path(other, root), "metadata") && grepl("elsewhere/x.csv$", loc_rel_path(other, root)), "a path outside the project stays absolute")

# ---- writing the kept list ----
d <- file.path(tempdir(), "loc_meta")
rows <- data.frame(scientific_name = c("Gracula religiosa", "Psittacula columboides"),
                   common_name = c("Common Hill Myna", "Malabar Parakeet"),
                   probability = c(0.5, 0.25), n_points = c(2L, 1L), extra = 1:2, stringsAsFactors = FALSE)
csv <- loc_write_list(rows, list(mode = "sites", months = I(3:5), threshold = 0.03, model = "BirdNET geo model v2.4"), d)
back <- utils::read.csv(csv, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
ok(identical(names(back), c("scientific_name", "common_name", "probability", "n_points")) && nrow(back) == 2L, "the list is written with the four columns only")
ok(identical(back$scientific_name, rows$scientific_name), "the names are kept")
meta <- jsonlite::read_json(file.path(d, "species_list.json"))
ok(meta$n_species == 2L && identical(unlist(meta$months), 3:5) && meta$threshold == 0.03, "how the list was made is written next to it")
ok(file.exists(file.path(d, "species_list.csv")), "the csv is where it is expected")
cat("all location helper tests passed\n")
