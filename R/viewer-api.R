.viewer_api_base <- function(source) {
  paste0(sub("/+$", "", source), "/api")
}

.blank_viewer_token <- function(values) {
  values <- as.character(values)
  values[is.na(values) | !nzchar(trimws(values)) | tolower(values) == "none"] <- ""
  values
}

.parse_viewer_geomorph_file <- function(filename) {
  stem <- basename(filename)
  while (grepl("\\.tif$", stem, ignore.case = TRUE)) {
    stem <- substr(stem, 1L, nchar(stem) - 4L)
  }
  if (!nzchar(stem)) return(NULL)
  if (grepl("^eulittoral_zone_", stem, ignore.case = TRUE)) {
    suffix <- sub("^eulittoral_zone_", "", stem, ignore.case = TRUE)
    experiment <- if (tolower(suffix) == "baseline") "baseline" else tolower(suffix)
    return(list(
      layer = "eulittoral_zone",
      experiment = experiment,
      period = ""
    ))
  }
  list(layer = stem, experiment = "", period = "")
}

.normalize_viewer_records <- function(table) {
  out <- data.frame(
    resolution_code = table$resolution,
    period_type = table$periodType,
    folder = table$folder,
    file = table$file,
    variable = table$variable,
    model = .blank_viewer_token(table$model),
    experiment = .blank_viewer_token(table$experiment),
    period = .blank_viewer_token(table$period),
    layer = .blank_viewer_token(table$layer),
    predictor = .blank_viewer_token(table$predictor),
    stringsAsFactors = FALSE
  )
  geo <- out$folder == "geomorphologic_features"
  if (any(geo)) {
    for (index in which(geo)) {
      parsed <- .parse_viewer_geomorph_file(out$file[index])
      if (is.null(parsed)) next
      out$variable[index] <- "geomorphologic_features"
      out$model[index] <- ""
      out$layer[index] <- parsed$layer
      out$experiment[index] <- parsed$experiment
      out$period[index] <- parsed$period
      out$predictor[index] <- ""
    }
  }
  out$period[geo & tolower(out$period) == "present"] <- ""
  out
}

.unpack_viewer_catalog <- function(packed) {
  fields <- packed$fields
  records <- packed$records
  strings <- packed$strings
  if (!is.matrix(records)) stop("The viewer catalog is not a matrix of records.", call. = FALSE)
  decoded <- strings[records + 1L]
  dim(decoded) <- dim(records)
  table <- as.data.frame(decoded, stringsAsFactors = FALSE)
  names(table) <- fields
  .normalize_viewer_records(table)
}

.resolution_viewer_code <- function(resolution) {
  resolution <- suppressWarnings(as.numeric(resolution[[1L]]))
  if (length(resolution) != 1L || !is.finite(resolution)) {
    stop("`resolution` must be 0.05 or 0.25.", call. = FALSE)
  }
  if (abs(resolution - 0.05) < 1e-6) return("005")
  if (abs(resolution - 0.25) < 1e-6) return("025")
  stop("`resolution` must be 0.05 or 0.25.", call. = FALSE)
}

.catalog_path_dir <- function(period_type, resolution_code) {
  sprintf("%s %s", period_type, resolution_code)
}

.viewer_scalar <- function(value) {
  if (length(value) == 0L) return("")
  text <- trimws(as.character(value[[1L]]))
  if (is.na(text)) return("")
  text
}

.viewer_api_params <- function(layer) {
  resolution <- .resolution_viewer_code(layer$resolution)
  variable <- .viewer_scalar(layer$variable)
  if (identical(variable, "geomorphologic_features")) {
    feature <- .viewer_scalar(layer$layer)
    experiment <- .viewer_scalar(layer$experiment)
    if (identical(feature, "eulittoral_zone") && nzchar(experiment)) {
      feature <- paste0("eulittoral_zone_", toupper(experiment))
    }
    return(list(
      resolution = resolution,
      periodType = .viewer_scalar(layer$period_type),
      variable = "geomorphologic_features",
      period = "present",
      experiment = feature,
      model = "none",
      layer = "none",
      predictor = "none"
    ))
  }
  list(
    resolution = resolution,
    periodType = .viewer_scalar(layer$period_type),
    variable = .viewer_scalar(layer$source_variable),
    period = .viewer_scalar(layer$period),
    experiment = .viewer_scalar(layer$experiment),
    model = .viewer_scalar(layer$model),
    layer = .viewer_scalar(layer$layer),
    predictor = .viewer_scalar(layer$predictor)
  )
}

.viewer_query_string <- function(params) {
  pieces <- vapply(names(params), function(name) {
    value <- params[[name]]
    if (is.na(value) || !nzchar(value)) return("")
    paste0(
      utils::URLencode(name, reserved = TRUE),
      "=",
      utils::URLencode(value, reserved = TRUE)
    )
  }, character(1), USE.NAMES = FALSE)
  pieces <- pieces[nzchar(pieces)]
  paste(pieces, collapse = "&")
}

.viewer_download_url <- function(base, layer, extent = NULL) {
  query <- .viewer_query_string(.viewer_api_params(layer))
  url <- paste0(.viewer_api_base(base), "/download?", query)
  if (!is.null(extent)) {
    box <- as.numeric(extent)
    if (length(box) == 4L && all(is.finite(box))) {
      url <- paste0(
        url, "&west=", box[1], "&south=", box[3],
        "&east=", box[2], "&north=", box[4]
      )
    }
  }
  url
}

.is_viewer_download_url <- function(url) {
  is.character(url) && length(url) == 1L && grepl("/api/download\\?", url, ignore.case = TRUE)
}

