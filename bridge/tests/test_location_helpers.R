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
writeLines(c(paste0(intToUtf8(0xFEFF), "Gracula religiosa_Common Hill Myna"), "Psittacula columboides_Malabar Parakeet", "Engine_Engine", ""), lab)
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
# Linux does not tidy a path that does not exist: normalizePath() keeps a doubled slash as it is (Windows
# collapses it), which is what file.path("<folder>/", "metadata") makes. Run the same checks with that behaviour.
local({
  assign("normalizePath", function(path, winslash = "/", mustWork = NA) path, envir = globalenv())
  on.exit(rm("normalizePath", envir = globalenv()))
  ok(identical(loc_rel_path("/data/proj//metadata/a.csv", "/data/proj/"), "metadata/a.csv"), "a doubled slash from a folder joined with a trailing slash is tidied (as on Linux)")
  ok(identical(loc_rel_path("/data/proj/metadata/a.csv", "/data/proj//"), "metadata/a.csv"), "a trailing double slash on the project folder is tidied (as on Linux)")
  ok(identical(loc_rel_path("/data/proj/metadata/a.csv", "/data/proj"), "metadata/a.csv"), "a plain path is made relative (as on Linux)")
  ok(identical(loc_rel_path("/data/elsewhere//x.csv", "/data/proj"), "/data/elsewhere/x.csv"), "a path outside the project stays absolute, with its slashes tidied (as on Linux)")
  ok(identical(loc_rel_path("//server/share/proj//metadata/a.csv", "//server/share/proj"), "metadata/a.csv"), "a network path keeps its leading // (as on Linux)")
})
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
# ---- matching the geomodel V4.0 species to the detection model's species ----
v4 <- data.frame(birdnet_id = c("BN1", "BN2", "BN3", "BN4", "BN5", "BN6", "BN7"),
                 scientific_name = c("Tachyspiza badia", "Acridotheres tristis", "Ardea ibis", "Foo baz", "Canis lupus", "Twin one", "Twin two"),
                 common_name = c("Shikra", "Common Myna", "Western Cattle Egret", "Odd Bird", "Wolf", "Twin", "Twin"),
                 stringsAsFactors = FALSE)
aliases <- data.frame(alias = c("accipiter badius", "bubulcus ibis"), birdnet_id = c("BN1", "BN3"), stringsAsFactors = FALSE)
det <- data.frame(scientific = c("Accipiter badius", "Acridotheres tristis", "Bubulcus ibis", "Foo bar", "Human vocal", "Zzz yyy", "Qq ww"),
                  common = c("Shikra", "Common Myna", "Cattle Egret", "Odd Bird", "Human vocal", "Nothing", "Twin"), stringsAsFactors = FALSE)
cross <- loc_v4_crosswalk(det, v4, aliases)
ok(identical(cross$birdnet_id, c("BN1", "BN2", "BN3", "BN4", NA, NA, NA)), "species are matched by scientific name, former name and common name")
ok(identical(cross$how, c("alias", "scientific", "alias", "common", "sound", NA, NA)), "how each species was matched is recorded; sound classes are marked")
ok(is.na(cross$birdnet_id[7]), "a common name shared by two geomodel species is not used")
ok(loc_v4_crosswalk(det, v4, aliases[0, ])$how[1] == "common", "without aliases the common name still finds Shikra")

found <- data.frame(birdnet_id = c("BN1", "BN2", "BN5"), scientific_name = c("Tachyspiza badia", "Acridotheres tristis", "Canis lupus"),
                    common_name = c("Shikra", "Common Myna", "Wolf"), probability = c(0.9, 0.8, 0.5), n_points = c(2L, 1L, 1L), stringsAsFactors = FALSE)
rows <- loc_v4_rows(found, cross)
ok(identical(rows$scientific_name, c("Accipiter badius", "Acridotheres tristis", "Canis lupus")), "the list carries the detection model's names")
ok(identical(rows$in_model, c(TRUE, TRUE, FALSE)) && identical(rows$v4_scientific_name[1], "Tachyspiza badia"), "species the detection model lacks are marked, the geomodel's name is kept")
ok(identical(rows$probability, c(0.9, 0.8, 0.5)) && identical(rows$birdnet_id[1], "BN1"), "chances and ids are kept")
ok(all(is.na(loc_v4_rows(found, NULL)$in_model)) && identical(loc_v4_rows(found, NULL)$scientific_name, found$scientific_name), "without labels the geomodel's names are kept and in_model is unknown")
two <- rbind(cross[1, ], transform(cross[1, ], scientific = "Accipiter badiuss", common = "Shikra B"))
ok(nrow(loc_v4_rows(found[1, ], two)) == 2L, "a geomodel species that is two species in the detection model gives two rows")

# files
lab_det <- tempfile(fileext = ".txt")
writeLines(c(paste0(intToUtf8(0xFEFF), "Accipiter badius_Shikra"), "Human vocal_Human vocal", "Aus bus"), lab_det)
ld <- loc_read_labels(lab_det)
ok(identical(ld$scientific, c("Accipiter badius", "Human vocal", "Aus bus")) && is.na(ld$common[3]) && ld$common[1] == "Shikra", "the detection model's labels are read (BOM, missing common name)")
ok(is.null(loc_read_labels(NULL)) && is.null(loc_read_labels(file.path(tempdir(), "none.txt"))), "unreadable labels give NULL")
# the lines of a labels file, for the "what do you hear?" lists
lab_lines <- tempfile(fileext = ".txt")
writeLines(c(paste0(intToUtf8(0xFEFF), "Accipiter badius_Shikra"), "", "  Human vocal_Human vocal  ", "   ", "Aus bus"), lab_lines)
ok(identical(loc_label_lines(lab_lines), c("Accipiter badius_Shikra", "Human vocal_Human vocal", "Aus bus")), "label lines have no byte-order mark, blanks or spaces around them")
ok(identical(loc_label_lines(NULL), character()) && identical(loc_label_lines(NA_character_), character()) &&
   identical(loc_label_lines(file.path(tempdir(), "none.txt")), character()),
   "no file, NA (what pamline gives for the stock model) or a missing file give no lines, not an error")
empty_file <- tempfile(fileext = ".txt"); invisible(file.create(empty_file))
ok(identical(loc_label_lines(empty_file), character()), "an empty labels file gives no lines")
lab_v4 <- tempfile(fileext = ".txt")
writeLines(c("BN00001\tAbeillia abeillei\tEmerald-chinned Hummingbird", "BN00002\tNo common"), lab_v4)
lv <- loc_read_v4_labels(lab_v4)
ok(identical(lv$birdnet_id, c("BN00001", "BN00002")) && lv$common_name[1] == "Emerald-chinned Hummingbird" && is.na(lv$common_name[2]), "the geomodel's labels are read")
al <- loc_read_aliases(file.path("bridge", "data", "birdnet_taxonomy_aliases.csv"))
ok(nrow(al) > 1000 && identical(names(al), c("alias", "birdnet_id")), "the shipped alias table is read")
ok(unname(al$birdnet_id[match("accipiter badius", al$alias)]) == "BN09847", "the shipped table knows that Accipiter badius is the Shikra of the geomodel")
ok(nrow(loc_read_aliases(file.path(tempdir(), "none.csv"))) == 0L, "a missing alias table gives an empty table")
cat("all location helper tests passed\n")
