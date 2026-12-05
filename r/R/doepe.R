# Client for the public search of the Official Gazette of the State of Pernambuco.
# Addresses and parameter formats live in inst/api.json (a copy of spec/api.json,
# the single source shared with the Python package).

.state <- new.env(parent = emptyenv())
.state$quota <- list()

doe_spec <- function() {
  if (is.null(.state$spec)) {
    file <- system.file("api.json", package = "doepe", mustWork = TRUE)
    .state$spec <- jsonlite::fromJSON(file, simplifyVector = FALSE)
  }
  .state$spec
}

abort_doepe <- function(class, msg) {
  cli::cli_abort("{msg}", class = c(class, "doepe_error"), call = NULL)
}

# User-facing messages go through cli; options(doepe.quiet = TRUE) silences them.
inform_doepe <- function(msg, type = c("info", "warning")) {
  if (isTRUE(getOption("doepe.quiet", FALSE))) return(invisible())
  type <- match.arg(type)
  if (type == "warning") cli::cli_alert_warning("{msg}") else cli::cli_alert_info("{msg}")
}

# Stores the quota announced by the site (x-ratelimit-* headers), per endpoint,
# and warns once when it is about to run out.
record_quota <- function(resp, url) {
  num <- function(name) {
    v <- suppressWarnings(as.integer(httr2::resp_header(resp, name)))
    if (length(v) == 1 && !is.na(v)) v else NA_integer_
  }
  limit <- num("x-ratelimit-limit")
  remaining <- num("x-ratelimit-remaining")
  if (is.na(limit) && is.na(remaining)) return(invisible())
  key <- basename(sub("\\?.*$", "", url))
  previous <- .state$quota[[key]]$remaining
  .state$quota[[key]] <- list(limit = limit, remaining = remaining, at = Sys.time())
  if (!is.na(remaining) && remaining > 0 && remaining <= 10 &&
      (is.null(previous) || is.na(previous) || previous > 10)) {
    inform_doepe(paste0(remaining, " requests left in the site quota for ", key), "warning")
  }
  invisible()
}

as_date <- function(x) {
  if (inherits(x, "POSIXt")) return(as.Date(x))
  if (inherits(x, "Date")) return(x)
  x <- as.character(x)
  for (f in c("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y")) {
    d <- as.Date(x, format = f)
    # as.Date() reads "04-12-2026" as year 4 under %Y-%m-%d; require a plausible year
    if (!is.na(d) && as.integer(format(d, "%Y")) >= 1900) return(d)
  }
  abort_doepe("doepe_date", paste0("unrecognised date: ", x, " (use YYYY-MM-DD or DD/MM/YYYY)"))
}

encode_param <- function(type, date, gazette) {
  switch(type,
    data_tracos = format(date, "%d-%m-%Y"),
    data_barras = format(date, "%d/%m/%Y"),
    diario_base64 = jsonlite::base64_enc(charToRaw(as.character(gazette))),
    diario_numero = as.character(gazette),
    abort_doepe("doepe_format", paste("unknown parameter type in api.json:", type))
  )
}

user_agent <- function() {
  getOption("doepe.user_agent", "doepe-r/0.1.0 (unofficial client; research)")
}

# A response worth retrying: 5xx, or a 429 whose requested wait fits under
# options(doepe.max_wait), 1800 s. Also records the quota of every attempt.
is_transient <- function(resp) {
  record_quota(resp, httr2::resp_url(resp))
  status <- httr2::resp_status(resp)
  if (status == 429) {
    return(wait_429(resp) <= getOption("doepe.max_wait", 1800))
  }
  status >= 500
}

# Wait requested by the site on a 429 (Retry-After) or options(doepe.retry_wait), 60 s.
wait_429 <- function(resp) {
  wait <- suppressWarnings(as.numeric(httr2::resp_header(resp, "Retry-After")))
  if (length(wait) != 1 || is.na(wait)) getOption("doepe.retry_wait", 60) else wait
}

