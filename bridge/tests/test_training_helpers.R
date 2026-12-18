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
                 common_name = c("Malabar Grey Hornbill", "Malabar Grey-Hornbill", "Malabar Grey Hornbill3", NA, "Asian Koel"),
                 scientific_name = c("Ducula bicolor", NA, NA, "Eudynamys scolopaceus", NA), stringsAsFactors = FALSE)
ok(identical(tr_box_label(tb), c("Malabar Grey Hornbill", "Malabar Grey-Hornbill", "Malabar Grey Hornbill3", "Eudynamys scolopaceus", "Asian Koel")), "a box's label is its common name, else its scientific name")
r <- tr_rename_labels(tb, c("Malabar Grey-Hornbill", "Malabar Grey Hornbill3"), "Malabar Grey Hornbill")
ok(r$n == 2L && all(r$tbl$common_name[1:3] == "Malabar Grey Hornbill"), "several labels merge into one")
ok(all(r$tbl$scientific_name[1:3] == "Ducula bicolor"), "merged boxes take the scientific name of the label they join")
ok(identical(r$tbl[4:5, ], tb[4:5, ]), "other boxes are not changed")
r <- tr_rename_labels(tb, "Eudynamys scolopaceus", "Asian Koel")
ok(r$n == 1L && r$tbl$common_name[4] == "Asian Koel" && r$tbl$scientific_name[4] == "Eudynamys scolopaceus", "a label from the scientific name gets a common name; its scientific name stays")
ok(tr_rename_labels(tb, "Nothing here", "X")$n == 0L, "an unknown label changes nothing")
fails(tr_rename_labels(tb, character(), "X"), "renaming needs a label")
fails(tr_rename_labels(tb, "Asian Koel", "  "), "renaming needs a new label")

# ---- Train step ----
ok(identical(tr_train_env_dir("/app/data/models", "/def"), "/app/data/venvs/birdnet-training"), "training env sits next to the app's models folder")
ok(identical(tr_train_env_dir("C:\\a\\models\\", "/def"), "C:/a/venvs/birdnet-training"), "a trailing separator does not matter")
ok(identical(tr_train_env_dir(NULL, "/def"), "/def") && identical(tr_train_env_dir("", "/def"), "/def"), "without the app's folder pamline's default is used")
ok(identical(tr_model_name(" My_Model-2 "), "My_Model-2"), "a model name is trimmed")
fails(tr_model_name("../x"), "a model name cannot leave its folder")
fails(tr_model_name(""), "a model name is needed")
fails(tr_model_name("a b"), "a model name has no spaces")
ok(identical(tr_train_output("/p/training/models", "M1"), "/p/training/models/M1/M1"), "model output prefix")

spec <- list(epochs = list(type = "int"), learning_rate = list(type = "dbl"), mixup = list(type = "lgl"),
             crop_mode = list(type = "chr", choices = c("center", "first", "segments", "smart")))
p <- tr_train_params(list(epochs = "60", learning_rate = 0.001, mixup = TRUE, crop_mode = "first"), spec)
ok(identical(p$epochs, 60L) && p$learning_rate == 0.001 && isTRUE(p$mixup) && p$crop_mode == "first", "training settings are typed")
p <- tr_train_params(list(epochs = NULL, learning_rate = "", mixup = FALSE, crop_mode = NA), spec)
ok(length(p) == 0L, "empty values and switches that are off are left to the Analyzer")
ok(length(tr_train_params(NULL, spec)) == 0L, "no settings, no options")
fails(tr_train_params(list(epochs = 2.5), spec), "epochs must be whole")
fails(tr_train_params(list(learning_rate = "fast"), spec), "a rate must be a number")
fails(tr_train_params(list(crop_mode = "middle"), spec), "a choice must be known")
fails(tr_train_params(list(mixup = "yes"), spec), "a switch must be true or false")
fails(tr_train_params(list(seed = 1), spec), "unknown settings are refused")

s <- tr_split_chunk("", "Epoch 1/5\nloading 'A':  40%|##\r")
ok(identical(s$lines, c("Epoch 1/5", "loading 'A':  40%|##")) && identical(s$carry, ""), "lines end at \\n and \\r")
s <- tr_split_chunk("", "Epoch 1/5\nloading 'A':  4")
ok(identical(s$lines, "Epoch 1/5") && identical(s$carry, "loading 'A':  4"), "an unfinished line is carried over")
s2 <- tr_split_chunk(s$carry, "0%|\n")
ok(identical(s2$lines, "loading 'A':  40%|"), "the carried part is joined to the next chunk")

