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
  withr::local_options(list(doepe.intervalo = 0, doepe.cache = FALSE, doepe.quiet = TRUE), .local_envir = env)
}

test_that("materias monta a url e converte", {
  local_sem_cache()
  f <- falso(list("buscarDiario?" = amostra("materias.json")))
  httr2::local_mocked_responses(f$mock)
  m <- doe_materias("2026-12-04", edicao = "normal")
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
    expect_equal(nrow(doe_materias(d, edicao = "normal")), 0)
  }
  expect_length(unique(f$urls()), 1)
  expect_error(doe_materias("ontem"), "data")
})

test_that("extra usa endpoint e formatos proprios", {
  local_sem_cache()
  f <- falso(list("buscarDiarioExtra?" = "[]"))
  httr2::local_mocked_responses(f$mock)
  doe_materias("2026-12-04", edicao = "extra")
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
  expect_true(doe_existe_edicao("2026-12-04"))
  expect_false(doe_existe_edicao("2026-12-04", extra = TRUE))
  expect_equal(doe_ultima_edicao(), as.Date("2026-12-04"))
  expect_true(all(c(1L, 81L) %in% doe_diarios()$codigo))
  expect_named(doe_categorias(), c("id", "nome", "id_pai", "nome_pai", "ativo"))
})

test_that("formato inesperado e bloqueio", {
  local_sem_cache()
  for (corpo in c("{\"erro\": 1}", "[{\"codigo\": 1}]", "<html>")) {
    httr2::local_mocked_responses(falso(list("buscarDiario?" = corpo))$mock)
    expect_error(doe_materias("2026-12-04", edicao = "normal"), class = "doepe_formato")
  }
  f <- falso(list("buscarDiario?" = 403))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_materias("2026-12-04", edicao = "normal"), class = "doepe_bloqueado")
  expect_length(f$urls(), 1)
})

test_that("cache so para dias passados", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.intervalo = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  f <- falso(list("buscarDiario?" = amostra("materias.json")))
  httr2::local_mocked_responses(f$mock)
  expect_equal(nrow(doe_materias("2023-03-15", edicao = "normal")), 3)
  m <- doe_materias("2023-03-15", edicao = "normal")
  expect_equal(nrow(m), 3)
  expect_true(any(grepl("ç|ã|é", m$texto)))
  expect_length(f$urls(), 1)
  expect_true(file.exists(file.path(pasta, "1", "2023-03-15.json")))
  doe_materias(Sys.Date(), edicao = "normal")
  doe_materias(Sys.Date(), edicao = "normal")
  expect_length(f$urls(), 3)
})

test_that("urls de arquivo e download", {
  local_sem_cache()
  base <- "https://cepebr-prod.s3.sa-east-1.amazonaws.com/1/"
  expect_equal(doe_url_pdf("2026-12-04"), paste0(base, "arquivos/resumoDiario/2026-12-04/2026-12-04.pdf"))
  expect_match(doe_url_pdf("2026-12-04", extra = TRUE), "/2026-12-04/2026-12-04E.pdf", fixed = TRUE)
  expect_equal(doe_url_capa("2026-12-04"), paste0(base, "capas/2026-12-04.png"))
  httr2::local_mocked_responses(falso(list("resumoDiario" = charToRaw("%PDF-1.4")))$mock)
  arq <- doe_baixar_pdf("2026-12-04", withr::local_tempdir())
  expect_equal(basename(arq), "2026-12-04.pdf")
  expect_equal(readBin(arq, "raw", 8), charToRaw("%PDF-1.4"))
})

test_that("filtrar ignora acento e caixa", {
  local_sem_cache()
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  m <- doe_materias("2026-12-04", edicao = "normal")
  expect_equal(nrow(doe_filtrar(m, categoria = "publicacoes municipais")), 1)
  expect_equal(nrow(doe_filtrar(m, categoria = "FAZENDA")), 1)
  expect_equal(nrow(doe_filtrar(m, texto = "termo que nao existe xyz")), 0)
  palavra <- toupper(strsplit(m$texto[2], "\\s+")[[1]][1])
  expect_true(m$codigo[2] %in% doe_filtrar(m, texto = c("xyz-nada", palavra))$codigo)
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
  m <- doe_materias("2026-12-04")
  expect_length(f$urls(), 2)
  expect_equal(m$codigo, c(vapply(normal, function(x) x$codigo, 1L), 999001L))
  expect_equal(m$extra, c(FALSE, FALSE, FALSE, TRUE))
  expect_true(nzchar(m$texto[1]))
  expect_error(doe_materias("2026-12-04", edicao = "outra"))
})