# Time until the next attempt: on 429, what the site asks; on 5xx, NA (use the backoff).
wait_after <- function(resp) {
  if (httr2::resp_status(resp) != 429) return(NA)
  wait <- wait_429(resp)
  if (wait >= 5) {
    inform_doepe(paste0("site request quota exhausted; waiting ", round(wait), " s"), "warning")
  }
  wait
}

# Performs the request with httr2: req_throttle() paces it (options(doepe.interval), 2 s)
# and req_retry() repeats 5xx and 429 up to 3 times. A 403 is never retried.
# With `body` the request is a POST with a JSON body; `headers` are added to it.
perform <- function(url, params = list(), body = NULL, headers = list()) {
  req <- httr2::request(url)
  if (length(params)) req <- httr2::req_url_query(req, !!!params)
  if (!is.null(body)) req <- httr2::req_body_json(req, body)
  if (length(headers)) req <- httr2::req_headers(req, !!!headers)
  req <- httr2::req_user_agent(req, user_agent())
  req <- httr2::req_timeout(req, 60)
  req <- httr2::req_error(req, is_error = function(resp) FALSE)
  interval <- getOption("doepe.interval", 2)
  if (interval > 0) req <- httr2::req_throttle(req, capacity = 1, fill_time_s = interval)
  req <- httr2::req_retry(
    req,
    max_tries = 3,
    is_transient = is_transient,
    after = wait_after,
    backoff = function(attempt) 2^attempt
  )
  # httr2 announces every wait (pacing and retry); doepe.quiet silences that too.
  resp <- if (isTRUE(getOption("doepe.quiet", FALSE))) {
    suppressMessages(httr2::req_perform(req))
  } else {
    httr2::req_perform(req)
  }
  status <- httr2::resp_status(resp)
  record_quota(resp, url)
  if (status == 429) {
    abort_doepe("doepe_rate_limit", paste0(
      "the site answered 429 (request quota exhausted) at ", url,
      ". Wait before trying again."
    ))
  }
  if (status == 403) {
    abort_doepe("doepe_blocked", paste0(
      "the site refused the request (403) at ", url,
      ". Do not insist: slow down or stop."
    ))
  }
  if (status >= 400) abort_doepe("doepe_http", paste0("HTTP ", status, " at ", url))
  resp
}

query <- function(name, date = NULL, gazette = 1) {
  spec <- doe_spec()
  ep <- spec$endpoints[[name]]
  params <- lapply(ep$params, encode_param, date = date, gazette = gazette)
  resp <- perform(paste0(spec$base_api, ep$caminho), params)
  validate(name, ep, httr2::resp_body_string(resp, encoding = "UTF-8"))
}

validate <- function(name, ep, text) {
  value <- tryCatch(
    jsonlite::fromJSON(text, simplifyVector = FALSE),
    error = function(e) abort_doepe("doepe_format", paste0(name, ": the response is not JSON"))
  )
  if (ep$resposta == "lista") {
    if (!is.list(value) || !is.null(names(value))) {
      abort_doepe("doepe_format", paste0(name, ": expected a list"))
    }
    for (item in value) {
      missing <- setdiff(unlist(ep$campos), names(item))
      if (length(missing)) {
        abort_doepe("doepe_format", paste0(name, ": item without the fields ", toString(missing)))
      }
    }
  } else if (ep$resposta == "logico") {
    if (!is.logical(value) || length(value) != 1) {
      abort_doepe("doepe_format", paste0(name, ": expected true/false"))
    }
  } else if (ep$resposta == "data_barras") {
    d <- if (is.character(value)) as.Date(value, format = "%d/%m/%Y") else NA
    if (is.na(d)) abort_doepe("doepe_format", paste0(name, ": expected a date"))
    value <- d
  }
  value
}

