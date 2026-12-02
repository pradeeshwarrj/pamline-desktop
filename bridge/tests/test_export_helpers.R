# Tests for the Export step helpers. Run from the project folder:
#   Rscript bridge/tests/test_export_helpers.R
source(file.path("bridge", "export_helpers.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }
if (!requireNamespace("data.table", quietly = TRUE)) { cat("SKIP: needs data.table\n"); quit(status = 0L) }

# blank text becomes NULL
ok(is.null(exp_clean_text(NULL)) && is.null(exp_clean_text("")) && is.null(exp_clean_text("   ")) && is.null(exp_clean_text(NA)), "blank, missing and NA text is NULL")
ok(identical(exp_clean_text("  CC-BY-4.0 "), "CC-BY-4.0"), "text is trimmed")

# people: cleaning
p <- exp_people_table(list(
  list(title = "Asha Nair", email = "asha@example.org", organization = "", path = "https://orcid.org/0000-0000-0000-0001"),
  list(title = "", email = "nobody@example.org"),
  list(title = "Ravi Kumar")))
ok(identical(names(p), EXP_PEOPLE_COLUMNS), "people have the four columns pamline reads")
ok(nrow(p) == 2 && identical(p$title, c("Asha Nair", "Ravi Kumar")), "a row without a name is dropped")
ok(is.na(p$organization[1]) && is.na(p$email[2]), "blank and missing fields are NA")
ok(nrow(exp_people_table(NULL)) == 0 && nrow(exp_people_table(list())) == 0, "no people: an empty table")

# people: file round trip
f <- file.path(tempdir(), "meta", "contributors.csv")
exp_contributors_write(p, f)
back <- exp_contributors_read(f)
ok(file.exists(f) && nrow(back) == 2 && identical(back$title, p$title) && identical(back$email, p$email), "the people list survives a round trip")
ok(nrow(exp_contributors_read(file.path(tempdir(), "none.csv"))) == 0, "a missing people file reads as empty")
exp_contributors_write(NULL, f)
ok(!file.exists(f), "saving an empty list removes the file")

# default folders and file listing
d <- exp_default_dirs(list(paths = list(outputs = "/p/outputs")))
ok(identical(d$pamdp, "/p/outputs/pamdp") && identical(d$darwincore, "/p/outputs/darwincore"), "default export folders sit in the outputs folder")
dd <- file.path(tempdir(), "expdir"); dir.create(file.path(dd, "sub"), recursive = TRUE, showWarnings = FALSE)
writeLines("a", file.path(dd, "a.csv"))
info <- exp_files_info(dd)
ok(identical(info$file, "a.csv") && info$size_kb >= 0, "the file listing has files only")
ok(nrow(exp_files_info(file.path(tempdir(), "nodir"))) == 0, "a missing folder lists nothing")

# zip with Python, when one is available
py <- Sys.which("python")
if (nzchar(py) && requireNamespace("processx", quietly = TRUE)) {
  writeLines("one", file.path(dd, "one.txt")); writeLines("two", file.path(dd, "two.txt"))
  z <- file.path(tempdir(), "test.zip")
  exp_zip_files(file.path(dd, c("one.txt", "two.txt")), z, py)
  contents <- utils::unzip(z, list = TRUE)$Name
  ok(setequal(contents, c("one.txt", "two.txt")), "the zip holds the files by name, without folders")
  err <- tryCatch(exp_zip_files(file.path(dd, "missing.txt"), z, py), error = function(e) conditionMessage(e))
  ok(grepl("not found", err), "zipping a missing file fails with a clear message")
} else cat("SKIP: no Python for the zip test\n")
cat("all export helper tests passed\n")
