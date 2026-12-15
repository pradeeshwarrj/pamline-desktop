# Tests for the Workflow C helpers. Run from the project folder:
#   Rscript bridge/tests/test_training_helpers.R
source(file.path("bridge", "training_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
fails <- function(expr, what) { r <- tryCatch({ expr; FALSE }, error = function(e) TRUE); ok(r, what) }

# folders
d <- tr_dirs("/p/proj")
ok(identical(d$annotations, "/p/proj/training/label_project/annotations.csv"), "default annotations file")
ok(identical(d$clips, "/p/proj/training/clips") && identical(d$test, "/p/proj/training/clips_test"), "default clips and test folders")
d2 <- tr_dirs("/p/proj", list(clips_dir = "/x/clips/"))
ok(identical(d2$test, "/x/clips_test"), "test folder follows a chosen clips folder (trailing slash removed)")
d3 <- tr_dirs("/p/proj", list(clips_dir = "/x/c", test_dir = "/y/t", label_dir = "/z/l"))
ok(identical(d3$test, "/y/t") && identical(d3$annotations, "/z/l/annotations.csv"), "every folder can be chosen")
ok(identical(tr_dirs("/p", list(clips_dir = ""))$clips, "/p/training/clips"), "an empty folder means the default")

# clip arguments
a <- tr_clips_args(NULL)
ok(a$clip_s == 3 && a$mode == "annotation" && a$class_name == "label" && a$multi_species == "each" &&
     a$test_fraction == 0 && a$format == "wav" && isTRUE(a$mono) && !a$dry_run, "defaults are the label tool's")
a <- tr_clips_args(list(clip_s = "5", test_fraction = 0.15, noise = "per_file", mode = "tile", keep_last = TRUE), dry_run = TRUE)
ok(a$clip_s == 5 && a$test_fraction == 0.15 && a$noise == "per_file" && a$mode == "tile" && a$keep_last && a$dry_run, "settings are read and typed")
fails(tr_clips_args(list(mode = "everything")), "an unknown mode is refused")
fails(tr_clips_args(list(test_fraction = 0.95)), "a test share above 0.9 is refused")
fails(tr_clips_args(list(clip_s = "abc")), "a clip length that is not a number is refused")
fails(tr_clips_args(list(format = "mp3")), "an output format other than wav or flac is refused")
fails(tr_clips_args(list(keep_last = "yes")), "a yes/no setting must be true or false")
ok(!"annotations" %in% names(tr_clips_args(list(annotations = "x"))), "unknown settings are not passed on")
ok(is.null(tr_clips_args(NULL)$complete_files), "no fully labelled recordings by default")
ok(identical(tr_clips_args(list(complete_files = list("a.wav", " b.wav ", "", "a.wav")))$complete_files, c("a.wav", "b.wav")), "fully labelled recordings are cleaned")

# rows
ok(identical(tr_rows(NULL), list()) && identical(tr_rows(data.frame()), list()), "no rows: an empty list")
ok(nrow(tr_rows(data.frame(a = 1:500), 200L)) == 200L, "rows are cut to the limit")
# common folder of the label session's recordings
ok(identical(tr_common_dir(c("E:/a/b/x.wav", "E:/a/b/c/y.wav")), "E:/a/b"), "deepest folder holding every recording")
ok(identical(tr_common_dir(c("E:\\a\\x.wav", "E:\\b\\y.wav")), "E:/"), "Windows paths on different folders share the drive")
ok(identical(tr_common_dir(c("/data/a/x.wav", "/data/b/y.wav")), "/data"), "Unix paths")
ok(is.null(tr_common_dir(character())) && is.null(tr_common_dir(NA)), "no recordings: NULL")
if (requireNamespace("yaml", quietly = TRUE)) {
  sd <- file.path(tempdir(), "lab_session"); dir.create(sd, showWarnings = FALSE)
  yaml::write_yaml(list(version = 1L, recordings = list(list(path = "/r/s1/a.wav", name = "a.wav"), list(path = "/r/s2/b.wav", name = "b.wav"))), file.path(sd, "session.yml"))
  ok(identical(tr_session_audio_dir(sd), "/r"), "recordings folder read from session.yml")
  ok(is.null(tr_session_audio_dir(file.path(tempdir(), "nothing_here"))), "no session: NULL")
  yaml::write_yaml(list(version = 1L, recordings = list(list(path = "/r/a.wav", name = "a.wav", done = TRUE), list(path = "/r/b.wav", name = "b.wav", done = FALSE))), file.path(sd, "session.yml"))
  ok(identical(tr_session_done(sd), "a.wav"), "recordings marked done in the label session")
  ok(identical(tr_session_done(file.path(tempdir(), "nothing_here")), character()), "no session: none done")
}

# export targets follow pam_label_write(): a folder for audacity and one file per recording
ok(identical(tr_export_target("/l", "raven", FALSE), "/l/exports/annotations.selections.txt"), "Raven: one file")
ok(identical(tr_export_target("/l", "csv", FALSE), "/l/exports/annotations.csv"), "CSV: one file")
ok(identical(tr_export_target("/l", "audacity", FALSE), "/l/exports/audacity"), "Audacity: a folder")
ok(identical(tr_export_target("/l", "raven", TRUE), "/l/exports/raven"), "one file per recording: a folder")
# renaming and merging labels
tb <- data.frame(file = "a.wav", start_s = 1:5, end_s = 2:6,
                 common_name = c("Pied Imperial Pigeon", "Pied Imperial-Pigeon", "Pied Imperial Pigeon3", NA, "Asian Koel"),
                 scientific_name = c("Ducula bicolor", NA, NA, "Eudynamys scolopaceus", NA), stringsAsFactors = FALSE)
ok(identical(tr_box_label(tb), c("Pied Imperial Pigeon", "Pied Imperial-Pigeon", "Pied Imperial Pigeon3", "Eudynamys scolopaceus", "Asian Koel")), "a box's label is its common name, else its scientific name")
r <- tr_rename_labels(tb, c("Pied Imperial-Pigeon", "Pied Imperial Pigeon3"), "Pied Imperial Pigeon")
ok(r$n == 2L && all(r$tbl$common_name[1:3] == "Pied Imperial Pigeon"), "several labels merge into one")
ok(all(r$tbl$scientific_name[1:3] == "Ducula bicolor"), "merged boxes take the scientific name of the label they join")
ok(identical(r$tbl[4:5, ], tb[4:5, ]), "other boxes are not changed")
r <- tr_rename_labels(tb, "Eudynamys scolopaceus", "Asian Koel")
ok(r$n == 1L && r$tbl$common_name[4] == "Asian Koel" && r$tbl$scientific_name[4] == "Eudynamys scolopaceus", "a label from the scientific name gets a common name; its scientific name stays")
ok(tr_rename_labels(tb, "Nothing here", "X")$n == 0L, "an unknown label changes nothing")
fails(tr_rename_labels(tb, character(), "X"), "renaming needs a label")
fails(tr_rename_labels(tb, "Asian Koel", "  "), "renaming needs a new label")
cat("all training helper tests passed\n")