field <- function(items, name, empty) {
  vapply(items, function(m) {
    v <- m[[name]]
    if (is.null(v) || identical(v, "")) empty else methods::as(v, class(empty))
  }, empty)
}

items_table <- function(raw, extra = FALSE) {
  tibble::tibble(
    codigo = field(raw, "codigo", NA_integer_),
    data = as.Date(field(raw, "dataPublicacao", NA_character_)),
    diario = field(raw, "codigoDiario", NA_integer_),
    categoria = field(raw, "nomeCategoria", NA_character_),
    codigo_categoria = field(raw, "codigoCategoria", NA_integer_),
    codigo_categoria_pai = field(raw, "codigoCategoriaPai", NA_integer_),
    titulo = field(raw, "titulo", NA_character_),
    subtitulo = field(raw, "subtitulo", NA_character_),
    texto = field(raw, "texto", NA_character_),
    resumo = field(raw, "resumo", NA_character_),
    extra = rep(extra, length(raw))
  )
}

cache_path <- function() {
  op <- getOption("doepe.cache")
  if (isFALSE(op)) return(NULL)
  if (is.character(op)) op else tools::R_user_dir("doepe", "cache")
}

one_edition <- function(day, gazette, extra) {
  name <- if (extra) "materias_extra" else "materias"
  spec <- doe_spec()
  ep <- spec$endpoints[[name]]
  file <- NULL
  dir <- cache_path()
  if (!is.null(dir) && day < Sys.Date()) {
    file <- file.path(dir, gazette, paste0(format(day), if (extra) "E", ".json"))
    if (file.exists(file)) {
      text <- paste(readLines(file, encoding = "UTF-8", warn = FALSE), collapse = "\n")
      return(items_table(validate(name, ep, text), extra))
    }
  }
  params <- lapply(ep$params, encode_param, date = day, gazette = gazette)
  resp <- perform(paste0(spec$base_api, ep$caminho), params)
  raw <- validate(name, ep, httr2::resp_body_string(resp, encoding = "UTF-8"))
  # the extra query embeds the PDF in the "file" field; it does not go to the cache
  raw <- lapply(raw, function(m) m[names(m) != "file"])
  if (!is.null(file)) {
    dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
    tmp <- paste0(file, ".tmp")
    writeLines(enc2utf8(as.character(jsonlite::toJSON(raw, auto_unbox = TRUE))), tmp, useBytes = TRUE)
    file.rename(tmp, file)
  }
  items_table(raw, extra)
}

# Portuguese values of the alias argument `edicao`, mapped to `edition`.
edition_from_pt <- function(edicao) {
  edicao <- match.arg(edicao, c("todas", "normal", "extra"))
  c(todas = "all", normal = "regular", extra = "extra")[[edicao]]
}

