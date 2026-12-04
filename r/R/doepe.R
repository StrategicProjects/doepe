# Cliente da API pública do Diário Oficial do Estado de Pernambuco.
# Endereços e formatos de parâmetro ficam em inst/api.json (cópia de
# spec/api.json, a fonte única compartilhada com o pacote Python).

.estado <- new.env(parent = emptyenv())
.estado$cota <- list()

doe_spec <- function() {
  if (is.null(.estado$spec)) {
    arq <- system.file("api.json", package = "doepe", mustWork = TRUE)
    .estado$spec <- jsonlite::fromJSON(arq, simplifyVector = FALSE)
  }
  .estado$spec
}

parar <- function(classe, msg) {
  cli::cli_abort("{msg}", class = c(classe, "doepe_erro"), call = NULL)
}

# Mensagens ao usuário passam pelo cli; options(doepe.quiet = TRUE) as silencia.
informar <- function(msg, tipo = c("info", "aviso")) {
  if (isTRUE(getOption("doepe.quiet", FALSE))) return(invisible())
  tipo <- match.arg(tipo)
  if (tipo == "aviso") cli::cli_alert_warning("{msg}") else cli::cli_alert_info("{msg}")
}

# Guarda a cota informada pelo site (cabeçalhos x-ratelimit-*) e avisa quando está no fim.
registrar_cota <- function(resp, url) {
  num <- function(nome) {
    v <- suppressWarnings(as.integer(httr2::resp_header(resp, nome)))
    if (length(v) == 1 && !is.na(v)) v else NA_integer_
  }
  limite <- num("x-ratelimit-limit")
  restante <- num("x-ratelimit-remaining")
  if (is.na(limite) && is.na(restante)) return(invisible())
  chave <- basename(sub("\\?.*$", "", url))
  anterior <- .estado$cota[[chave]]$restante
  .estado$cota[[chave]] <- list(limite = limite, restante = restante, em = Sys.time())
  if (!is.na(restante) && restante > 0 && restante <= 10 &&
      (is.null(anterior) || is.na(anterior) || anterior > 10)) {
    informar(paste0("restam ", restante, " requisi\u00e7\u00f5es na cota do site para ", chave), "aviso")
  }
  invisible()
}

como_data <- function(x) {
  if (inherits(x, "POSIXt")) return(as.Date(x))
  if (inherits(x, "Date")) return(x)
  x <- as.character(x)
  for (f in c("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y")) {
    d <- as.Date(x, format = f)
    # as.Date aceita "04-12-2026" como ano 4; exige ano plausível
    if (!is.na(d) && as.integer(format(d, "%Y")) >= 1900) return(d)
  }
  parar("doepe_data", paste0("data n\u00e3o reconhecida: ", x, " (use AAAA-MM-DD ou DD/MM/AAAA)"))
}

codificar <- function(tipo, data, diario) {
  switch(tipo,
    data_tracos = format(data, "%d-%m-%Y"),
    data_barras = format(data, "%d/%m/%Y"),
    diario_base64 = jsonlite::base64_enc(charToRaw(as.character(diario))),
    diario_numero = as.character(diario),
    parar("doepe_formato", paste("tipo de par\u00e2metro desconhecido no api.json:", tipo))
  )
}

user_agent <- function() {
  getOption("doepe.user_agent", "doepe-r/0.1.0 (cliente nao oficial; pesquisa)")
}

# Resposta que vale repetir: 5xx, ou 429 cuja espera pedida cabe no teto de
# options(doepe.espera_maxima), 1800 s. Também registra a cota de cada tentativa.
eh_transitorio <- function(resp) {
  registrar_cota(resp, httr2::resp_url(resp))
  status <- httr2::resp_status(resp)
  if (status == 429) {
    return(espera_429(resp) <= getOption("doepe.espera_maxima", 1800))
  }
  status >= 500
}

# Espera pedida pelo site no 429 (Retry-After) ou options(doepe.espera_limite), 60 s.
espera_429 <- function(resp) {
  espera <- suppressWarnings(as.numeric(httr2::resp_header(resp, "Retry-After")))
  if (length(espera) != 1 || is.na(espera)) getOption("doepe.espera_limite", 60) else espera
}

# Tempo até a próxima tentativa: no 429, o que o site pede; nos 5xx, NA (usa o backoff).
espera_apos <- function(resp) {
  if (httr2::resp_status(resp) != 429) return(NA)
  espera <- espera_429(resp)
  if (espera >= 5) {
    informar(paste0("cota de requisi\u00e7\u00f5es do site esgotada; aguardando ", round(espera), " s"), "aviso")
  }
  espera
}

