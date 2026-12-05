# Testes sem rede: as respostas vêm das amostras de spec/fixtures (cópia em fixtures/).

amostra <- function(nome) {
  paste(readLines(test_path("fixtures", nome), encoding = "UTF-8", warn = FALSE), collapse = "\n")
}

falso <- function(respostas) {
  urls <- character()
  mock <- function(req) {
    urls <<- c(urls, req$url)
    for (trecho in names(respostas)) {
      if (grepl(trecho, req$url, fixed = TRUE)) {
        r <- respostas[[trecho]]
        if (is.numeric(r)) return(httr2::response(status_code = r))
        if (is.list(r)) return(httr2::response(status_code = 200, headers = r$headers, body = charToRaw(r$body)))
        return(httr2::response(
          status_code = 200,
          headers = list("Content-Type" = "application/json"),
          body = if (is.raw(r)) r else charToRaw(enc2utf8(r))
        ))
      }
    }
    stop("url inesperada: ", req$url)
  }
  list(mock = mock, urls = function() urls)
}

local_sem_cache <- function(env = parent.frame()) {
  withr::local_options(list(doepe.interval = 0, doepe.cache = FALSE, doepe.quiet = TRUE), .local_envir = env)
}

test_that("materias monta a url e converte", {
  local_sem_cache()
  f <- falso(list("buscarDiario?" = amostra("materias.json")))
  httr2::local_mocked_responses(f$mock)
  m <- doe_items("2026-12-04", edition = "regular")
  expect_match(f$urls(), "buscarDiario?dataPublicacao=04-12-2026&codigoDiarioOficial=MQ%3D%3D", fixed = TRUE)
  expect_equal(nrow(m), 3)
  expect_equal(m$data[1], as.Date("2026-12-04"))
  expect_false(is.na(m$titulo[1]))
  expect_true(is.na(m$titulo[2]))
  expect_true(is.na(m$codigo_categoria_pai[3]))
  expect_type(m$codigo, "integer")
})

test_that("datas aceitas e dia sem edicao", {
  local_sem_cache()
  f <- falso(list("buscarDiario?" = "[]"))
  httr2::local_mocked_responses(f$mock)
  for (d in list("04/12/2026", "04-12-2026", as.Date("2026-12-04"))) {
    expect_equal(nrow(doe_items(d, edition = "regular")), 0)
  }
  expect_length(unique(f$urls()), 1)
  expect_error(doe_items("ontem"), "date")
})

test_that("extra usa endpoint e formatos proprios", {
  local_sem_cache()
  f <- falso(list("buscarDiarioExtra?" = "[]"))
  httr2::local_mocked_responses(f$mock)
  doe_items("2026-12-04", edition = "extra")
  expect_length(f$urls(), 1)
  expect_match(f$urls(), "dataPublicacao=04%2F12%2F2026&codigoDiarioOficial=1", fixed = TRUE)
})

test_that("consultas simples", {
  local_sem_cache()
  f <- falso(list(
    "existeDiarioHome" = "true",
    "existeDiarioExtraHome" = "false",
    "dataUltimoJornalPublicado" = "\"04/12/2026\"",
    "/diarios" = amostra("diarios.json"),
    "consultarTodasCategoriasDiario" = amostra("categorias.json")
  ))
  httr2::local_mocked_responses(f$mock)
  expect_true(doe_edition_exists("2026-12-04"))
  expect_false(doe_edition_exists("2026-12-04", extra = TRUE))
  expect_equal(doe_last_edition(), as.Date("2026-12-04"))
  expect_true(all(c(1L, 81L) %in% doe_gazettes()$codigo))
  expect_named(doe_categories(), c("id", "nome", "id_pai", "nome_pai", "ativo"))
})

test_that("formato inesperado e bloqueio", {
  local_sem_cache()
  for (corpo in c("{\"erro\": 1}", "[{\"codigo\": 1}]", "<html>")) {
    httr2::local_mocked_responses(falso(list("buscarDiario?" = corpo))$mock)
    expect_error(doe_items("2026-12-04", edition = "regular"), class = "doepe_format")
  }
  f <- falso(list("buscarDiario?" = 403))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_items("2026-12-04", edition = "regular"), class = "doepe_blocked")
  expect_length(f$urls(), 1)
})