#' Items published on a day
#'
#' Returns the items ("matérias") published in the gazette on a date, as
#' plain text. A day without an edition returns a tibble with zero rows.
#'
#' Editions of days before today are cached on disk (see [doe_cache_dir()]).
#' Requests are paced at one every 2 seconds (`options(doepe.interval = )`).
#' The site reports a balance of 50 for item queries per time window, and each
#' query was seen to spend 2 of it, so about 25 queries (see [doe_quota()]); when
#' the quota runs out it answers 429 and asks for a wait (15 minutes was
#' observed). The package waits and carries on, up to
#' `options(doepe.max_wait = 1800)` seconds per wait. Warnings and progress
#' bars use the cli package; `options(doepe.quiet = TRUE)` silences them.
#'
#' `doe_materias()` is a Portuguese alias with Portuguese argument names.
#'
#' @param date Date of the edition: a `Date`, or text as `"YYYY-MM-DD"` or
#'   `"DD/MM/YYYY"`.
#' @param gazette Code of the gazette (1 = Official Gazette of the State).
#'   See [doe_gazettes()].
#' @param edition `"all"` (default) returns the regular and the extra edition,
#'   without repeating items; `"regular"` or `"extra"` return only one.
#'   `"all"` costs two requests per day not yet cached.
#' @param data,diario,edicao Arguments of the Portuguese alias: the same as
#'   `date`, `gazette` and `edition` (with values `"todas"`, `"normal"` and
#'   `"extra"`).
#' @return A tibble with one row per item and the columns `codigo`, `data`,
#'   `diario`, `categoria`, `codigo_categoria`, `codigo_categoria_pai`,
#'   `titulo`, `subtitulo`, `texto`, `resumo` and `extra` (which query the
#'   item came from). Column names follow the source and are in Portuguese.
#' @examplesIf interactive()
#' items <- doe_items("2026-12-04")
#' doe_filter(items, text = "condepe")
#' @export
doe_items <- function(date, gazette = 1, edition = c("all", "regular", "extra")) {
  edition <- match.arg(edition)
  day <- as_date(date)
  parts <- list()
  if (edition != "extra") parts$regular <- one_edition(day, gazette, extra = FALSE)
  if (edition != "regular") {
    e <- one_edition(day, gazette, extra = TRUE)
    # The regular query may already bring the items of the extra edition (with
    # text); the extra query repeats them without text. Keep the first of each code.
    if (!is.null(parts$regular)) e <- e[!e$codigo %in% parts$regular$codigo, , drop = FALSE]
    parts$extra <- e
  }
  do.call(rbind, unname(parts))
}

#' @rdname doe_items
#' @export
doe_materias <- function(data, diario = 1, edicao = c("todas", "normal", "extra")) {
  doe_items(data, diario, edition_from_pt(edicao))
}

#' Items of a date range
#'
#' Queries the editions of every day between two dates (inclusive), with a
#' progress bar. Days already cached cost no request.
#'
#' `doe_materias_periodo()` is a Portuguese alias with Portuguese argument
#' names.
#'
#' @param start,end Dates, as in [doe_items()].
#' @inheritParams doe_items
#' @param inicio,fim Arguments of the Portuguese alias: the same as `start`
#'   and `end`.
#' @param diario,edicao Arguments of the Portuguese alias: the same as
#'   `gazette` and `edition`.
#' @return A tibble like the one returned by [doe_items()].
#' @examplesIf interactive()
#' doe_items_range("2026-12-01", "2026-12-04", edition = "regular")
#' @export
doe_items_range <- function(start, end, gazette = 1, edition = c("all", "regular", "extra")) {
  edition <- match.arg(edition)
  days <- seq(as_date(start), as_date(end), by = "day")
  parts <- vector("list", length(days))
  quiet <- isTRUE(getOption("doepe.quiet", FALSE))
  if (!quiet) cli::cli_progress_bar("Downloading editions", total = length(days))
  for (i in seq_along(days)) {
    parts[[i]] <- doe_items(days[i], gazette, edition)
    if (!quiet) cli::cli_progress_update()
  }
  if (!quiet) cli::cli_progress_done()
  do.call(rbind, parts)
}

#' @rdname doe_items_range
#' @export
doe_materias_periodo <- function(inicio, fim, diario = 1, edicao = c("todas", "normal", "extra")) {
  doe_items_range(inicio, fim, diario, edition_from_pt(edicao))
}

normalise <- function(x) {
  x[is.na(x)] <- ""
  tolower(chartr(
    "\u00e1\u00e0\u00e2\u00e3\u00e4\u00e9\u00e8\u00ea\u00eb\u00ed\u00ec\u00ee\u00ef\u00f3\u00f2\u00f4\u00f5\u00f6\u00fa\u00f9\u00fb\u00fc\u00e7\u00c1\u00c0\u00c2\u00c3\u00c4\u00c9\u00c8\u00ca\u00cb\u00cd\u00cc\u00ce\u00cf\u00d3\u00d2\u00d4\u00d5\u00d6\u00da\u00d9\u00db\u00dc\u00c7",
    "aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC",
    enc2utf8(x)
  ))
}