# Faz a requisição com httr2: req_throttle() dá o ritmo (options(doepe.intervalo), 2 s)
# e req_retry() repete 5xx e 429 até 3 vezes. 403 não é repetido.
requisitar <- function(url, params = list()) {
  req <- httr2::request(url)
  if (length(params)) req <- httr2::req_url_query(req, !!!params)
  req <- httr2::req_user_agent(req, user_agent())
  req <- httr2::req_timeout(req, 60)
  req <- httr2::req_error(req, is_error = function(resp) FALSE)
  intervalo <- getOption("doepe.intervalo", 2)
  if (intervalo > 0) req <- httr2::req_throttle(req, capacity = 1, fill_time_s = intervalo)
  req <- httr2::req_retry(
    req,
    max_tries = 3,
    is_transient = eh_transitorio,
    after = espera_apos,
    backoff = function(tentativa) 2^tentativa
  )
  # O httr2 anuncia cada espera (ritmo e repetição); doepe.quiet silencia isso também.
  resp <- if (isTRUE(getOption("doepe.quiet", FALSE))) {
    suppressMessages(httr2::req_perform(req))
  } else {
    httr2::req_perform(req)
  }
  status <- httr2::resp_status(resp)
  registrar_cota(resp, url)
  if (status == 429) {
    parar("doepe_limite", paste0(
      "o site respondeu 429 (cota de requisi\u00e7\u00f5es esgotada) em ", url,
      ". Espere antes de tentar de novo."
    ))
  }
  if (status == 403) {
    parar("doepe_bloqueado", paste0(
      "o site recusou a requisi\u00e7\u00e3o (403) em ", url,
      ". N\u00e3o insista: reduza o ritmo ou pare."
    ))
  }
  if (status >= 400) parar("doepe_http", paste0("HTTP ", status, " em ", url))
  resp
}

consultar <- function(nome, data = NULL, diario = 1) {
  spec <- doe_spec()
  ep <- spec$endpoints[[nome]]
  params <- lapply(ep$params, codificar, data = data, diario = diario)
  resp <- requisitar(paste0(spec$base_api, ep$caminho), params)
  texto <- httr2::resp_body_string(resp, encoding = "UTF-8")
  validar(nome, ep, texto)
}

validar <- function(nome, ep, texto) {
  dado <- tryCatch(
    jsonlite::fromJSON(texto, simplifyVector = FALSE),
    error = function(e) parar("doepe_formato", paste0(nome, ": resposta n\u00e3o \u00e9 JSON"))
  )
  if (ep$resposta == "lista") {
    if (!is.list(dado) || !is.null(names(dado))) {
      parar("doepe_formato", paste0(nome, ": esperava lista"))
    }
    for (item in dado) {
      falta <- setdiff(unlist(ep$campos), names(item))
      if (length(falta)) {
        parar("doepe_formato", paste0(nome, ": item sem os campos ", toString(falta)))
      }
    }
  } else if (ep$resposta == "logico") {
    if (!is.logical(dado) || length(dado) != 1) {
      parar("doepe_formato", paste0(nome, ": esperava true/false"))
    }
  } else if (ep$resposta == "data_barras") {
    d <- if (is.character(dado)) as.Date(dado, format = "%d/%m/%Y") else NA
    if (is.na(d)) parar("doepe_formato", paste0(nome, ": esperava data"))
    dado <- d
  }
  dado
}

campo <- function(lista, nome, vazio) {
  vapply(lista, function(m) {
    v <- m[[nome]]
    if (is.null(v) || identical(v, "")) vazio else methods::as(v, class(vazio))
  }, vazio)
}

tabela_materias <- function(bruto, extra = FALSE) {
  tibble::tibble(
    codigo = campo(bruto, "codigo", NA_integer_),
    data = as.Date(campo(bruto, "dataPublicacao", NA_character_)),
    diario = campo(bruto, "codigoDiario", NA_integer_),
    categoria = campo(bruto, "nomeCategoria", NA_character_),
    codigo_categoria = campo(bruto, "codigoCategoria", NA_integer_),
    codigo_categoria_pai = campo(bruto, "codigoCategoriaPai", NA_integer_),
    titulo = campo(bruto, "titulo", NA_character_),
    subtitulo = campo(bruto, "subtitulo", NA_character_),
    texto = campo(bruto, "texto", NA_character_),
    resumo = campo(bruto, "resumo", NA_character_),
    extra = rep(extra, length(bruto))
  )
}

dir_cache <- function() {
  op <- getOption("doepe.cache")
  if (isFALSE(op)) return(NULL)
  if (is.character(op)) op else tools::R_user_dir("doepe", "cache")
}

