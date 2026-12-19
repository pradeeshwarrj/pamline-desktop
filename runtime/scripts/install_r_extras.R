# ---------------------------------------------------------------------
# Install the R packages that conda-forge does not provide, into the
# runtime's own R library (never into the user's normal R).
#
#   tuneR, seewave  : pamline imports, not on conda-forge
#   soundecology   : acoustic indices for the Soundscape workflow (pamline suggests it)
#   av              : only on Apple Silicon (no conda-forge build there)
#   pamline         : downloaded from GitHub at a fixed version (below),
#                     never from a local folder
#
# Windows uses CRAN's ready-made binaries (no compiler needed).
# macOS and Linux compile from source with the compiler in the runtime.
# Safe to run again: packages already installed are skipped.
# ---------------------------------------------------------------------

options(repos = c(CRAN = "https://cloud.r-project.org"), timeout = 600)

norm <- function(p) tolower(normalizePath(p, winslash = "/", mustWork = FALSE))
lib <- .libPaths()[1]
prefix <- Sys.getenv("CONDA_PREFIX")
if (!nzchar(prefix) || !startsWith(norm(lib), norm(prefix))) {
  stop("Run this through pixi (`pixi run setup-r`) so packages go into the runtime, not your own R library.\n",
       "  R library in use: ", lib)
}
cat("Installing into:", lib, "\n")

is_windows <- .Platform$OS.type == "windows"
is_mac_arm <- Sys.info()[["sysname"]] == "Darwin" && R.version$arch %in% c("aarch64", "arm64")

wanted <- c("tuneR", "seewave", "soundecology")
if (is_mac_arm) wanted <- c("av", wanted)

missing <- wanted[!vapply(wanted, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) {
  cat("From CRAN:", paste(missing, collapse = ", "), "\n")
  install.packages(missing, lib = lib, type = if (is_windows) "binary" else "source",
                   dependencies = c("Depends", "Imports", "LinkingTo"))
} else {
  cat("tuneR/seewave already installed\n")
}

still <- wanted[!vapply(wanted, requireNamespace, logical(1), quietly = TRUE)]
if (length(still)) stop("Could not install: ", paste(still, collapse = ", "))

# pamline itself, from GitHub (pure R, so no compiler is needed).
# Pinned to the 1.3.1 release (tag v1.3.1) so every build gets exactly the same pamline.
# A tag can be moved, so the commit the tag must point to is written down too, and the
# build stops if the downloaded archive is from any other commit.
# To use a newer pamline, change both lines: the release tag (for example "@v1.4.0")
# and its commit (`git rev-parse v1.4.0^{commit}` in the pamline folder).
PAMLINE_VERSION <- "pradeeshwarrj/pamline@v1.3.1"  # 1.3.1
PAMLINE_COMMIT  <- "89414efcf7c72aeee274606673d2de5c7cc75698"  # what v1.3.1 points to
ref <- Sys.getenv("PAMLINE_REF", PAMLINE_VERSION)
# a different PAMLINE_REF (testing another version) is checked only if PAMLINE_COMMIT is given too
commit <- Sys.getenv("PAMLINE_COMMIT", if (identical(ref, PAMLINE_VERSION)) PAMLINE_COMMIT else "")
cat("pamline from GitHub:", ref, "\n")
# Download the plain source archive ("owner/repo@version" -> .tar.gz) instead of
# remotes::install_github(): that asks GitHub's API first, which allows only
# 60 requests per hour per network address and fails on shared networks.
parts <- regmatches(ref, regexec("^([^/]+)/([^@]+)@(.+)$", ref))[[1]]
if (length(parts) != 4) stop("PAMLINE_REF must look like owner/repo@version, got: ", ref)
url <- sprintf("https://github.com/%s/%s/archive/%s.tar.gz", parts[2], parts[3], parts[4])
archive <- file.path(tempdir(), sprintf("%s-%s.tar.gz", parts[3], gsub("[^A-Za-z0-9._-]", "_", parts[4])))
utils::download.file(url, archive, mode = "wb", quiet = TRUE)

# GitHub writes the commit into the archive's first header ("comment=<commit>").
archive_commit <- function(path) {
  con <- gzfile(path, "rb")
  on.exit(close(con))
  b <- readBin(con, "raw", 1536L)
  b[b == as.raw(0)] <- as.raw(32)  # the header is padded with zero bytes
  head <- rawToChar(b)
  m <- regmatches(head, regexec("comment=([0-9a-f]{40})", head))[[1]]
  if (length(m) == 2) m[2] else NA_character_
}
if (nzchar(commit)) {
  got <- archive_commit(archive)
  if (!identical(got, tolower(commit))) {
    stop("The pamline archive for ", ref, " is from commit ", got, ", not the expected ", commit,
         ". The tag may have been moved; check it before building.")
  }
  cat("pamline commit checked:", got, "\n")
}
remotes::install_local(archive, lib = lib, dependencies = FALSE, upgrade = "never",
                       build_vignettes = FALSE, force = TRUE, quiet = TRUE)

cat("\npamline", as.character(utils::packageVersion("pamline", lib.loc = lib)), "installed.\n")
cat("Next: pixi run smoke\n")