#' Filter items by term and by category
#'
#' Matching ignores case and accents. With several terms, one match is enough.
#'
#' `doe_filtrar()` is a Portuguese alias with Portuguese argument names.
#'
#' @param items A tibble returned by [doe_items()].
#' @param text One or more terms searched in the title and in the text.
#' @param category Part of the category name (for example `"fazenda"`).
#' @param materias,texto,categoria Arguments of the Portuguese alias: the same
#'   as `items`, `text` and `category`.
#' @return The rows of `items` that match.
#' @examples
#' items <- data.frame(
#'   titulo = c("Portaria", NA),
#'   texto = c("Designar servidor da Agência CONDEPE/FIDEM", "Aviso de licitação"),
#'   categoria = c("Secretarias de Estado > Planejamento", "Licitações e Contratos > UPE")
#' )
#' doe_filter(items, text = "condepe")
#' doe_filter(items, category = "licitacoes")
#' @export
doe_filter <- function(items, text = NULL, category = NULL) {
  keep <- rep(TRUE, nrow(items))
  if (!is.null(category)) {
    keep <- keep & grepl(normalise(category), normalise(items$categoria), fixed = TRUE)
  }
  if (length(text)) {
    body <- paste(normalise(items$titulo), normalise(items$texto), sep = "\n")
    found <- Reduce(`|`, lapply(normalise(text), grepl, x = body, fixed = TRUE))
    keep <- keep & found
  }
  items[keep, , drop = FALSE]
}

#' @rdname doe_filter
#' @export
doe_filtrar <- function(materias, texto = NULL, categoria = NULL) {
  doe_filter(materias, texto, categoria)
}

