# Tests for the bridge's pure helpers. Run from the project folder:
#   Rscript bridge/tests/test_protocol.R
source(file.path("bridge", "protocol.R"))
ok <- function(cond, what) { if (!isTRUE(cond)) stop("FAILED: ", what); cat("ok  ", what, "\n") }

# pamline 0.6.0 log wording -> progress
p <- pd_parse_log("birdnet 0.2.16; 63 files pending; input=standardized; 4 workers; top_k=all")
ok(p$kind == "total" && p$n == 63, "total from 'files pending'")
ok(pd_parse_log("nothing pending for this run")$n == 0, "nothing pending -> total 0")
p <- pd_parse_log("batch 2/8: 7 ok, 1 failed, 120 detections | 40.0 files/h | ETA 90 min")
ok(p$kind == "batch" && p$batch == 2 && p$batches == 8 && p$ok == 7 && p$failed == 1 && p$detections == 120,
   "batch line parsed")
ok(pd_parse_log("stage started")$kind == "other", "other lines ignored")
p <- pd_parse_log("123 files to filter (12.3 GB input; filtered copies need about the same space in D:/f)")
ok(p$kind == "total" && p$n == 123, "filter total")
ok(pd_parse_log("nothing pending; all files already filtered")$n == 0, "filter nothing pending")
p <- pd_parse_log("batch 3/9: 198 ok, 2 failed")
ok(p$kind == "batch" && p$batch == 3 && p$batches == 9 && p$ok == 198 && p$failed == 2 && p$detections == 0,
   "filter batch line parsed")
ok(pd_parse_log("filtering finished: 400 ok, 2 failed of 402")$kind == "other", "filter finish line ignored")

# log line splitting
s <- pd_split_log_line("2026-11-01 10:00:00 [WARN] [03_detect] 2 files not found")
ok(s$level == "WARN" && s$stage == "03_detect" && s$text == "2 files not found", "log line split")
ok(pd_split_log_line("plain text")$text == "plain text", "plain text kept")

# config discovery
d <- tempfile(); dir.create(file.path(d, "config"), recursive = TRUE)
writeLines("paths: {}", file.path(d, "config", "config.yml"))
f <- pd_find_config(d)
ok(!is.null(f) && basename(f$config) == "config.yml" && f$root == normalizePath(d, winslash = "/"),
   "finds config/config.yml in a project folder")
f2 <- pd_find_config(file.path(d, "config", "config.yml"))
ok(f2$root == normalizePath(d, winslash = "/"), "config.yml path -> project root above config/")
ok(is.null(pd_find_config(tempfile())), "missing project -> NULL")

# a settings file anywhere (explicit config), and a pinned project_root
elsewhere <- tempfile(); dir.create(elsewhere)
writeLines("paths: {}", file.path(elsewhere, "my_settings.yml"))
f3 <- pd_find_config(d, config = file.path(elsewhere, "my_settings.yml"))
ok(basename(f3$config) == "my_settings.yml" && f3$root == normalizePath(elsewhere, winslash = "/"),
   "explicit config wins; relative project_root -> the file's own folder")