#' Pasta e limpeza do cache
#'
#' Edições de dias anteriores a hoje são guardadas em disco para não gastar a
#' cota do site duas vezes. `doe_cache_dir()` diz onde; `doe_cache_limpar()`
#' apaga os arquivos guardados.
#'
#' A pasta padrão é a de cache do usuário para o pacote
#' (`tools::R_user_dir("doepe", "cache")`). `options(doepe.cache = "caminho")`
#' troca a pasta e `options(doepe.cache = FALSE)` desliga o cache.
#'
#' @param antes_de Se informada, apaga só as edições anteriores a essa data.
#' @return `doe_cache_dir()` devolve o caminho da pasta (ou `NULL` com o cache
#'   desligado). `doe_cache_limpar()` devolve, de forma invisível, o número de
#'   arquivos apagados.
#' @examples
#' doe_cache_dir()
#' @examplesIf interactive()
#' doe_cache_limpar(antes_de = "2026-01-01")
#' @export
doe_cache_dir <- function() {
  dir_cache()
}

#' @rdname doe_cache_dir
#' @export
doe_cache_limpar <- function(antes_de = NULL) {
  pasta <- dir_cache()
  if (is.null(pasta) || !dir.exists(pasta)) return(invisible(0L))
  arquivos <- list.files(pasta, pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}E?[.]json$",
                         recursive = TRUE, full.names = TRUE)
  if (!is.null(antes_de)) {
    dias <- as.Date(substr(basename(arquivos), 1, 10))
    arquivos <- arquivos[dias < como_data(antes_de)]
  }
  apagados <- sum(file.remove(arquivos))
  informar(paste0(apagados, " arquivo(s) apagado(s) do cache"))
  invisible(apagados)
}

#' Matérias publicadas num dia
#'
#' Devolve as matérias publicadas na data, em texto. Dia sem edição devolve
#' uma tabela com zero linhas.
#'
#' Edições de dias anteriores a hoje ficam em cache no disco
#' (`options(doepe.cache = FALSE)` desliga; um caminho troca a pasta).
#' Avisos e barras de progresso usam o pacote cli;
#' `options(doepe.quiet = TRUE)` os silencia.
#' O ritmo padrão é de uma requisição a cada 2 segundos
#' (`options(doepe.intervalo = )`). O site permite 50 requisições de matérias
#' por janela (veja [doe_cota()]) e, esgotadas, responde 429 mandando esperar
#' (vimos 15 minutos); o pacote
#' espera e continua, até o teto de `options(doepe.espera_maxima = 1800)`.
#'
#' @param data Data da edição: `Date` ou texto `"AAAA-MM-DD"` / `"DD/MM/AAAA"`.
#' @param diario Código do diário (1 = Diário Oficial do Estado). Veja [doe_diarios()].
#' @param edicao `"todas"` (padrão) traz a edição normal e a extra, se houver;
#'   `"normal"` ou `"extra"` trazem só uma. `"todas"` custa duas requisições
#'   por dia ainda não guardado em cache.
#' @return Um `tibble` com `codigo`, `data`, `diario`, `categoria`,
#'   `codigo_categoria`, `codigo_categoria_pai`, `titulo`, `subtitulo`,
#'   `texto`, `resumo` e `extra` (de qual consulta a matéria veio).
#' @examplesIf interactive()
#' m <- doe_materias("2026-12-04")
#' doe_filtrar(m, texto = "condepe")
#' @export
doe_materias <- function(data, diario = 1, edicao = c("todas", "normal", "extra")) {
  edicao <- match.arg(edicao)
  dia <- como_data(data)
  partes <- list()
  if (edicao != "extra") partes$normal <- uma_edicao(dia, diario, extra = FALSE)
  if (edicao != "normal") {
    e <- uma_edicao(dia, diario, extra = TRUE)
    # A consulta normal pode trazer matérias da extra (com texto); a consulta
    # extra as repete sem texto. Fica a primeira de cada código.
    if (!is.null(partes$normal)) e <- e[!e$codigo %in% partes$normal$codigo, , drop = FALSE]
    partes$extra <- e
  }
  do.call(rbind, unname(partes))
}