test_that("cache so para dias passados", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.interval = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  f <- falso(list("buscarDiario?" = amostra("materias.json")))
  httr2::local_mocked_responses(f$mock)
  expect_equal(nrow(doe_items("2023-03-15", edition = "regular")), 3)
  m <- doe_items("2023-03-15", edition = "regular")
  expect_equal(nrow(m), 3)
  expect_true(any(grepl("ç|ã|é", m$texto)))
  expect_length(f$urls(), 1)
  expect_true(file.exists(file.path(pasta, "1", "2023-03-15.json")))
  doe_items(Sys.Date(), edition = "regular")
  doe_items(Sys.Date(), edition = "regular")
  expect_length(f$urls(), 3)
})

test_that("urls de arquivo e download", {
  local_sem_cache()
  base <- "https://cepebr-prod.s3.sa-east-1.amazonaws.com/1/"
  expect_equal(doe_pdf_url("2026-12-04"), paste0(base, "arquivos/resumoDiario/2026-12-04/2026-12-04.pdf"))
  expect_match(doe_pdf_url("2026-12-04", extra = TRUE), "/2026-12-04/2026-12-04E.pdf", fixed = TRUE)
  expect_equal(doe_cover_url("2026-12-04"), paste0(base, "capas/2026-12-04.png"))
  httr2::local_mocked_responses(falso(list("resumoDiario" = charToRaw("%PDF-1.4")))$mock)
  arq <- doe_download_pdf("2026-12-04", withr::local_tempdir())
  expect_equal(basename(arq), "2026-12-04.pdf")
  expect_equal(readBin(arq, "raw", 8), charToRaw("%PDF-1.4"))
})

test_that("filtrar ignora acento e caixa", {
  local_sem_cache()
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  m <- doe_items("2026-12-04", edition = "regular")
  expect_equal(nrow(doe_filter(m, category = "publicacoes municipais")), 1)
  expect_equal(nrow(doe_filter(m, category = "FAZENDA")), 1)
  expect_equal(nrow(doe_filter(m, text = "termo que nao existe xyz")), 0)
  palavra <- toupper(strsplit(m$texto[2], "\\s+")[[1]][1])
  expect_true(m$codigo[2] %in% doe_filter(m, text = c("xyz-nada", palavra))$codigo)
})

test_that("todas junta as duas edicoes sem repetir", {
  local_sem_cache()
  normal <- jsonlite::fromJSON(amostra("materias.json"), simplifyVector = FALSE)
  repetida <- normal[[1]]; repetida$texto <- ""; repetida$file <- "JVBERi0="
  so_extra <- normal[[2]]; so_extra$codigo <- 999001L; so_extra$texto <- "DECRETO da extra"
  f <- falso(list(
    "buscarDiario?" = amostra("materias.json"),
    "buscarDiarioExtra?" = as.character(jsonlite::toJSON(list(repetida, so_extra), auto_unbox = TRUE))
  ))
  httr2::local_mocked_responses(f$mock)
  m <- doe_items("2026-12-04")
  expect_length(f$urls(), 2)
  expect_equal(m$codigo, c(vapply(normal, function(x) x$codigo, 1L), 999001L))
  expect_equal(m$extra, c(FALSE, FALSE, FALSE, TRUE))
  expect_true(nzchar(m$texto[1]))
  expect_error(doe_items("2026-12-04", edition = "other"))
})

test_that("limite 429 vira erro proprio", {
  local_sem_cache()
  f <- falso(list("buscarDiario?" = 429))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_items("2026-12-04", edition = "regular"), class = "doepe_rate_limit")
})

