# Tests for the BirdNET model helpers (interpreter default, official BirdNET 3.0). Run from the project folder:
#   Rscript bridge/tests/test_model_helpers.R
source(file.path("bridge", "model_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }

# ---- interpreter ----
ok(identical(PD_DEFAULT_LIBRARY, "litert"), "LiteRT is the app's default")
ok(identical(pd_effective_library(NULL), "litert") && identical(pd_effective_library(NA), "litert") &&
     identical(pd_effective_library(""), "litert") && identical(pd_effective_library(character()), "litert"),
   "no interpreter in the settings file gives LiteRT")
ok(identical(pd_effective_library("tflite"), "tflite") && identical(pd_effective_library("litert"), "litert"),
   "an interpreter named in the settings file is kept")

# ---- what can be downloaded ----
ok(is.null(pd_v3_problem("fp32", "en_us")) && is.null(pd_v3_problem("fp16", "de")), "fp32 and fp16 in a listed language are fine")
ok(!is.null(pd_v3_problem("int8", "en_us")), "there is no int8 file for BirdNET 3.0")
ok(!is.null(pd_v3_problem("fp32", "xx")) && !is.null(pd_v3_problem("fp32", character())), "an unknown language is refused")
ok(length(PD_V3_LANGUAGES) == 29L && "en_us" %in% PD_V3_LANGUAGES, "29 label languages, with en_us")
ok(identical(PD_V3_PRECISIONS$precision, c("fp32", "fp16")) && PD_V3_PRECISIONS$size_mb[1] > PD_V3_PRECISIONS$size_mb[2], "fp32 is the larger file")

# ---- the download call ----
a <- pd_v3_download_args("S/pam_birdnet_predict.py", "fp16", "de", "D:/models/birdnet-3.0")
ok(identical(a[1:3], c("-u", "S/pam_birdnet_predict.py", "--stock")) && "--download" %in% a, "the stock model is downloaded by pamline's script")
ok(identical(a[match("--version", a) + 1], "3.0") && identical(a[match("--precision", a) + 1], "fp16") &&
     identical(a[match("--lang", a) + 1], "de") && identical(a[match("--app-data", a) + 1], "D:/models/birdnet-3.0"),
   "version, precision, language and folder are passed")
ok(identical(a[match("--library", a) + 1], "onnx"), "the interpreter is ONNX Runtime unless told otherwise")
ok(identical(pd_v3_download_args("S", "fp32", "en_us", "D", library = "litert")[-(1:2)][match("--library", pd_v3_download_args("S", "fp32", "en_us", "D", library = "litert")[-(1:2)]) + 1], "litert"),
   "LiteRT can be asked for")

f <- pd_v3_fetch_args("S/fetch_v3_model.py", "fp16", "D:/models/birdnet-3.0")
ok(identical(f[1:2], c("-u", "S/fetch_v3_model.py")) && identical(f[match("--precision", f) + 1], "fp16") &&
     identical(f[match("--app-data", f) + 1], "D:/models/birdnet-3.0") && as.integer(f[match("--connections", f) + 1]) > 1L,
   "the model file is fetched over several connections")

ok(identical(f[match("--library", f) + 1], "onnx") &&
     identical(pd_v3_fetch_args("S", "fp32", "D", library = "litert")[match("--library", pd_v3_fetch_args("S", "fp32", "D", library = "litert")) + 1], "litert"),
   "the fetch script is told which file to get (onnx by default)")
ok(identical(pd_v3_download_library(NULL), "onnx") && identical(pd_v3_download_library("litert"), "litert") &&
     identical(pd_v3_download_library("tflite"), "tflite") && identical(pd_v3_download_library("onnx"), "onnx"),
   "3.0 is downloaded for onnx unless the project says litert or tflite")
ok(pd_v3_size_mb("fp32", "onnx") == 540 && pd_v3_size_mb("fp16", "onnx") == 270 &&
     pd_v3_size_mb("fp32", "litert") == 350 && pd_v3_size_mb("fp16", "litert") == 170, "sizes per interpreter")
ok(identical(pd_default_library_for("birdnet_v3.0", "1.3.1"), "onnx") && identical(pd_default_library_for("birdnet_v3.0", "1.3.0"), "litert") &&
     identical(pd_default_library_for("birdnet_v2.4", "1.3.1"), "litert") && identical(pd_default_library_for(NULL, "1.3.1"), "litert"),
   "onnx for 3.0 on pamline 1.3.1 or later; litert for 2.4 and custom models")

# ---- progress ----
d <- tempfile(); dir.create(file.path(d, "a", "b"), recursive = TRUE)
writeBin(raw(1000), file.path(d, "a", "x.bin")); writeBin(raw(500), file.path(d, "a", "b", "y.bin"))
ok(pd_dir_bytes(d) == 1500 && pd_dir_bytes(file.path(d, "nothing")) == 0, "folder size counts nested files; a missing folder is 0")
ok(pd_download_progress(50, 100)$done == 50 && pd_download_progress(50, 100)$total == 100, "progress follows the bytes found")
ok(pd_download_progress(500, 100)$done < 100, "progress never reads done before the model is checked")

# ---- the script's output ----
ok(identical(pd_v3_model_path(c("loading", "PAMDOWNLOAD model=/m/acoustic-models/v3.0/tf/model-fp32.tflite")),
             "/m/acoustic-models/v3.0/tf/model-fp32.tflite"), "the model path is read from the output")
ok(is.na(pd_v3_model_path(c("Traceback", "ValueError"))) && is.na(pd_v3_model_path(character())), "no path when the script did not finish")

# ---- the note of a finished download ----
dir <- tempfile()
ok(nrow(pd_v3_downloads(dir)) == 0L, "no folder, no downloads")
pd_v3_write_note(dir, "fp32", "en_us", "/m/x.tflite", 11725L)
pd_v3_write_note(dir, "fp16", "de")
h <- pd_v3_downloads(dir)
ok(nrow(h) == 2L && all(c("fp32", "fp16") %in% h$precision), "each precision and language is its own download")
ok(h$n_species[h$precision == "fp32"] == 11725L && is.na(h$n_species[h$precision == "fp16"]), "the species count is kept when known")
writeLines("{ not json", file.path(dir, "downloaded_fp32_fr.json"))
ok(nrow(pd_v3_downloads(dir)) == 2L, "a damaged note is ignored")
ok(pd_v3_project_ready(list(model = "birdnet_v3.0", precision = "fp32", lang = "en_us"), dir), "a project on the downloaded choice is ready")
ok(pd_v3_project_ready(list(model = "birdnet_v3.0"), dir), "precision and language default to fp32 and en_us")
ok(!pd_v3_project_ready(list(model = "birdnet_v3.0", precision = "fp32", lang = "fr"), dir), "another language is not downloaded yet")
ok(!pd_v3_project_ready(list(model = "custom", precision = "fp32", lang = "en_us"), dir), "a custom classifier is not the stock model")
ok(identical(basename(pd_v3_labels_path(dir, "de")), "de.txt") && identical(basename(dirname(pd_v3_labels_path(dir, "de"))), "labels"),
   "species names sit in labels/<language>.txt")

cat("\nAll model helper tests passed.\n")
