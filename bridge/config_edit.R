# ---------------------------------------------------------------------
# pamline Desktop — R bridge: change settings in config.yml
#
# Changes only the lines of the settings being edited and leaves every
# comment, blank line and other setting exactly as it was (a normal YAML
# writer would drop all comments). Works on pamline's two-level layout:
#
#   section:
#     key: value          # comment kept
#
# Pure functions (no pamline calls) so they can be tested alone.
# ---------------------------------------------------------------------

#' Why a file name pattern cannot be used, or NULL when it can. It must be a regular expression that
#' compiles and has the groups grid, date and time, which is what pamline reads from every file name.
pd_pattern_problem <- function(pattern) {
  if (is.null(pattern) || length(pattern) != 1 || is.na(pattern) || !nzchar(trimws(pattern))) {
    return("The file name pattern is empty.")
  }
  rx <- tryCatch(regexpr(pattern, "", perl = TRUE), error = function(e) e, warning = function(w) w)
  if (inherits(rx, "condition")) {
    return(paste("The file name pattern is not a valid regular expression:", conditionMessage(rx)))
  }
  missing <- setdiff(c("grid", "date", "time"), attr(rx, "capture.names"))
  if (length(missing)) {
    return(sprintf("The file name pattern needs the groups (?<grid>...), (?<date>...) and (?<time>...); missing: %s.",
                   paste(missing, collapse = ", ")))
  }
  NULL
}

#' Format an R value as a YAML value on one line.
pd_yaml_value <- function(value) {
  if (is.null(value) || (length(value) == 1 && is.na(value))) return("null")
  quote <- function(s) paste0('"', gsub('"', '\\\\"', gsub("\\\\", "\\\\\\\\", s)), '"')
  one <- function(v) {
    if (is.logical(v)) return(if (v) "true" else "false")
    if (is.numeric(v)) return(format(v, scientific = FALSE, trim = TRUE, digits = 15))
    quote(as.character(v))
  }
  if (is.list(value) || length(value) != 1 || isTRUE(attr(value, "as_list"))) {
    items <- unlist(value)
    # decimals and whole numbers in one list: write 1 as 1.0, or YAML reads a mixed list
    if (is.double(items) && length(items) > 1 && any(items != round(items), na.rm = TRUE)) {
      return(paste0("[", paste(ifelse(items == round(items), sprintf("%.1f", items), format(items, scientific = FALSE, trim = TRUE, digits = 15)), collapse = ", "), "]"))
    }
    return(if (length(items)) paste0("[", paste(vapply(items, one, ""), collapse = ", "), "]") else "[]")
  }
  one(value)
}

# Indent of a line (number of leading spaces).
pd_indent <- function(line) nchar(line) - nchar(sub("^ +", "", line))

# Is this line a comment or blank?
pd_is_blank <- function(line) grepl("^\\s*(#.*)?$", line)

#' The trailing comment of a "key: value  # comment" line, or "".
#' A # inside quotes is part of the value, not a comment.
pd_trailing_comment <- function(rest) {
  chars <- strsplit(rest, "", fixed = TRUE)[[1]]
  in_single <- FALSE; in_double <- FALSE
  for (i in seq_along(chars)) {
    ch <- chars[i]
    if (ch == "'" && !in_double) in_single <- !in_single
    else if (ch == '"' && !in_single && (i == 1 || chars[i - 1] != "\\")) in_double <- !in_double
    else if (ch == "#" && !in_single && !in_double && (i == 1 || chars[i - 1] %in% c(" ", "\t"))) {
      return(substring(rest, i))
    }
  }
  ""
}