test_that("limite 429 vira erro proprio", {
  local_sem_cache()
  f <- falso(list("buscarDiario?" = 429))
  httr2::local_mocked_responses(f$mock)
  expect_error(doe_materias("2026-12-04", edicao = "normal"), class = "doepe_limite")
})

# As respostas simuladas do httr2 não passam pelo req_retry(); a política de
# repetição é conferida direto nas funções que o pacote entrega a ele.
test_that("politica de repeticao: 5xx e 429 dentro do teto", {
  withr::local_options(list(doepe.quiet = TRUE, doepe.espera_limite = 60, doepe.espera_maxima = 1800))
  r <- function(status, ...) {
    httr2::response(status_code = status, url = "https://x/public/buscarDiario?a=1", headers = list(...))
  }
  expect_false(eh_transitorio(r(200)))
  expect_false(eh_transitorio(r(403)))
  expect_false(eh_transitorio(r(400)))
  expect_true(eh_transitorio(r(503)))
  expect_true(eh_transitorio(r(429)))
  expect_true(eh_transitorio(r(429, "Retry-After" = "918")))
  expect_false(eh_transitorio(r(429, "Retry-After" = "5000")))
  expect_equal(espera_apos(r(429, "Retry-After" = "918")), 918)
  expect_equal(espera_apos(r(429)), 60)
  expect_true(is.na(espera_apos(r(503))))
  eh_transitorio(r(429, "x-ratelimit-limit" = "50", "x-ratelimit-remaining" = "0"))
  cota <- doe_cota()
  expect_equal(cota$restante[cota$endereco == "buscarDiario"], 0L)
})

test_that("cache da edicao extra nao guarda o pdf embutido", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.intervalo = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  normal <- jsonlite::fromJSON(amostra("materias.json"), simplifyVector = FALSE)
  com_pdf <- normal[[1]]; com_pdf$file <- "JVBERi0="
  f <- falso(list("buscarDiarioExtra?" = as.character(jsonlite::toJSON(list(com_pdf), auto_unbox = TRUE))))
  httr2::local_mocked_responses(f$mock)
  a <- doe_materias("2023-03-15", edicao = "extra")
  b <- doe_materias("2023-03-15", edicao = "extra")
  expect_length(f$urls(), 1)
  expect_equal(a, b)
  expect_false(grepl("JVBERi0", paste(readLines(file.path(pasta, "1", "2023-03-15E.json"), warn = FALSE), collapse = "")))
})

test_that("devolve tibble, registra a cota e avisa quando esta no fim", {
  withr::local_options(list(doepe.intervalo = 0, doepe.cache = FALSE, doepe.quiet = FALSE))
  f <- falso(list("existeDiarioHome" = list(
    body = "true",
    headers = list("x-ratelimit-limit" = "100", "x-ratelimit-remaining" = "7")
  )))
  httr2::local_mocked_responses(f$mock)
  expect_message(doe_existe_edicao("2026-12-04"), "restam 7")
  cota <- doe_cota()
  cota <- cota[cota$endereco == "existeDiarioHome", ]
  expect_equal(cota$restante, 7L)
  expect_equal(cota$limite, 100L)
  expect_no_message(doe_existe_edicao("2026-12-04"))
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  expect_s3_class(doe_materias("2026-12-04", edicao = "normal"), "tbl_df")
})

test_that("periodo junta os dias", {
  local_sem_cache()
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  m <- doe_materias_periodo("2026-12-03", "2026-12-04", edicao = "normal")
  expect_equal(nrow(m), 6)
  expect_s3_class(m, "tbl_df")
})

test_that("limpeza do cache", {
  pasta <- withr::local_tempdir()
  withr::local_options(list(doepe.intervalo = 0, doepe.cache = pasta, doepe.quiet = TRUE))
  httr2::local_mocked_responses(falso(list("buscarDiario?" = amostra("materias.json")))$mock)
  doe_materias("2023-03-15", edicao = "normal")
  doe_materias("2024-03-15", edicao = "normal")
  expect_equal(doe_cache_dir(), pasta)
  expect_equal(doe_cache_limpar(antes_de = "2024-01-01"), 1L)
  expect_true(file.exists(file.path(pasta, "1", "2024-03-15.json")))
  expect_equal(doe_cache_limpar(), 1L)
  withr::local_options(list(doepe.cache = FALSE))
  expect_null(doe_cache_dir())
  expect_equal(doe_cache_limpar(), 0L)
})