kept <- tr_train_keep(c("2026 I0000 tensorflow noise", "Loading training data...", "loading 'Swainson's Thrush': 100%|####| 9/9",
                        "loading 'A':  50%|##", "Epoch 3/50", "12/32 \u2501\u2501 1s - AUPRC: 0.5 - loss: 0.2",
                        "32/32 \u2501\u2501 3s - AUPRC: 0.5 - AUROC: 0.6 - loss: 0.2 - val_AUPRC: 0.4 - val_AUROC: 0.5 - val_loss: 0.3",
                        "Best AUPRC: 0.9, Best AUROC: 0.95, Best Loss: 0.1 (epoch 40/50)", "\033[31mTraceback (most recent call last):\033[0m"))
ok(length(kept) == 6L && kept[1] == "Loading training data..." && grepl("val_AUPRC", kept[4]) && kept[6] == "Traceback (most recent call last):",
   "only phases, epoch scores, the summary and errors are kept")
kept3 <- tr_train_keep(c("...Training with a learning rate of 0.01.", "Epoch 5: early stopping",
                         "Restoring model weights from the end of the best epoch: 3.", "Model Evaluation:",
                         "The classifier is saved in C:/m/M.tflite", "Downloading acoustic model v2.4 (pb):  40%|####"))
ok(length(kept3) == 6L, "the BirdNET-Analyzer 3.0 phase lines are kept")

if (requireNamespace("yaml", quietly = TRUE)) {
  md <- file.path(tempfile("models"))
  dir.create(file.path(md, "M1"), recursive = TRUE); dir.create(file.path(md, "M2"))
  yaml::write_yaml(list(finished = "2026-12-01 10:00:00", exit_status = 0L, elapsed_min = 3,
                        best = list(auprc = 0.8, auroc = 0.9, epoch = 20L, n_epochs = 50L),
                        test = list(auprc = 0.7, f1_opt = 0.6), effective = list(n_labels = 4L)), file.path(md, "M1", "M1_run.yml"))
  writeLines("x", file.path(md, "M1", "M1.tflite"))
  yaml::write_yaml(list(finished = "2026-12-02 10:00:00", exit_status = 1L), file.path(md, "M2", "M2_run.yml"))
  m <- tr_models_list(md)
  ok(length(m) == 2L && m[[1]]$name == "M2" && !m[[1]]$ok && m[[2]]$ok && m[[2]]$best_auprc == 0.8 && m[[2]]$test_f1 == 0.6 &&
       is.na(m[[1]]$best_auprc), "trained models are listed newest first with their scores")
  ok(length(tr_models_list(file.path(md, "none"))) == 0L, "no models folder, no models")
  yaml::write_yaml(list(finished = "2026-12-03 10:00:00", exit_status = 0L, cache_mode = "save",
                        params = list(hidden_units = 512L, dropout = 0.25, learning_rate = 0.001),
                        best = list(loss = 0.12), effective = list(n_train = 300L, n_val = 75L)), file.path(md, "M2", "M2_run.yml"))
  writeLines("x", file.path(md, "M2", "M2_cache.npz"))
  m2 <- tr_models_list(md)[[1]]
  ok(m2$hidden_units == 512 && m2$dropout == 0.25 && m2$learning_rate == 0.001 && is.na(m2$batch_size) && m2$best_loss == 0.12 &&
       m2$n_train == 300 && m2$cache_mode == "save" && grepl("M2_cache.npz$", m2$cache_file), "a run lists its settings and its cache")
  cl <- tr_caches_list(md)
  ok(length(cl) == 1L && cl[[1]]$model == "M2", "caches in the models folder are listed")
  ok(length(tr_caches_list(file.path(md, "none"))) == 0L, "no models folder, no caches")
  ok(is.null(tr_cache_args(NULL)$mode) && is.null(tr_cache_args(list(cache_mode = "off"))$mode), "the cache is off by default")
  ok(identical(tr_cache_args(list(cache_mode = "save")), list(mode = "save", file = NULL)), "save uses pamline's file name")
  ok(identical(tr_cache_args(list(cache_mode = "load", cache_file = cl[[1]]$path))$file, cl[[1]]$path), "load trains on the chosen cache")
  fails(tr_cache_args(list(cache_mode = "load")), "load needs a file")
  fails(tr_cache_args(list(cache_mode = "load", cache_file = file.path(md, "none.npz"))), "load needs a file that exists")
  fails(tr_cache_args(list(cache_mode = "load", cache_file = file.path(md, "M1", "M1.tflite"))), "load needs a .npz file")
  fails(tr_cache_args(list(cache_mode = "keep")), "unknown cache modes are refused")
}
sp_csv <- tempfile(fileext = ".csv")
writeLines(c("\ufeffScientific name,Common name,notes", "Megapodius nicobariensis,Nicobar Megapode,x", ",Frog sp.,", "Ocyceros griseus,,"), sp_csv, useBytes = FALSE)
ok(identical(tr_species_file_labels(sp_csv), c("Megapodius nicobariensis_Nicobar Megapode", "Frog sp.", "Ocyceros griseus")),
   "a species CSV gives scientific_common labels, or the one name it has")