uma_edicao <- function(dia, diario, extra) {
  nome <- if (extra) "materias_extra" else "materias"
  spec <- doe_spec()
  ep <- spec$endpoints[[nome]]
  arquivo <- NULL
  pasta <- dir_cache()
  if (!is.null(pasta) && dia < Sys.Date()) {
    arquivo <- file.path(pasta, diario, paste0(format(dia), if (extra) "E", ".json"))
    if (file.exists(arquivo)) {
      texto <- paste(readLines(arquivo, encoding = "UTF-8", warn = FALSE), collapse = "\n")
      return(tabela_materias(validar(nome, ep, texto), extra))
    }
  }
  params <- lapply(ep$params, codificar, data = dia, diario = diario)
  resp <- requisitar(paste0(spec$base_api, ep$caminho), params)
  bruto <- validar(nome, ep, httr2::resp_body_string(resp, encoding = "UTF-8"))
  # a consulta extra traz o PDF embutido no campo "file"; não vai para o cache
  bruto <- lapply(bruto, function(m) m[names(m) != "file"])
  if (!is.null(arquivo)) {
    dir.create(dirname(arquivo), recursive = TRUE, showWarnings = FALSE)
    tmp <- paste0(arquivo, ".tmp")
    writeLines(enc2utf8(as.character(jsonlite::toJSON(bruto, auto_unbox = TRUE))), tmp, useBytes = TRUE)
    file.rename(tmp, arquivo)
  }
  tabela_materias(bruto, extra)
}

#' Matérias de um período
#'
#' Consulta as edições de todos os dias entre duas datas (inclusive).
#'
#' @param inicio,fim Datas, como em [doe_materias()].
#' @inheritParams doe_materias
#' @return Um `tibble` como o de [doe_materias()].
#' @examplesIf interactive()
#' doe_materias_periodo("2026-12-01", "2026-12-04", edicao = "normal")
#' @export
doe_materias_periodo <- function(inicio, fim, diario = 1, edicao = c("todas", "normal", "extra")) {
  edicao <- match.arg(edicao)
  dias <- seq(como_data(inicio), como_data(fim), by = "day")
  partes <- vector("list", length(dias))
  quieto <- isTRUE(getOption("doepe.quiet", FALSE))
  if (!quieto) cli::cli_progress_bar("Baixando edi\u00e7\u00f5es", total = length(dias))
  for (i in seq_along(dias)) {
    partes[[i]] <- doe_materias(dias[i], diario, edicao)
    if (!quieto) cli::cli_progress_update()
  }
  if (!quieto) cli::cli_progress_done()
  do.call(rbind, partes)
}

#' Categorias (órgãos) de um diário
#'
#' @inheritParams doe_materias
#' @return Um `tibble` com `id`, `nome`, `id_pai`, `nome_pai` e `ativo`.
#' @examplesIf interactive()
#' doe_categorias()
#' @export
doe_categorias <- function(diario = 1) {
  bruto <- consultar("categorias", diario = diario)
  tibble::tibble(
    id = campo(bruto, "id", NA_integer_),
    nome = campo(bruto, "nome", NA_character_),
    id_pai = campo(bruto, "idPai", NA_integer_),
    nome_pai = campo(bruto, "nomePai", NA_character_),
    ativo = campo(bruto, "ativo", NA)
  )
}

#' Cota de requisições informada pelo site
#'
#' O site permite um número limitado de requisições por janela, com uma cota
#' separada para cada endereço (vimos 50 para as matérias e 100 para as
#' demais consultas), e informa o saldo nos cabeçalhos da resposta. Esta
#' função devolve o último saldo visto nesta sessão, sem fazer requisição.
#'
#' @return Um `tibble` com `endereco`, `limite`, `restante` e `em` (quando foi
#'   visto); zero linhas se o site ainda não informou.
#' @examples
#' doe_cota()
#' @export
doe_cota <- function() {
  cota <- .estado$cota
  tibble::tibble(
    endereco = as.character(names(cota)),
    limite = vapply(cota, function(x) x$limite, integer(1), USE.NAMES = FALSE),
    restante = vapply(cota, function(x) x$restante, integer(1), USE.NAMES = FALSE),
    em = as.POSIXct(vapply(cota, function(x) as.numeric(x$em), numeric(1), USE.NAMES = FALSE))
  )
}

#' Há edição na data?
#'
#' @inheritParams doe_materias
#' @param extra Se `TRUE`, pergunta pela edição extra.
#' @return `TRUE` ou `FALSE`.
#' @examplesIf interactive()
#' doe_existe_edicao("2026-12-04")
#' doe_existe_edicao("2026-11-15", extra = TRUE)
#' @export
doe_existe_edicao <- function(data, diario = 1, extra = FALSE) {
  consultar(if (extra) "existe_extra" else "existe_edicao", como_data(data), diario)
}