#' Set `section: key:` to `value` in the lines of a config file.
#' @param lines Character vector (the file's lines).
#' @param section,key Names, e.g. "birdnet", "min_confidence".
#' @param value An R value (see pd_yaml_value).
#' @return The changed lines.
pd_yaml_set <- function(lines, section, key, value) {
  yaml_value <- pd_yaml_value(value)
  header <- grep(sprintf("^%s:\\s*(#.*)?$", section), lines)
  if (!length(header)) {
    # new section at the end
    if (length(lines) && nzchar(lines[length(lines)])) lines <- c(lines, "")
    return(c(lines, paste0(section, ":"), sprintf("  %s: %s", key, yaml_value)))
  }
  header <- header[1]

  # the section's block: until the next line that starts at column 0
  end <- length(lines)
  if (header < length(lines)) {
    for (i in (header + 1):length(lines)) {
      if (!pd_is_blank(lines[i]) && pd_indent(lines[i]) == 0) { end <- i - 1; break }
    }
  }
  block <- if (end > header) (header + 1):end else integer()
  content <- block[!vapply(lines[block], pd_is_blank, logical(1))]
  base <- if (length(content)) min(vapply(lines[content], pd_indent, numeric(1))) else 2

  key_re <- sprintf("^ {%d}%s:(\\s.*|)$", base, gsub(".", "\\.", key, fixed = TRUE))
  hit <- block[grepl(key_re, lines[block])]
  new_line <- function(comment) {
    paste0(strrep(" ", base), key, ": ", yaml_value, if (nzchar(comment)) paste0("  ", comment) else "")
  }

  if (length(hit)) {
    at <- hit[1]
    rest <- sub(sprintf("^ {%d}%s:\\s?", base, gsub(".", "\\.", key, fixed = TRUE)), "", lines[at])
    comment <- pd_trailing_comment(rest)
    # a value written as an indented block below the key (e.g. a "- item" list)
    # is replaced too
    # Comment lines are always kept (pamline's template continues comments on
    # the next lines); a blank line or the next setting ends the old value.
    cont <- integer()
    i <- at + 1
    while (i <= end) {
      l <- lines[i]
      if (grepl("^\\s*$", l)) break
      if (grepl("^\\s*#", l)) { i <- i + 1; next }
      if (pd_indent(l) > base || grepl(sprintf("^ {%d}- ", base), l)) { cont <- c(cont, i); i <- i + 1; next }
      break
    }
    lines[at] <- new_line(comment)
    if (length(cont)) lines <- lines[-cont]
    return(lines)
  }

  # key not in the section yet: add it after the section's last setting
  last <- if (length(content)) max(content) else header
  append(lines, new_line(""), after = last)
}

# What pamline's template gives each soundscape index when it is switched on.
PD_INDEX_DEFAULTS <- list(
  ACI = character(), ADI = c("fmin: 0", "fmax: 24000", "bin_step: 1000"), AEve = character(),
  Bio = "flim: [2000, 11000]", M = character(),
  NDSI = c("anthro_range: [1000, 2000]", "bio_range: [2000, 11000]"))

