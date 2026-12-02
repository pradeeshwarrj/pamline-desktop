# ---------------------------------------------------------------------
# Small adjustments the desktop app applies to pamline AFTER loading it.
#
# The pamline package itself is never changed: it is installed as-is from
# GitHub. These adjustments live only inside the app's R session, so they
# can be removed as soon as pamline handles the case itself.
#
# Usage (the app's R bridge, and the smoke test, do this at start-up):
#   source("bridge/pamline_patches.R"); pam_desktop_apply_patches()
# ---------------------------------------------------------------------

pam_desktop_apply_patches <- function() {
  applied <- character()

  # 1. Windows: Python location inside the bundled runtime.
  #    pamline expects a Python *virtual environment*, where Windows keeps
  #    Python in Scripts\python.exe. The bundled runtime is a conda/pixi
  #    environment, where it is python.exe at the top of the folder.
  #    macOS and Linux use bin/python in both cases, so nothing changes there.
  if (.Platform$OS.type == "windows") {
    fixed <- function(envdir) {
      venv  <- file.path(envdir, "Scripts", "python.exe")
      conda <- file.path(envdir, "python.exe")
      if (!file.exists(venv) && file.exists(conda)) conda else venv
    }
    ns <- asNamespace("pamline")
    if (exists("pam_birdnet_python_path", envir = ns, inherits = FALSE)) {
      utils::assignInNamespace("pam_birdnet_python_path", fixed, ns = "pamline")
      applied <- c(applied, "python path (Windows conda layout)")
    }
  }

  # (The soundscape batch size is read from config.yml by pamline 1.0.0 itself,
  #  so the batch-size adjustment used with the earlier package is no longer needed.)

  invisible(applied)
}