#' Data da última edição publicada
#'
#' @inheritParams doe_materias
#' @return Um `Date`.
#' @examplesIf interactive()
#' doe_ultima_edicao()
#' @export
doe_ultima_edicao <- function(diario = 1) {
  consultar("ultima_edicao", diario = diario)
}

#' Diários hospedados no sistema
#'
#' @return Um `tibble` com `codigo` e `nome`.
#' @examplesIf interactive()
#' doe_diarios()
#' @export
doe_diarios <- function() {
  bruto <- consultar("diarios")
  tibble::tibble(
    codigo = campo(bruto, "codigo", NA_integer_),
    nome = campo(bruto, "nomeFantasia", NA_character_)
  )
}

url_arquivo <- function(tipo, data, diario, extra) {
  spec <- doe_spec()
  caminho <- spec$arquivos[[tipo]]
  caminho <- gsub("{diario}", diario, caminho, fixed = TRUE)
  caminho <- gsub("{data_iso}", format(como_data(data)), caminho, fixed = TRUE)
  caminho <- gsub("{sufixo_extra}", if (extra) spec$sufixo_extra else "", caminho, fixed = TRUE)
  paste0(spec$base_arquivos, "/", caminho)
}

#' Endereço do PDF e da capa de uma edição
#'
#' @inheritParams doe_materias
#' @param extra Se `TRUE`, endereço da edição extra.
#' @return Um endereço (texto).
#' @examples
#' doe_url_pdf("2026-12-04")
#' doe_url_capa("2026-12-04")
#' @export
doe_url_pdf <- function(data, diario = 1, extra = FALSE) {
  url_arquivo("pdf", data, diario, extra)
}

#' @rdname doe_url_pdf
#' @export
doe_url_capa <- function(data, diario = 1, extra = FALSE) {
  url_arquivo("capa", data, diario, extra)
}

#' Baixa o PDF da edição completa
#'
#' @inheritParams doe_materias
#' @inheritParams doe_url_pdf
#' @param destino Pasta ou nome do arquivo onde gravar o PDF.
#' @return O caminho do arquivo gravado, de forma invisível.
#' @examplesIf interactive()
#' doe_baixar_pdf("2026-12-04", tempdir())
#' @export
doe_baixar_pdf <- function(data, destino, diario = 1, extra = FALSE) {
  url <- doe_url_pdf(data, diario, extra)
  if (dir.exists(destino)) destino <- file.path(destino, basename(url))
  resp <- requisitar(url)
  writeBin(httr2::resp_body_raw(resp), destino)
  invisible(destino)
}

normalizar <- function(x) {
  x[is.na(x)] <- ""
  tolower(chartr(
    "\u00e1\u00e0\u00e2\u00e3\u00e4\u00e9\u00e8\u00ea\u00eb\u00ed\u00ec\u00ee\u00ef\u00f3\u00f2\u00f4\u00f5\u00f6\u00fa\u00f9\u00fb\u00fc\u00e7\u00c1\u00c0\u00c2\u00c3\u00c4\u00c9\u00c8\u00ca\u00cb\u00cd\u00cc\u00ce\u00cf\u00d3\u00d2\u00d4\u00d5\u00d6\u00da\u00d9\u00db\u00dc\u00c7",
    "aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC",
    enc2utf8(x)
  ))
}

#' Filtra matérias por termo e por categoria
#'
#' A comparação ignora maiúsculas e acentos. Com vários termos, basta um casar.
#'
#' @param materias Tabela devolvida por [doe_materias()].
#' @param texto Um ou mais termos procurados no título e no texto.
#' @param categoria Trecho do nome da categoria (por exemplo `"fazenda"`).
#' @return As linhas de `materias` que casam.
#' @examples
#' m <- data.frame(
#'   titulo = c("Portaria", NA),
#'   texto = c("Designar servidor da Agência CONDEPE/FIDEM", "Aviso de licitação"),
#'   categoria = c("Secretarias de Estado > Planejamento", "Licitações e Contratos > UPE")
#' )
#' doe_filtrar(m, texto = "condepe")
#' doe_filtrar(m, categoria = "licitacoes")
#' @export
doe_filtrar <- function(materias, texto = NULL, categoria = NULL) {
  fica <- rep(TRUE, nrow(materias))
  if (!is.null(categoria)) {
    fica <- fica & grepl(normalizar(categoria), normalizar(materias$categoria), fixed = TRUE)
  }
  if (length(texto)) {
    corpo <- paste(normalizar(materias$titulo), normalizar(materias$texto), sep = "\n")
    achou <- Reduce(`|`, lapply(normalizar(texto), grepl, x = corpo, fixed = TRUE))
    fica <- fica & achou
  }
  materias[fica, , drop = FALSE]
}