.read_json_url <- function(url) {
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("Install jsonlite to use the MareStrata viewer API.", call. = FALSE)
  }
  con <- url(url, "rb")
  on.exit(close(con), add = TRUE)
  txt <- paste(readLines(con, warn = FALSE), collapse = "\n")
  jsonlite::fromJSON(txt, simplifyVector = TRUE)
}

.probe_viewer_api <- function(base) {
  status <- tryCatch({
    old_warn <- getOption("warn")
    options(warn = -1L)
    on.exit(options(warn = old_warn), add = TRUE)
    .read_json_url(paste0(.viewer_api_base(base), "/status"))
  }, error = function(e) NULL)
  if (is.null(status) || !is.list(status)) return(FALSE)
  isTRUE(status$ready)
}

.viewer_api_enabled <- function(base) {
  if (!.is_remote_source(base)) return(FALSE)
  forced <- getOption("marestrata.viewer_api", NULL)
  if (is.logical(forced) && length(forced) == 1L && !is.na(forced)) return(isTRUE(forced))
  host <- sub("^https?://", "", base, ignore.case = TRUE)
  host <- sub("/.*", "", host)
  if (grepl("(^|\\.)marestrata\\.com$", host, ignore.case = TRUE)) return(TRUE)
  if (exists("viewer_api", envir = .marestrata, inherits = FALSE)) {
    cached <- .marestrata$viewer_api
    if (is.list(cached) && identical(cached$base, base)) return(isTRUE(cached$enabled))
  }
  enabled <- .probe_viewer_api(base)
  .marestrata$viewer_api <- list(base = base, enabled = enabled)
  enabled
}

.variable_metadata_table <- function() {
  bundled <- .bundled_catalog()
  keys <- paste(bundled$folder, bundled$source_variable, sep = "|")
  keep <- !duplicated(keys)
  data.frame(
    folder = bundled$folder[keep],
    name = bundled$source_variable[keep],
    longName = bundled$long_name[keep],
    standardName = bundled$standard_name[keep],
    units = bundled$units[keep],
    stringsAsFactors = FALSE
  )
}

.catalog_from_viewer_records <- function(records) {
  if (!nrow(records)) stop("The viewer catalog has no layers.", call. = FALSE)
  variables <- .variable_metadata_table()
  period_text <- ifelse(is.na(records$period), "", as.character(records$period))
  period_parts <- strsplit(period_text, "_", fixed = TRUE)
  year_start <- as.integer(vapply(period_parts, function(parts) {
    if (!length(parts) || !nzchar(parts[1])) NA_character_ else parts[1]
  }, character(1)))
  year_end <- as.integer(vapply(period_parts, function(parts) {
    if (length(parts) >= 2L && nzchar(parts[2])) parts[2] else NA_character_
  }, character(1)))
  depth_m <- rep(NA_integer_, nrow(records))
  is_depth <- grepl("^layer[0-9]+$", records$layer)
  depth_m[is_depth] <- as.integer(sub("^layer", "", records$layer[is_depth]))
  index <- match(tolower(records$variable), tolower(variables$name))
  static <- records$folder == "geomorphologic_features"
  long_name <- variables$longName[index]
  standard_name <- variables$standardName[index]
  units <- variables$units[index]
  folder_index <- match(records$folder, variables$folder)
  if (any(!static & is.na(index) & !is.na(folder_index))) {
    long_name[is.na(long_name)] <- variables$longName[folder_index[is.na(long_name)]]
    standard_name[is.na(standard_name)] <- variables$standardName[folder_index[is.na(standard_name)]]
    units[is.na(units)] <- variables$units[folder_index[is.na(units)]]
  }
  if (any(static)) {
    fill <- static & is.na(long_name)
    long_name[fill] <- records$layer[fill]
    standard_name[fill] <- records$layer[fill]
  }
  resolution <- ifelse(
    records$resolution_code %in% c("005", "5", "0.05"), 0.05,
    ifelse(records$resolution_code %in% c("025", "25", "0.25"), 0.25, NA_real_)
  )
  catalog <- data.frame(
    path = paste(.catalog_path_dir(records$period_type, records$resolution_code), records$folder, records$file, sep = "/"),
    resolution = resolution,
    period_type = records$period_type,
    variable = records$folder,
    source_variable = records$variable,
    long_name = long_name,
    standard_name = standard_name,
    units = units,
    folder = records$folder,
    model = records$model,
    experiment = records$experiment,
    period = period_text,
    year_start = year_start,
    year_end = year_end,
    layer = records$layer,
    depth_m = depth_m,
    predictor = records$predictor,
    file = records$file,
    stringsAsFactors = FALSE
  )
  if (anyDuplicated(catalog$path)) {
    catalog <- catalog[!duplicated(catalog$path), , drop = FALSE]
  }
  rownames(catalog) <- NULL
  .normalize_catalog(catalog)
}

.fetch_viewer_api_catalog <- function(base_url) {
  packed <- .read_json_url(paste0(.viewer_api_base(base_url), "/catalog"))
  records <- .unpack_viewer_catalog(packed)
  catalog <- .catalog_from_viewer_records(records)
  .store_catalog_cache(catalog, base_url)
  catalog
}

.layer_urls <- function(layers, base) {
  if (!nrow(layers)) return(character())
  if (.viewer_api_enabled(base)) {
    return(vapply(seq_len(nrow(layers)), function(i) {
      .viewer_download_url(base, layers[i, , drop = FALSE])
    }, character(1), USE.NAMES = FALSE))
  }
  .layer_location(layers$path, base)
}