#' Search by word in a date range (experimental)
#'
#' Searches a word in every edition between two dates, in one request, using
#' the word search of the gazette's website. That search answers only to
#' requests that state the site's own page as their origin (the `Referer`
#' header). The package sends that header; the site may stop accepting it, and
#' this function may change or be removed in any version. The supported way
#' to find a term is [doe_items_range()] followed by [doe_filter()].
#'
#' The results come in the order of the site (relevance, not date) and hold
#' excerpts, not the full text. For the full text, query the day with
#' [doe_items()] and pick the item by `codigo`.
#'
#' The site matches loosely: a search for "fidem" also returned items with
#' "fiduciaria" and "fidedignas". The column `termos` holds the words the site
#' matched in each item; check it before trusting a result.
#'
#' `doe_buscar()` is a Portuguese alias with Portuguese argument names.
#'
#' @param text Word or words to search.
#' @param start,end Dates of the range (inclusive), as in [doe_items()].
#' @inheritParams doe_items
#' @param category Code of a category (`id` in [doe_categories()]), to
#'   restrict the search to it.
#' @param limit Maximum number of results; `NULL` (default) returns all. Each
#'   request brings up to 100.
#' @param texto,inicio,fim,diario,categoria,limite Arguments of the Portuguese
#'   alias: the same as `text`, `start`, `end`, `gazette`, `category` and
#'   `limit`.
#' @return A tibble with one row per item found and the columns `codigo`,
#'   `data`, `categoria`, `texto` (excerpts where the term was found),
#'   `resumo` (beginning of the item) and `termos` (a list column with the
#'   words the site matched, as written in the item).
#' @examplesIf interactive()
#' doe_search("condepe", "2026-11-01", "2026-11-30")
#' @keywords internal
#' @export
doe_search <- function(text, start, end, gazette = 1, category = NULL, limit = NULL) {
  if (!is.character(text) || length(text) != 1 || is.na(text) || !nzchar(trimws(text))) {
    abort_doepe("doepe_search", "text must be a word or words to search")
  }
  first <- as_date(start)
  last <- as_date(end)
  if (first > last) abort_doepe("doepe_search", "start must not be after end")
  if (!is.null(limit) && limit < 1) abort_doepe("doepe_search", "limit must be at least 1")
  spec <- doe_spec()
  ep <- spec$endpoints$busca
  if (!isTRUE(.state$warned_search)) {
    .state$warned_search <- TRUE
    inform_doepe("doe_search() is experimental: it may change or stop working", "warning")
  }
  url <- paste0(spec$base_api, ep$caminho)
  a <- encode_param("data_barras", first, gazette)
  b <- encode_param("data_barras", last, gazette)
  raw <- list()
  repeat {
    size <- if (is.null(limit)) ep$pagina else min(ep$pagina, limit - length(raw))
    body <- list(
      first = length(raw),
      maxResults = size,
      palavras = trimws(text),
      dataInicial = a,
      dataFinal = b,
      intervaloAno = paste0(a, "-", b),
      codigoDiario = as.character(gazette)
    )
    if (!is.null(category)) body$codigoCategoria <- category
    resp <- perform(url, body = body, headers = list(Referer = ep$referer))
    value <- tryCatch(
      jsonlite::fromJSON(httr2::resp_body_string(resp, encoding = "UTF-8"), simplifyVector = FALSE),
      error = function(e) abort_doepe("doepe_format", "busca: the response is not JSON")
    )
    total <- if (is.list(value)) value$rowCount else NULL
    if (!is.list(value) || is.null(names(value)) || !is.list(value$list) ||
        !is.numeric(total) || length(total) != 1) {
      abort_doepe("doepe_format", "busca: expected an object with list and rowCount")
    }
    for (item in value$list) {
      missing <- setdiff(unlist(ep$campos), names(item))
      if (length(missing)) {
        abort_doepe("doepe_format", paste0("busca: item without the fields ", toString(missing)))
      }
    }
    raw <- c(raw, value$list)
    done <- length(raw) >= total || (!is.null(limit) && length(raw) >= limit)
    if (done || !length(value$list)) break
  }
  text <- field(raw, "texto", NA_character_)
  text[is.na(text)] <- ""
  mark <- "<span class=\"highlight\">(.*?)</span>"
  tibble::tibble(
    codigo = field(raw, "codigo", NA_integer_),
    data = as.Date(field(raw, "dataPublicacao", NA_character_)),
    categoria = field(raw, "nomeCategoria", NA_character_),
    # the site marks what it matched with <span class="highlight">: drop the marks
    # from the text and keep the distinct words apart
    texto = gsub(mark, "\\1", text, perl = TRUE),
    resumo = field(raw, "resumo", NA_character_),
    termos = lapply(regmatches(text, gregexpr(mark, text, perl = TRUE)), function(x) {
      unique(gsub(mark, "\\1", x, perl = TRUE))
    })
  )
}

#' @rdname doe_search
#' @export
doe_buscar <- function(texto, inicio, fim, diario = 1, categoria = NULL, limite = NULL) {
  doe_search(texto, inicio, fim, diario, categoria, limite)
}

#' Is there an edition on the date?
#'
#' `doe_existe_edicao()` is a Portuguese alias with Portuguese argument names.
#'
#' @inheritParams doe_items
#' @param extra If `TRUE`, asks about the extra edition.
#' @param data,diario Arguments of the Portuguese alias: the same as `date`
#'   and `gazette`.
#' @return `TRUE` or `FALSE`.
#' @examplesIf interactive()
#' doe_edition_exists("2026-12-04")
#' doe_edition_exists("2026-11-15", extra = TRUE)
#' @export
doe_edition_exists <- function(date, gazette = 1, extra = FALSE) {
  query(if (extra) "existe_extra" else "existe_edicao", as_date(date), gazette)
}

#' @rdname doe_edition_exists
#' @export
doe_existe_edicao <- function(data, diario = 1, extra = FALSE) {
  doe_edition_exists(data, diario, extra)
}