proj <- tempfile(); dir.create(proj)
writeLines(c("paths:", paste0("  project_root: \"", normalizePath(proj, winslash = "/"), "\"")), file.path(elsewhere, "pinned.yml"))
f4 <- pd_find_config("", config = file.path(elsewhere, "pinned.yml"))
if (!isTRUE(f4$root == normalizePath(proj, winslash = "/"))) {
  cat("got root:", format(f4$root), "
expected:", normalizePath(proj, winslash = "/"),
      "
yaml says:", format(tryCatch(yaml::read_yaml(file.path(elsewhere, "pinned.yml"))$paths$project_root, error = function(e) conditionMessage(e))), "
")
}
ok(f4$root == normalizePath(proj, winslash = "/"), "absolute project_root in the file decides the project folder")
ok(is.null(pd_find_config(d, config = file.path(elsewhere, "gone.yml"))), "explicit config that is missing -> NULL")
ok(is.null(pd_find_config("")), "empty project -> NULL")
ok(pd_is_absolute("C:/data") && pd_is_absolute("C:\\data") && pd_is_absolute("/home/x") && !pd_is_absolute(".") &&
     !pd_is_absolute("data/raw"), "absolute path check")

# checkpoint counting ignores blank and repeated lines
ck <- tempfile(); writeLines(c("a.wav", "", "b.wav", "a.wav"), ck)
ok(pd_checkpoint_count(ck) == 2, "checkpoint count")

# event lines
out <- capture.output(pd_emit("total", n = 5L))
ok(out == '@@PAM {"type":"total","n":5}', "event line format")
cat("all bridge tests passed\n")

# only the rows added since `seen` are returned
f <- tempfile(fileext = ".csv")
writeLines(c("rel,ok,message", "a.wav,TRUE,", "b.wav,FALSE,\"bad file\""), f)
n <- pd_new_results(f, 0L)
ok(nrow(n$rows) == 2 && n$seen == 2, "new results: first read")
cat("c.wav,TRUE,\n", file = f, append = TRUE)
n <- pd_new_results(f, n$seen)
ok(nrow(n$rows) == 1 && n$rows$rel == "c.wav" && n$seen == 3, "new results: only the new row")
ok(is.null(pd_new_results(f, 3L)$rows), "new results: nothing new")

# example project: Nicobar -> Western Ghats
sheet <- tempfile(fileext = ".csv"); det <- tempfile(fileext = ".csv")
writeLines(c("deployment_id,recorder,grid,habitat,deployer,latitude,longitude,deploy_date",
             "1,SW010,59,Forest,Asha,7.01,93.82,05-04-2026",
             "2,SW012,110,Plantation,Ravi,7.05,93.85,01-04-2026"), sheet)
utils::write.csv(data.frame(rel = c("a", "b", "c"), scientific_name = c("Psittacula longicauda", "Ducula nicobarica", "Gracula religiosa"),
                            common_name = c("Long-tailed Parakeet", "Nicobar Imperial-Pigeon", "Common Hill Myna"),
                            confidence = c(0.9, 0.7, 0.95)), det, row.names = FALSE)
pd_localize_example(sheet, det)
s <- readLines(sheet)
ok(grepl("Shola forest,Asha,11.41,76.70", s[2], fixed = TRUE) && grepl("Tea plantation,Ravi,11.38,76.73", s[3], fixed = TRUE), "example sheet moved to the Western Ghats")
d <- utils::read.csv(det, stringsAsFactors = FALSE)
ok(identical(d$common_name, c("Malabar Parakeet", "Malabar Grey Hornbill", "Common Hill Myna")) &&
   identical(d$scientific_name[1:2], c("Psittacula columboides", "Ocyceros griseus")) && nrow(d) == 3, "example detections renamed, rows kept")
pd_localize_example(sheet, det)
ok(identical(readLines(sheet), s), "localizing twice changes nothing more")

# soundscape progress lines
ok(identical(pd_parse_log("Starting soundscape processing for 416 remaining files across 4 worker core(s)...")$n, 416L), "soundscape total")
ok(identical(pd_parse_log("All requested soundscape batch files are already processed.")$n, 0L), "soundscape nothing to do")
b <- pd_parse_log("Soundscape Batch 2/9 complete. Speed: 812 files/hr | ETA: 0.4 hrs")
ok(b$kind == "batch" && b$batch == 2L && b$batches == 9L, "soundscape batch")

# soundscape results made with other settings are moved aside, same settings are kept
d <- file.path(tempdir(), "sc_run"); dir.create(d)
writeLines(c("file_id,window_index,window_start_sec,window_end_sec,adi,bio", "a,1,0,600,1,2"), file.path(d, "soundscape_raw.csv"))
writeLines("a", file.path(d, "done.txt"))
moved <- pd_archive_stale_soundscape(d, "S1", c("ACI", "AEve"))
ok(!is.null(moved) && file.exists(file.path(moved, "soundscape_raw.csv")) && !file.exists(file.path(d, "soundscape_raw.csv")) &&
   !file.exists(file.path(d, "done.txt")), "other indices: old results moved aside, none deleted")
writeLines(c("file_id,window_index,window_start_sec,window_end_sec,aci,aeve", "a,1,0,600,1,2"), file.path(d, "soundscape_raw.csv"))
writeLines("a", file.path(d, "done.txt"))
ok(is.null(pd_archive_stale_soundscape(d, "S1", c("ACI", "AEve"))) && file.exists(file.path(d, "done.txt")), "same settings: kept, a stopped run can continue")
moved2 <- pd_archive_stale_soundscape(d, "S2", c("ACI", "AEve"))
ok(!is.null(moved2) && !file.exists(file.path(d, "done.txt")), "same indices but other window or filter: moved aside")
ok(is.null(pd_archive_stale_soundscape(file.path(tempdir(), "sc_new"), "S1", "ACI")) && file.exists(file.path(tempdir(), "sc_new", "settings_used.json")), "new run: nothing to move, settings recorded")

# the indices in the file are the choice (pamline's merge would delete "ACI:" and keep the rest)
tpl <- list(ACI = NULL, ADI = list(fmin = 0, fmax = 24000), Bio = list(flim = c(2000, 11000)), H = NULL)
r <- pd_resolve_indices(list(ACI = NULL), tpl)
ok(identical(names(r), "ACI"), "only the listed index is used")
r <- pd_resolve_indices(list(ADI = NULL, Bio = list(flim = c(1500, 9000))), tpl)
ok(identical(names(r), c("ADI", "Bio")) && identical(r$ADI$fmax, 24000) && identical(r$Bio$flim, c(1500, 9000)), "own settings over pamline's defaults, defaults for the rest")
ok(identical(names(pd_resolve_indices(list(ACI = NULL, H = NULL), tpl)), "ACI"), "H is dropped (it comes out empty in pamline)")
ok(identical(pd_resolve_indices(list(), tpl), list()), "nothing listed: nothing chosen here (the caller keeps pamline's defaults)")
raw <- yaml::yaml.load("soundscape:
  acoustic_indices:
    ACI:
")$soundscape$acoustic_indices
merged <- utils::modifyList(list(acoustic_indices = list(ACI = NULL, ADI = list(), H = NULL)), list(acoustic_indices = raw))$acoustic_indices
ok(!"ACI" %in% names(merged) && "ADI" %in% names(merged), "pamline's own merge turns the choice around (the reason for this fix)")

# a project_root that is no longer there (the project was moved) must not be the working folder
local({
  proj <- file.path(tempfile("proj"))
  dir.create(file.path(proj, "config"), recursive = TRUE)
  cfg <- file.path(proj, "config", "config.yml")
  writeLines(c("paths:", "  project_root: \"Z:/this/folder/is/gone\""), cfg)
  ok(identical(pd_config_root(cfg), pd_norm(proj)), "a missing project_root falls back to the folder the file is in")
  writeLines(c("paths:", sprintf("  project_root: \"%s\"", pd_norm(proj))), cfg)
  ok(identical(pd_config_root(cfg), pd_norm(proj)), "an existing project_root is still used")
})

# a scan made for another folder is recognised
ok(pd_scan_stale("D:/PAM_GNI/standardized/G_0007/a.wav", "G:/PAM_GNI/standardized"), "a scan from another drive is stale")
ok(!pd_scan_stale("G:/PAM_GNI/standardized/G_0007/a.wav", "G:/PAM_GNI/standardized"), "a scan of this folder is not stale")
ok(!pd_scan_stale("g:\\PAM_GNI\\standardized\\G_0007\\a.wav", "G:/PAM_GNI/standardized/"), "slashes, a trailing slash and capitals do not matter")
ok(pd_scan_stale("G:/PAM_GNI/standardized2/a.wav", "G:/PAM_GNI/standardized"), "a folder that only starts with the same letters is another folder")
ok(!pd_scan_stale(NA_character_, "G:/x") && !pd_scan_stale("G:/x/a.wav", ""), "nothing to compare: not stale")