# As respostas simuladas do httr2 não passam pelo req_retry(); a política de
# repetição é conferida direto nas funções que o pacote entrega a ele.
test_that("politica de repeticao: 5xx e 429 dentro do teto", {
  withr::local_options(list(doepe.quiet = TRUE, doepe.retry_wait = 60, doepe.max_wait = 1800))
  r <- function(status, ...) {
    httr2::response(status_code = status, url = "https://x/public/buscarDiario?a=1", headers = list(...))
  }
  expect_false(is_transient(r(200)))
  expect_false(is_transient(r(403)))
  expect_false(is_transient(r(400)))
  expect_true(is_transient(r(503)))
  expect_true(is_transient(r(429)))
  expect_true(is_transient(r(429, "Retry-After" = "918")))
  expect_false(is_transient(r(429, "Retry-After" = "5000")))
  expect_equal(wait_after(r(429, "Retry-After" = "918")), 918)
  expect_equal(wait_after(r(429)), 60)
  expect_true(is.na(wait_after(r(503))))
  is_transient(r(429, "x-ratelimit-limit" = "50", "x-ratelimit-remaining" = "0"))
  cota <- doe_quota()
  expect_equal(cota$remaining[cota$endpoint == "buscarDiario"], 0L)
})

test_that("cache da edicao extra nao guarda o pdf embutido", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.interval = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  normal <- jsonlite::fromJSON(amostra("materias.json"), simplifyVector = FALSE)
  com_pdf <- normal[[1]]; com_pdf$file <- "JVBERi0="
  f <- falso(list("buscarDiarioExtra?" = as.character(jsonlite::toJSON(list(com_pdf), auto_unbox = TRUE))))
  httr2::local_mocked_responses(f$mock)
  a <- doe_items("2023-03-15", edition = "extra")
  b <- doe_items("2023-03-15", edition = "extra")
  expect_length(f$urls(), 1)
  expect_equal(a, b)
  expect_false(grepl("JVBERi0", paste(readLines(file.path(pasta, "1", "2023-03-15E.json"), warn = FALSE), collapse = "")))
})

test_that("devolve tibble, registra a cota e avisa quando esta no fim", {
  withr::local_options(list(doepe.interval = 0, doepe.cache = FALSE, doepe.quiet = FALSE))
  f <- falso(list("existeDiarioHome" = list(
    body = "true",
    headers = list("x-ratelimit-limit" = "100", "x-ratelimit-remaining" = "7")
  )))
  httr2::local_mocked_responses(f$mock)
  expect_message(doe_edition_exists("2026-12-04"), "7 requests left")
  cota <- doe_quota()
  cota <- cota[cota$endpoint == "existeDiarioHome", ]
  expect_equal(cota$remaining, 7L)
  expect_equal(cota$limit, 100L)
  expect_no_message(doe_edition_exists("2026-12-04"))
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  expect_s3_class(doe_items("2026-12-04", edition = "regular"), "tbl_df")
})

test_that("periodo junta os dias", {
  local_sem_cache()
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  m <- doe_items_range("2026-12-03", "2026-12-04", edition = "regular")
  expect_equal(nrow(m), 6)
  expect_s3_class(m, "tbl_df")
})

test_that("limpeza do cache", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.interval = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  doe_items("2023-03-15", edition = "regular")
  doe_items("2024-03-15", edition = "regular")
  expect_equal(doe_cache_dir(), pasta)
  expect_equal(doe_cache_clear(before = "2024-01-01"), 1L)
  expect_true(file.exists(file.path(pasta, "1", "2024-03-15.json")))
  expect_equal(doe_cache_clear(), 1L)
  withr::local_options(list(doepe.cache = FALSE))
  expect_null(doe_cache_dir())
  expect_equal(doe_cache_clear(), 0L)
})

test_that("apelidos em portugues chamam as funcoes em ingles", {
  local_sem_cache()
  f <- falso(list(
    "buscarDiario?" = amostra("materias.json"),
    "buscarDiarioExtra?" = "[]",
    "existeDiarioHome" = "true",
    "dataUltimoJornalPublicado" = "\"04/12/2026\"",
    "/diarios" = amostra("diarios.json"),
    "consultarTodasCategoriasDiario" = amostra("categorias.json")
  ))
  httr2::local_mocked_responses(f$mock)
  expect_equal(doe_materias("2026-12-04"), doe_items("2026-12-04"))
  expect_equal(doe_materias("2026-12-04", edicao = "normal"), doe_items("2026-12-04", edition = "regular"))
  expect_error(doe_materias("2026-12-04", edicao = "regular"))
  expect_equal(nrow(doe_materias_periodo("2026-12-03", "2026-12-04", edicao = "normal")), 6)
  m <- doe_materias("2026-12-04", edicao = "normal")
  expect_equal(doe_filtrar(m, categoria = "fazenda"), doe_filter(m, category = "fazenda"))
  expect_true(doe_existe_edicao("2026-12-04"))
  expect_equal(doe_ultima_edicao(), as.Date("2026-12-04"))
  expect_equal(doe_categorias(), doe_categories())
  expect_equal(doe_diarios(), doe_gazettes())
  expect_equal(doe_url_pdf("2026-12-04", extra = TRUE), doe_pdf_url("2026-12-04", extra = TRUE))
  expect_equal(doe_url_capa("2026-12-04"), doe_cover_url("2026-12-04"))
  expect_equal(doe_cota(), doe_quota())
  expect_equal(doe_limpar_cache(), 0L)
})