#' Date of the last published edition
#'
#' `doe_ultima_edicao()` is a Portuguese alias.
#'
#' @inheritParams doe_items
#' @param diario Argument of the Portuguese alias: the same as `gazette`.
#' @return A `Date`.
#' @examplesIf interactive()
#' doe_last_edition()
#' @export
doe_last_edition <- function(gazette = 1) {
  query("ultima_edicao", gazette = gazette)
}

#' @rdname doe_last_edition
#' @export
doe_ultima_edicao <- function(diario = 1) {
  doe_last_edition(diario)
}

#' Categories (government bodies) of a gazette
#'
#' `doe_categorias()` is a Portuguese alias.
#'
#' @inheritParams doe_items
#' @param diario Argument of the Portuguese alias: the same as `gazette`.
#' @return A tibble with `id`, `nome`, `id_pai`, `nome_pai` and `ativo`.
#' @examplesIf interactive()
#' doe_categories()
#' @export
doe_categories <- function(gazette = 1) {
  raw <- query("categorias", gazette = gazette)
  tibble::tibble(
    id = field(raw, "id", NA_integer_),
    nome = field(raw, "nome", NA_character_),
    id_pai = field(raw, "idPai", NA_integer_),
    nome_pai = field(raw, "nomePai", NA_character_),
    ativo = field(raw, "ativo", NA)
  )
}

#' @rdname doe_categories
#' @export
doe_categorias <- function(diario = 1) {
  doe_categories(diario)
}

#' Gazettes hosted by the system
#'
#' `doe_diarios()` is a Portuguese alias.
#'
#' @return A tibble with `codigo` and `nome`.
#' @examplesIf interactive()
#' doe_gazettes()
#' @export
doe_gazettes <- function() {
  raw <- query("diarios")
  tibble::tibble(
    codigo = field(raw, "codigo", NA_integer_),
    nome = field(raw, "nomeFantasia", NA_character_)
  )
}

#' @rdname doe_gazettes
#' @export
doe_diarios <- function() {
  doe_gazettes()
}

file_url <- function(type, date, gazette, extra) {
  spec <- doe_spec()
  path <- spec$arquivos[[type]]
  path <- gsub("{diario}", gazette, path, fixed = TRUE)
  path <- gsub("{data_iso}", format(as_date(date)), path, fixed = TRUE)
  path <- gsub("{sufixo_extra}", if (extra) spec$sufixo_extra else "", path, fixed = TRUE)
  paste0(spec$base_arquivos, "/", path)
}

#' Address of the PDF and of the cover of an edition
#'
#' These functions only build the address; they make no request.
#' `doe_url_pdf()` and `doe_url_capa()` are Portuguese aliases with Portuguese
#' argument names.
#'
#' @inheritParams doe_items
#' @param extra If `TRUE`, the address of the extra edition.
#' @param data,diario Arguments of the Portuguese alias: the same as `date`
#'   and `gazette`.
#' @return An address (a string).
#' @examples
#' doe_pdf_url("2026-12-04")
#' doe_cover_url("2026-12-04")
#' @export
doe_pdf_url <- function(date, gazette = 1, extra = FALSE) {
  file_url("pdf", date, gazette, extra)
}

#' @rdname doe_pdf_url
#' @export
doe_cover_url <- function(date, gazette = 1, extra = FALSE) {
  file_url("capa", date, gazette, extra)
}

#' @rdname doe_pdf_url
#' @export
doe_url_pdf <- function(data, diario = 1, extra = FALSE) {
  doe_pdf_url(data, diario, extra)
}

#' @rdname doe_pdf_url
#' @export
doe_url_capa <- function(data, diario = 1, extra = FALSE) {
  doe_cover_url(data, diario, extra)
}

