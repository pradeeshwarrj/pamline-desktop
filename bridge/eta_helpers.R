# ---------------------------------------------------------------------
# pamline Desktop — R bridge: how much audio a detection run has to read
#
# Recordings differ a lot in length (here: 10 minutes to 1 hour), so "files left" says little about the time
# left. The app reports the hours of audio instead: the total of the files still to do, and what each batch
# finished. The screen turns that into minutes from the speed measured so far (audio seconds per second).
#
# Pure functions (no pamline calls), so they can be tested alone.
# ---------------------------------------------------------------------

#' Slashes the same way, no trailing slash, lower case (paths on Windows ignore case).
pd_eta_norm <- function(p) tolower(sub("/+$", "", gsub("\\\\", "/", as.character(p))))

#' Paths relative to a folder (the way pamline's results name files), or the file's own name when it is not under it.
#' @param paths absolute paths (the master table's `file_path`).
#' @param root the folder the run reads from.
pd_eta_rel <- function(paths, root) {
  p <- pd_eta_norm(paths)
  r <- paste0(pd_eta_norm(root), "/")
  ifelse(startsWith(p, r), substring(p, nchar(r) + 1L), basename(p))
}

#' Seconds of audio of the files that pass the quality checks and are not done yet.
#' @param master the scan table (`audio_master.csv`): `file_path`, `duration_s`, optionally `qc_pass`.
#' @param root the folder the run reads from.
#' @param done_rels files already done (`done.txt`), as relative paths.
#' @return seconds, or NA when the table cannot say.
pd_pending_audio_seconds <- function(master, root, done_rels = character()) {
  if (is.null(master) || !nrow(master) || !all(c("file_path", "duration_s") %in% names(master))) return(NA_real_)
  keep <- if ("qc_pass" %in% names(master)) as.logical(master$qc_pass) %in% TRUE else rep(TRUE, nrow(master))
  dur <- suppressWarnings(as.numeric(master$duration_s))
  keep <- keep & !is.na(dur) & dur > 0
  rel <- pd_eta_rel(master$file_path[keep], root)
  open <- !(rel %in% pd_eta_norm(done_rels))
  sum(dur[keep][open])
}

#' Seconds of audio of the given files (relative paths), looked up in the scan table; files it does not know count 0.
pd_audio_seconds_of <- function(rels, master, root) {
  if (is.null(master) || !length(rels) || !all(c("file_path", "duration_s") %in% names(master))) return(0)
  dur <- suppressWarnings(as.numeric(master$duration_s))
  key <- pd_eta_rel(master$file_path, root)
  hit <- match(pd_eta_norm(rels), key)
  sum(dur[hit[!is.na(hit)]], na.rm = TRUE)
}
