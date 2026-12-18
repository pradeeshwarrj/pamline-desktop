# ---------------------------------------------------------------------
# pamline Desktop — R bridge: the BirdNET model settings
#
#   * the interpreter for the TFLite models (birdnet: library): LiteRT is the
#     app's default, because the bundled engine has no TensorFlow
#   * the official BirdNET 3.0 (birdnet: model: "birdnet_v3.0"), a stock model that
#     the Python `birdnet` package downloads: what the app asks of it, how it
#     notes that a download finished, and which downloads exist
#
# Pure functions (no pamline calls), so they can be tested alone.
# ---------------------------------------------------------------------

# The interpreter the app uses when a settings file does not name one. pamline's own
# default is "tflite" (TensorFlow), which the bundled engine does not contain.
PD_DEFAULT_LIBRARY <- "litert"

# The first pamline that can run the official BirdNET 3.0 on ONNX Runtime (`birdnet: library: "onnx"`). On
# this PC it was 1.2 to 1.6 times faster than LiteRT with the same detections (differences up to 0.0003). Until
# the installed pamline is at least this version the app keeps LiteRT for 3.0.
PD_ONNX_MIN_PAMLINE <- "1.3.1"

#' The interpreter the app picks when the settings file does not name one: ONNX Runtime for the official
#' BirdNET 3.0 when the installed pamline supports it, LiteRT otherwise.
#' @param model `birdnet: model` of the project.
#' @param pamline_version the installed pamline version (a string), or NULL when unknown.
pd_default_library_for <- function(model = NULL, pamline_version = NULL) {
  if (identical(model, "birdnet_v3.0") && !is.null(pamline_version) && length(pamline_version) == 1 &&
      !is.na(pamline_version) &&
      isTRUE(tryCatch(utils::compareVersion(as.character(pamline_version), PD_ONNX_MIN_PAMLINE) >= 0, error = function(e) FALSE))) {
    return("onnx")
  }
  PD_DEFAULT_LIBRARY
}

#' The interpreter for a project: what its settings file says, else the app's default for the model.
#' @param file_value `birdnet: library` as written in the settings file (NULL when the line is absent).
#' @param model,pamline_version see pd_default_library_for().
pd_effective_library <- function(file_value, model = NULL, pamline_version = NULL) {
  if (is.null(file_value) || length(file_value) != 1 || is.na(file_value) || !nzchar(trimws(as.character(file_value)))) {
    return(pd_default_library_for(model, pamline_version))
  }
  as.character(file_value)
}

# Parallel BirdNET processes. pamline's own default is half the physical cores; on the PC the app was
# measured on (24 physical cores) throughput stopped growing at about 12 workers for BirdNET 3.0 (6 workers
# 21 segments/s, 12 workers 33 to 40, 24 workers 32): every worker holds its own copy of the model and they
# compete for memory. So the app uses half the physical cores, but at most 12. A number in the settings
# file wins.
PD_MAX_DEFAULT_WORKERS <- 12L

#' @param physical number of physical cores.
pd_default_workers <- function(physical, cap = PD_MAX_DEFAULT_WORKERS) {
  physical <- if (length(physical) != 1L || is.na(physical) || physical < 1) 1L else as.integer(physical)
  as.integer(max(1L, min(cap, physical %/% 2L)))
}

# ---- official BirdNET 3.0 ---------------------------------------------------

# Sizes (MB) of the two files the Python package offers; pamline 1.3.0 lists the same in
# pam_birdnet_models(). There is no int8 file.
PD_V3_PRECISIONS <- data.frame(precision = c("fp32", "fp16"), size_mb = c(350, 170), stringsAsFactors = FALSE)

# Label languages of BirdNET 3.0 (the 29 of pamline's pam_birdnet_v3_languages()).
PD_V3_LANGUAGES <- c("bg", "ca", "cs", "cy", "da", "de", "en_us", "es", "es_ec", "es_es", "es_mx",
                     "fa", "fi", "fr", "hr", "ja", "lt", "nl", "no", "pl", "pt", "pt_pt", "ru",
                     "sk", "sr", "sv", "tr", "uk", "zh")

# The classes of the official 3.0 model (11,709 animal species and 16 non-animal sound classes).
PD_V3_N_CLASSES <- 11725L

#' Why this choice cannot be downloaded, or NULL when it can.
pd_v3_problem <- function(precision, lang) {
  if (length(precision) != 1 || !precision %in% PD_V3_PRECISIONS$precision) {
    return(sprintf("BirdNET 3.0 comes as %s; there is no int8 file.", paste(PD_V3_PRECISIONS$precision, collapse = " or ")))
  }
  if (length(lang) != 1 || !lang %in% PD_V3_LANGUAGES) {
    return(sprintf("BirdNET 3.0 has no species names in \"%s\".", paste(lang, collapse = ",")))
  }
  NULL
}