#' Download the PDF of the full edition
#'
#' `doe_baixar_pdf()` is a Portuguese alias with Portuguese argument names.
#'
#' @inheritParams doe_items
#' @inheritParams doe_pdf_url
#' @param dest Directory or file name where the PDF is written.
#' @param destino Argument of the Portuguese alias: the same as `dest`.
#' @param data,diario Arguments of the Portuguese alias: the same as `date`
#'   and `gazette`.
#' @return The path of the file written, invisibly.
#' @examplesIf interactive()
#' doe_download_pdf("2026-12-04", tempdir())
#' @export
doe_download_pdf <- function(date, dest, gazette = 1, extra = FALSE) {
  url <- doe_pdf_url(date, gazette, extra)
  if (dir.exists(dest)) dest <- file.path(dest, basename(url))
  resp <- perform(url)
  writeBin(httr2::resp_body_raw(resp), dest)
  invisible(dest)
}

#' @rdname doe_download_pdf
#' @export
doe_baixar_pdf <- function(data, destino, diario = 1, extra = FALSE) {
  doe_download_pdf(data, destino, diario, extra)
}

#' Request quota announced by the site
#'
#' The site allows a limited number of requests per time window, with a
#' separate quota for each address (a balance of 50 for items and 100 for the
#' other queries was observed, each query spending 2), and reports the balance
#' in the response headers.
#' This function returns the last balance seen in the session, without
#' making a request.
#'
#' `doe_cota()` is a Portuguese alias.
#'
#' @return A tibble with `endpoint`, `limit`, `remaining` and `at` (when it
#'   was seen); zero rows if the site has not reported it yet.
#' @examples
#' doe_quota()
#' @export
doe_quota <- function() {
  quota <- .state$quota
  tibble::tibble(
    endpoint = as.character(names(quota)),
    limit = vapply(quota, function(x) x$limit, integer(1), USE.NAMES = FALSE),
    remaining = vapply(quota, function(x) x$remaining, integer(1), USE.NAMES = FALSE),
    at = as.POSIXct(vapply(quota, function(x) as.numeric(x$at), numeric(1), USE.NAMES = FALSE))
  )
}

#' @rdname doe_quota
#' @export
doe_cota <- function() {
  doe_quota()
}

#' Cache directory and clean-up
#'
#' Editions of days before today are stored on disk so that the site quota
#' is not spent twice. `doe_cache_dir()` tells where; `doe_cache_clear()`
#' removes the stored files.
#'
#' The default directory is the user cache directory of the package
#' (`tools::R_user_dir("doepe", "cache")`). `options(doepe.cache = "path")`
#' changes it and `options(doepe.cache = FALSE)` turns the cache off.
#'
#' `doe_limpar_cache()` is a Portuguese alias with a Portuguese argument name.
#'
#' @param before If given, removes only the editions before this date.
#' @param antes_de Argument of the Portuguese alias: the same as `before`.
#' @return `doe_cache_dir()` returns the path of the directory (or `NULL`
#'   when the cache is off). `doe_cache_clear()` returns, invisibly, the
#'   number of files removed.
#' @examples
#' doe_cache_dir()
#' @examplesIf interactive()
#' doe_cache_clear(before = "2026-01-01")
#' @export
doe_cache_dir <- function() {
  cache_path()
}

#' @rdname doe_cache_dir
#' @export
doe_cache_clear <- function(before = NULL) {
  dir <- cache_path()
  if (is.null(dir) || !dir.exists(dir)) return(invisible(0L))
  files <- list.files(dir, pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}E?[.]json$",
                      recursive = TRUE, full.names = TRUE)
  if (!is.null(before)) {
    days <- as.Date(substr(basename(files), 1, 10))
    files <- files[days < as_date(before)]
  }
  removed <- sum(file.remove(files))
  inform_doepe(paste0(removed, " file(s) removed from the cache"))
  invisible(removed)
}

#' @rdname doe_cache_dir
#' @export
doe_limpar_cache <- function(antes_de = NULL) {
  doe_cache_clear(antes_de)
}