sp_txt <- tempfile(fileext = ".txt")
writeLines(c("Eumyias albicaudatus_Nilgiri Flycatcher", "BN123\tMyophonus horsfieldii\tMalabar Whistling-Thrush", "Ocyceros griseus\tMalabar Grey Hornbill", "", "Frog sp."), sp_txt)
ok(identical(tr_species_file_labels(sp_txt), c("Eumyias albicaudatus_Nilgiri Flycatcher", "Myophonus horsfieldii_Malabar Whistling-Thrush",
                                               "Ocyceros griseus_Malabar Grey Hornbill", "Frog sp.")),
   "labels files, tab-separated lists (with or without ids) and plain names are read")
ok(length(tr_species_file_labels(file.path(tempdir(), "missing.csv"))) == 0L, "a missing species list gives no names")
# repeated training
ok(tr_repeat_count(NULL) == 1L && tr_repeat_count(5) == 5L && tr_repeat_count("3") == 3L && tr_repeat_count(10) == 10L, "repeat: 1 by default, whole numbers up to 10")
fails(tr_repeat_count(0), "repeat: 0 is refused")
fails(tr_repeat_count(11), "repeat: more than 10 is refused")
fails(tr_repeat_count("many"), "repeat: a word is refused")
ok(identical(tr_repeat_names("Check", 1L), "Check") && identical(tr_repeat_names("Check", 3L), c("Check_run01", "Check_run02", "Check_run03")),
   "repeat: one run keeps the name, several are <name>_run01 ... as pamline names them")
fails(tr_repeat_names(strrep("a", 62), 2L), "repeat: a name too long for _run01 is refused")
rec <- list(best = list(auprc = 0.9, auroc = 0.95, loss = 0.2, epoch = 12), elapsed_min = 3.5)
row <- tr_repeat_row(2, "/m/Check_run02/Check_run02", "ok", rec)
ok(row$run == 2L && row$name == "Check_run02" && row$auprc == 0.9 && row$best_epoch == 12 && row$elapsed_min == 3.5, "repeat: a row holds the run's best scores")
ok(is.na(tr_repeat_row(1, "/m/x/x", "error", NULL)$auprc), "repeat: a run without a record has no scores")
rows <- list(tr_repeat_row(1, "/m/a", "ok", list(best = list(auprc = 0.8, auroc = 0.9, loss = 0.4, epoch = 5))),
             tr_repeat_row(2, "/m/b", "ok", list(best = list(auprc = 1.0, auroc = 0.95, loss = 0.2, epoch = 9))),
             tr_repeat_row(3, "/m/c", "error", NULL))
sm <- tr_repeat_summary(rows)
ok(length(sm) == 3L && sm[[1]]$metric == "auprc" && sm[[1]]$n == 2L && abs(sm[[1]]$mean - 0.9) < 1e-9 && sm[[1]]$min == 0.8 && sm[[1]]$max == 1.0 &&
     abs(sm[[1]]$sd - stats::sd(c(0.8, 1.0))) < 1e-9, "repeat: the summary covers only the runs that finished")
ok(is.na(tr_repeat_summary(rows[3])[[1]]$mean) && tr_repeat_summary(rows[3])[[1]]$n == 0L && is.na(tr_repeat_summary(rows[1])[[1]]$sd), "repeat: no finished run gives no mean; one run gives no spread")
cat("all training helper tests passed\n")