#' Arguments of pamline's Python script that downloads the stock 3.0 model (what
#' pam_birdnet_download("birdnet_v3.0") runs, with LiteRT as the interpreter).
pd_v3_download_args <- function(script, precision, lang, app_data, library = "onnx") {
  c("-u", script, "--stock", "--download", "--version", "3.0",
    "--precision", precision, "--lang", lang, "--app-data", app_data, "--library", library)
}

#' Arguments of bridge/fetch_v3_model.py, which fetches the model file over several connections, resuming.
pd_v3_fetch_args <- function(script, precision, app_data, connections = 8L, library = "onnx") {
  c("-u", script, "--app-data", app_data, "--precision", precision, "--library", library,
    "--connections", as.character(connections))
}

#' The interpreter the official 3.0 model is downloaded for: onnx unless the project says litert/tflite.
pd_v3_download_library <- function(library = NULL) {
  if (length(library) == 1 && !is.na(library) && library %in% c("litert", "tflite")) library else "onnx"
}

#' Approximate size (MB) of the 3.0 model file for a precision and interpreter (the .onnx files are larger).
pd_v3_size_mb <- function(precision, library = "onnx") {
  onnx <- c(fp32 = 540, fp16 = 270)
  if (identical(pd_v3_download_library(library), "onnx")) unname(onnx[precision])
  else PD_V3_PRECISIONS$size_mb[PD_V3_PRECISIONS$precision == precision]
}

#' Total size in bytes of the files under a folder (0 when it does not exist yet).
pd_dir_bytes <- function(dir) {
  if (!dir.exists(dir)) return(0)
  files <- list.files(dir, recursive = TRUE, full.names = TRUE, all.files = TRUE)
  sum(file.size(files), na.rm = TRUE)
}

#' How far a download is: bytes found so far, capped just below the expected size so
#' a bar never reads "done" before the model is checked.
pd_download_progress <- function(found_bytes, expected_bytes) {
  done <- min(found_bytes, expected_bytes * 0.99)
  list(done = round(done), total = round(expected_bytes))
}

#' The path printed by `PAMDOWNLOAD model=<path>` in the output of the download script, or NA.
pd_v3_model_path <- function(output) {
  hit <- grep("^PAMDOWNLOAD model=", output, value = TRUE)
  if (!length(hit)) return(NA_character_)
  sub("^PAMDOWNLOAD model=", "", hit[1L])
}

# A small file next to the model says what was downloaded. The package keeps its own
# folder layout, so the app does not guess it: it trusts this note, which is written only
# after the package reported success.
pd_v3_note_path <- function(dir, precision, lang) file.path(dir, sprintf("downloaded_%s_%s.json", precision, lang))

pd_v3_write_note <- function(dir, precision, lang, model_path = NA_character_, n_species = NA_integer_) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  note <- list(model = "birdnet_v3.0", precision = precision, lang = lang)
  if (!is.na(model_path)) note$model_path <- model_path
  if (!is.na(n_species)) note$n_species <- as.integer(n_species)
  note$downloaded <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  writeLines(jsonlite::toJSON(note, auto_unbox = TRUE, pretty = TRUE), pd_v3_note_path(dir, precision, lang), useBytes = TRUE)
  invisible(pd_v3_note_path(dir, precision, lang))
}

#' The downloads noted in a folder: one row per precision and language.
pd_v3_downloads <- function(dir) {
  files <- if (dir.exists(dir)) list.files(dir, pattern = "^downloaded_[a-z0-9]+_[a-z_]+\\.json$", full.names = TRUE) else character()
  rows <- lapply(files, function(f) {
    n <- tryCatch(jsonlite::fromJSON(f), error = function(e) NULL)
    if (is.null(n) || is.null(n$precision) || is.null(n$lang)) return(NULL)
    data.frame(precision = as.character(n$precision), lang = as.character(n$lang),
               n_species = if (length(n$n_species) == 1L) as.integer(n$n_species) else NA_integer_, stringsAsFactors = FALSE)
  })
  rows <- Filter(Negate(is.null), rows)
  if (!length(rows)) return(data.frame(precision = character(), lang = character(), n_species = integer(), stringsAsFactors = FALSE))
  do.call(rbind, rows)
}

#' Where the app keeps the species names of the 3.0 model in one language.
pd_v3_labels_path <- function(dir, lang) file.path(dir, "labels", paste0(lang, ".txt"))

#' The note's choice of the project: is the model it points at downloaded?
#' @param settings the project's `birdnet` settings (model, model_dir, precision, lang)
#' @param dir the app's folder of the 3.0 model
pd_v3_project_ready <- function(settings, dir) {
  if (!identical(settings$model, "birdnet_v3.0")) return(FALSE)
  precision <- if (is.null(settings$precision)) "fp32" else settings$precision
  lang <- if (is.null(settings$lang)) "en_us" else settings$lang
  have <- pd_v3_downloads(dir)
  any(have$precision == precision & have$lang == lang)   # a damaged note does not count
}