test_that("busca experimental monta o corpo, manda o Referer e converte", {
  local_sem_cache()
  pedidos <- list()
  httr2::local_mocked_responses(function(req) {
    pedidos[[length(pedidos) + 1]] <<- req
    httr2::response(
      status_code = 200,
      headers = list("Content-Type" = "application/json"),
      body = charToRaw(enc2utf8(amostra("busca.json")))
    )
  })
  r <- doe_search("condepe", "2026-11-01", "30/11/2026")
  req <- pedidos[[1]]
  expect_equal(req$url, "https://diariooficial.cepe.com.br/diariooficial/public/search")
  expect_equal(req$body$data, list(
    first = 0L, maxResults = 100L, palavras = "condepe",
    dataInicial = "01/11/2026", dataFinal = "30/11/2026",
    intervaloAno = "01/11/2026-30/11/2026", codigoDiario = "1"
  ))
  expect_equal(req$headers[["Referer"]], "https://diariooficial.cepe.com.br/diariooficialweb/")
  expect_equal(r$codigo, c(391370L, 390009L, 387656L))
  expect_equal(r$data[1], as.Date("2026-11-28"))
  expect_equal(r$categoria[1], "Governo do Estado")
  expect_match(r$texto[1], "CONDEPE", fixed = TRUE)
  expect_false(any(grepl("<span", r$texto, fixed = TRUE)))
  expect_equal(r$termos[[1]], "CONDEPE")
  expect_named(r, c("codigo", "data", "categoria", "texto", "resumo", "termos"))
})

test_that("busca pagina ate o total e respeita o limite", {
  local_sem_cache()
  itens <- jsonlite::fromJSON(amostra("busca.json"), simplifyVector = FALSE)$list
  corpos <- list()
  httr2::local_mocked_responses(function(req) {
    q <- req$body$data
    corpos[[length(corpos) + 1]] <<- q
    idx <- seq_len(min(q$maxResults, 2)) + q$first
    parte <- itens[idx[idx <= length(itens)]]
    httr2::response(
      status_code = 200,
      headers = list("Content-Type" = "application/json"),
      body = charToRaw(enc2utf8(as.character(jsonlite::toJSON(
        list(list = parte, rowCount = length(itens)), auto_unbox = TRUE
      ))))
    )
  })
  expect_equal(nrow(doe_search("condepe", "2026-11-01", "2026-11-30")), 3)
  expect_equal(vapply(corpos, function(q) q$first, 0), c(0, 2))
  corpos <- list()
  r <- doe_buscar("condepe", "2026-11-01", "2026-11-30", categoria = 7, limite = 1)
  expect_equal(nrow(r), 1)
  expect_length(corpos, 1)
  expect_equal(corpos[[1]]$maxResults, 1)
  expect_equal(corpos[[1]]$codigoCategoria, 7)
})

test_that("busca recusa entradas ruins, formato inesperado e bloqueio", {
  local_sem_cache()
  f <- falso(list("public/search" = "[]"))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_search("", "2026-11-01", "2026-11-30"), class = "doepe_search")
  expect_error(doe_search("x", "2026-11-30", "2026-11-01"), class = "doepe_search")
  expect_error(doe_search("x", "2026-11-01", "2026-11-30", limit = 0), class = "doepe_search")
  expect_length(f$urls(), 0)
  expect_error(doe_search("x", "2026-11-01", "2026-11-30"), class = "doepe_format")
  f <- falso(list("public/search" = 403))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_search("x", "2026-11-01", "2026-11-30"), class = "doepe_blocked")
})
