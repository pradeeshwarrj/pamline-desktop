# ---------------------------------------------------------------------
# Helpers for the Export step (pamline's pam_export_pamdp and pam_export_darwincore).
#
#   exp_clean_text(x)                     text, or NULL when it is empty
#   exp_contributors_read(path)           the people list of a project (title, email, organization, path)
#   exp_contributors_write(people, path)  save it; empty rows are dropped, and the file removed when nothing is left
#   exp_zip_files(files, zip_path, python) zip files with Python's zipfile (no external zip program needed)
#   exp_default_dirs(cfg)                 where an export goes unless the user chooses a folder
#   exp_files_info(dir)                   the files of an export folder, with sizes and times
# ---------------------------------------------------------------------

EXP_PEOPLE_COLUMNS <- c("title", "email", "organization", "path")   # as pam_contributors_table() reads them

# A single piece of text, trimmed, or NULL when it is missing or blank.
exp_clean_text <- function(x) {
  if (is.null(x) || !length(x)) return(NULL)
  x <- x[[1]]
  if (is.null(x) || is.na(x)) return(NULL)
  x <- trimws(as.character(x))
  if (nzchar(x)) x else NULL
}

# People as a data.table with the four columns, from a data frame or a list of records.
exp_people_table <- function(people) {
  empty <- data.table::as.data.table(stats::setNames(rep(list(character()), length(EXP_PEOPLE_COLUMNS)), EXP_PEOPLE_COLUMNS))
  if (is.null(people) || !length(people)) return(empty)
  d <- if (is.data.frame(people)) data.table::as.data.table(people)
       else data.table::rbindlist(lapply(people, function(x) data.table::as.data.table(lapply(as.list(x), function(v) if (is.null(v)) NA_character_ else as.character(v)))), fill = TRUE)
  for (cl in setdiff(EXP_PEOPLE_COLUMNS, names(d))) d[[cl]] <- NA_character_
  d <- d[, lapply(.SD, function(v) trimws(as.character(v))), .SDcols = EXP_PEOPLE_COLUMNS]
  for (cl in EXP_PEOPLE_COLUMNS) d[[cl]][!nzchar(d[[cl]])] <- NA_character_
  d[!is.na(title)]                       # a person needs a name
}

exp_contributors_read <- function(path) {
  empty <- exp_people_table(NULL)
  if (!file.exists(path)) return(empty)
  d <- tryCatch(data.table::fread(path, colClasses = "character", na.strings = c("", "NA")), error = function(e) NULL)
  if (is.null(d) || !NROW(d)) return(empty)
  exp_people_table(d)
}

exp_contributors_write <- function(people, path) {
  d <- exp_people_table(people)
  if (!NROW(d)) {
    if (file.exists(path)) unlink(path)
    return(invisible(d))
  }
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  data.table::fwrite(d, path, na = "")
  invisible(d)
}

# Zip `files` into `zip_path` (file names only, no folders), with the bundled Python.
exp_zip_files <- function(files, zip_path, python) {
  if (!length(files) || !all(file.exists(files))) stop("Some files to zip were not found.")
  if (!file.exists(python)) stop(paste("The bundled Python was not found:", python))
  code <- "import os, sys, zipfile\nwith zipfile.ZipFile(sys.argv[1], 'w', zipfile.ZIP_DEFLATED) as z:\n    for f in sys.argv[2:]:\n        z.write(f, os.path.basename(f))"
  res <- processx::run(python, c("-c", code, zip_path, files), error_on_status = FALSE, stderr_to_stdout = TRUE)
  if (!identical(res$status, 0L) || !file.exists(zip_path)) {
    stop(paste("The zip file could not be made.", trimws(res$stdout)))
  }
  invisible(zip_path)
}

exp_default_dirs <- function(cfg) {
  out <- cfg$paths$outputs
  list(pamdp = file.path(out, "pamdp"), darwincore = file.path(out, "darwincore"))
}

# The files of an export folder (not sub-folders): name, size in KB and time.
exp_files_info <- function(dir) {
  if (!dir.exists(dir)) return(data.table::data.table(file = character(), size_kb = numeric(), updated = character()))
  f <- list.files(dir, full.names = TRUE)
  f <- f[!dir.exists(f)]
  data.table::data.table(file = basename(f), size_kb = round(file.size(f) / 1024, 1),
                         updated = format(file.mtime(f), "%Y-%m-%d %H:%M"))
}