#' Choose the soundscape indices in `soundscape: acoustic_indices:`.
#' An index that stays selected keeps its own settings and comments; a newly
#' selected one gets pamline's default settings; the others are removed.
#' @param indices names, e.g. c("ACI", "Bio"); at least one (an empty list would
#'   make pamline compute all of them).
pd_yaml_set_indices <- function(lines, indices) {
  indices <- unlist(indices)
  if (!length(indices)) stop("Choose at least one index.")
  bad <- setdiff(indices, names(PD_INDEX_DEFAULTS))
  if (length(bad)) stop("Unknown index: ", paste(bad, collapse = ", "))
  wanted <- intersect(names(PD_INDEX_DEFAULTS), indices)   # keep pamline's order
  fresh <- function(name, at) c(paste0(strrep(" ", at), name, ":"),
                                if (length(PD_INDEX_DEFAULTS[[name]])) paste0(strrep(" ", at + 2), PD_INDEX_DEFAULTS[[name]]))

  header <- grep("^soundscape:\\s*(#.*)?$", lines)
  if (!length(header)) {
    if (length(lines) && nzchar(lines[length(lines)])) lines <- c(lines, "")
    return(c(lines, "soundscape:", "  acoustic_indices:", unlist(lapply(wanted, fresh, at = 4))))
  }
  header <- header[1]
  end <- length(lines)
  if (header < length(lines)) {
    for (i in (header + 1):length(lines)) {
      if (!pd_is_blank(lines[i]) && pd_indent(lines[i]) == 0) { end <- i - 1; break }
    }
  }
  block <- if (end > header) (header + 1):end else integer()
  content <- block[!vapply(lines[block], pd_is_blank, logical(1))]
  base <- if (length(content)) min(vapply(lines[content], pd_indent, numeric(1))) else 2
  at <- block[grepl(sprintf("^ {%d}acoustic_indices:(\\s.*|)$", base), lines[block])]

  if (!length(at)) {   # not in the file yet: add it after the section's last setting
    last <- if (length(content)) max(content) else header
    return(append(lines, c(paste0(strrep(" ", base), "acoustic_indices:"),
                           unlist(lapply(wanted, fresh, at = base + 2))), after = last))
  }
  at <- at[1]
  # the old entries: deeper-indented lines below the key (blank lines only inside)
  last <- at
  i <- at + 1
  while (i <= end) {
    if (!pd_is_blank(lines[i]) && pd_indent(lines[i]) > base) last <- i
    else if (!pd_is_blank(lines[i]) || grepl("^\\s*#", lines[i]) && pd_indent(lines[i]) <= base) break
    i <- i + 1
  }
  old <- if (last > at) lines[(at + 1):last] else character()
  sub_indent <- if (length(old)) min(vapply(old[!vapply(old, pd_is_blank, logical(1))], pd_indent, numeric(1))) else base + 2
  starts <- grep(sprintf("^ {%d}[A-Za-z]+:", sub_indent), old)
  groups <- list()
  for (k in seq_along(starts)) {
    to <- if (k < length(starts)) starts[k + 1] - 1 else length(old)
    groups[[sub("^\\s*([A-Za-z]+):.*$", "\\1", old[starts[k]])]] <- old[starts[k]:to]
  }
  nested <- unlist(lapply(wanted, function(n) if (!is.null(groups[[n]])) groups[[n]] else fresh(n, sub_indent)))
  rest <- sub(sprintf("^ {%d}acoustic_indices:\\s*", base), "", lines[at])
  comment <- pd_trailing_comment(rest)
  lines[at] <- paste0(strrep(" ", base), "acoustic_indices:", if (nzchar(comment)) paste0("  ", comment))
  c(lines[seq_len(at)], nested, if (last < length(lines)) lines[(last + 1):length(lines)])
}

#' Apply several changes: `changes` is a list of list(section, key, value).
pd_yaml_apply <- function(lines, changes) {
  for (ch in changes) {
    lines <- if (identical(c(ch$section, ch$key), c("soundscape", "acoustic_indices"))) pd_yaml_set_indices(lines, ch$value)
             else pd_yaml_set(lines, ch$section, ch$key, ch$value)
  }
  lines
}


# ---- new settings files --------------------------------------------------

#' Lines of a new settings file: pamline's own default settings with a short
#' header on top. If the file will not sit at <root>/config/config.yml (or in
#' <root> itself), `project_root` is written as the absolute project folder so
#' the folders in the file still point at the project.
#' @param template_lines pamline's config_template.yml, read as lines.
#' @param root the project folder (absolute).
#' @param target where the new file will be written.
#' @param library the interpreter for the TFLite models to write as `birdnet: library` (the app passes
#'   "litert": the bundled engine has no TensorFlow); NULL keeps what the template says.
pd_new_config_lines <- function(template_lines, root, target, version = "", date = format(Sys.Date()), library = NULL) {
  root <- gsub("\\\\", "/", root)
  pin <- !identical(tolower(pd_derive_root(target)), tolower(normalizePath(root, winslash = "/", mustWork = FALSE)))
  header <- c(
    "# pamline project settings",
    sprintf("# Created by pamline Desktop on %s from the default settings of pamline%s.", date,
            if (nzchar(version)) paste0(" ", version) else ""),
    "# Change them in the app (Project step) or in any text editor; the app keeps these comments.",
    if (pin) "# project_root below is the project folder; other folders are relative to it."
    else "# Folders that are not absolute are relative to project_root (\".\" = the project folder).",
    "")
  body <- template_lines
  if (pin) body <- pd_yaml_set(body, "paths", "project_root", root)
  if (!is.null(library)) body <- pd_yaml_set(body, "birdnet", "library", library)
  c(header, body)
}

#' Write lines as UTF-8 with the given line endings.
pd_write_lines <- function(x, file, crlf = FALSE) {
  con <- file(file, open = "wb")
  on.exit(close(con))
  eol <- if (crlf) "\r\n" else "\n"
  writeBin(charToRaw(enc2utf8(paste0(paste(x, collapse = eol), eol))), con)
}
