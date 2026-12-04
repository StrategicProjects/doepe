"""Cliente da API pública do Diário Oficial do Estado de Pernambuco.

Os dados são da Companhia Editora de Pernambuco (CEPE, https://www.cepe.com.br/),
responsável pelo diário. Este pacote não é oficial nem tem vínculo com a CEPE; a
publicação original é a fonte válida.

A API é interna do site da CEPE: não tem contrato nem garantia. Os endereços e
formatos de parâmetro ficam em ``api.json`` (cópia de ``spec/api.json``, a fonte
única compartilhada com o pacote R).
"""

from __future__ import annotations

import base64
import json
import logging
import os
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Iterator
from dataclasses import asdict, dataclass
from datetime import date, datetime, timedelta
from importlib import resources
from pathlib import Path

SPEC = json.loads(resources.files("doepe").joinpath("api.json").read_text("utf-8"))

# Mensagens saem pelo logging padrão, no registrador "doepe": avisos de cota em
# WARNING, andamento em INFO, cada requisição em DEBUG. Para vê-las:
# logging.basicConfig(level=logging.INFO)
log = logging.getLogger("doepe")

USER_AGENT = "doepe-python/0.1.0 (cliente nao oficial; pesquisa)"


class ErroDoepe(Exception):
    """Base dos erros do pacote."""


class ErroHTTP(ErroDoepe):
    def __init__(
        self,
        status: int,
        url: str,
        retry_after: float | None = None,
        cabecalhos: dict | None = None,
    ):
        super().__init__(f"HTTP {status} em {url}")
        self.status = status
        self.url = url
        self.retry_after = retry_after
        self.cabecalhos = cabecalhos or {}


class Bloqueado(ErroHTTP):
    """O site recusou a requisição (403). Não insista: reduza o ritmo ou pare."""


class LimiteExcedido(ErroHTTP):
    """O site respondeu 429: a cota de requisições acabou. ``retry_after`` traz,
    quando o site informa, quantos segundos esperar."""


class FormatoInesperado(ErroDoepe):
    """A resposta não tem o formato esperado; a API provavelmente mudou."""


@dataclass(frozen=True)
class Materia:
    codigo: int
    data: date
    diario: int
    categoria: str
    codigo_categoria: int
    texto: str
    titulo: str | None = None
    subtitulo: str | None = None
    resumo: str | None = None
    codigo_categoria_pai: int | None = None
    extra: bool = False

    def como_dict(self) -> dict:
        d = asdict(self)
        d["data"] = self.data.isoformat()
        return d


def _como_data(valor: date | str) -> date:
    if isinstance(valor, datetime):
        return valor.date()
    if isinstance(valor, date):
        return valor
    for formato in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y"):
        try:
            return datetime.strptime(valor, formato).date()
        except ValueError:
            pass
    raise ValueError(f"data não reconhecida: {valor!r} (use AAAA-MM-DD ou DD/MM/AAAA)")


def _codificar(tipo: str, data: date | None, diario: int) -> str:
    if tipo == "data_tracos":
        return data.strftime("%d-%m-%Y")
    if tipo == "data_barras":
        return data.strftime("%d/%m/%Y")
    if tipo == "diario_base64":
        return base64.b64encode(str(diario).encode()).decode()
    if tipo == "diario_numero":
        return str(diario)
    raise FormatoInesperado(f"tipo de parâmetro desconhecido no api.json: {tipo}")


def _normalizar(texto: str) -> str:
    sem_acento = unicodedata.normalize("NFKD", texto)
    return "".join(c for c in sem_acento if not unicodedata.combining(c)).casefold()


def filtrar(
    materias: Iterable[Materia],
    texto: str | Iterable[str] | None = None,
    categoria: str | None = None,
) -> list[Materia]:
    """Filtra matérias por termo (no título ou no texto) e por categoria.

    A comparação ignora maiúsculas e acentos. Com vários termos, basta um casar.
    """
    termos = [texto] if isinstance(texto, str) else list(texto or [])
    termos = [_normalizar(t) for t in termos]
    cat = _normalizar(categoria) if categoria else None
    saida = []
    for m in materias:
        if cat and cat not in _normalizar(m.categoria):
            continue
        if termos:
            corpo = _normalizar((m.titulo or "") + "\n" + m.texto)
            if not any(t in corpo for t in termos):
                continue
        saida.append(m)
    return saida


def _buscar_urllib(url: str, user_agent: str, timeout: float) -> tuple[bytes, dict]:
    req = urllib.request.Request(
        url, headers={"User-Agent": user_agent, "Accept": "application/json"}
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.read(), {k.lower(): v for k, v in resp.headers.items()}
    except urllib.error.HTTPError as e:
        cab = {k.lower(): v for k, v in e.headers.items()}
        if e.code == 403:
            raise Bloqueado(e.code, url, cabecalhos=cab) from None
        if e.code == 429:
            espera = cab.get("retry-after", "")
            raise LimiteExcedido(
                e.code, url, float(espera) if espera.isdigit() else None, cab
            ) from None
        raise ErroHTTP(e.code, url, cabecalhos=cab) from None


def _dir_cache_padrao() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")
    return Path(base) / "doepe"


class Cliente:
    """Consulta o Diário Oficial de Pernambuco.

    intervalo: segundos mínimos entre requisições (padrão 2).
    espera_limite: segundos de pausa ao receber 429 sem ``Retry-After`` (padrão 60).
    espera_maxima: maior pausa aceita ao receber 429 (padrão 1800). O site permite
        de 50 a 100 requisições por janela, conforme o endereço, e, esgotadas, manda
        esperar (vimos 15 minutos).
        Se a espera pedida passar disso, levanta ``LimiteExcedido`` em vez de dormir.
    ``cota`` guarda, por endereço consultado (ex.: ``"buscarDiario"``), o último saldo
    de requisições informado pelo site: ``limite``, ``restante`` e ``em``.
    cache: pasta do cache em disco; ``None`` usa ``~/.cache/doepe``; ``False`` desliga.
        Só edições de dias anteriores a hoje são guardadas.
    """

    def __init__(
        self,
        intervalo: float = 2.0,
        cache: str | Path | bool | None = None,
        user_agent: str = USER_AGENT,
        timeout: float = 60.0,
        tentativas: int = 3,
        espera_limite: float = 60.0,
        espera_maxima: float = 1800.0,
        _buscar: Callable[[str, str, float], tuple[bytes, dict]] | None = None,
    ):
        self.intervalo = intervalo
        self.user_agent = user_agent
        self.timeout = timeout
        self.tentativas = max(1, tentativas)
        self.espera_limite = espera_limite
        self.espera_maxima = espera_maxima
        self._buscar = _buscar or _buscar_urllib
        self._ultima = 0.0
        self.cota: dict[str, dict] = {}
        if cache is False:
            self.cache = None
        else:
            self.cache = _dir_cache_padrao() if cache in (None, True) else Path(cache)

    # --- transporte -----------------------------------------------------

    def _esperar(self) -> None:
        falta = self.intervalo - (time.monotonic() - self._ultima)
        if falta > 0:
            time.sleep(falta)
        self._ultima = time.monotonic()

    def _baixar(self, url: str) -> bytes:
        for tentativa in range(1, self.tentativas + 1):
            self._esperar()
            try:
                log.debug("GET %s", url)
                corpo, cab = self._buscar(url, self.user_agent, self.timeout)
                self._registrar_cota(cab, url)
                return corpo
            except Bloqueado:
                raise
            except LimiteExcedido as e:
                self._registrar_cota(e.cabecalhos, url)
                espera = self.espera_limite if e.retry_after is None else e.retry_after
                if tentativa == self.tentativas or espera > self.espera_maxima:
                    raise
                if espera >= 5:
                    log.warning("cota de requisições do site esgotada; aguardando %.0f s", espera)
                time.sleep(espera)
                continue
            except ErroHTTP as e:
                if e.status < 500 or tentativa == self.tentativas:
                    raise
            except (urllib.error.URLError, TimeoutError) as e:
                if tentativa == self.tentativas:
                    raise ErroDoepe(f"falha de rede em {url}: {e}") from e
            time.sleep(2**tentativa)
        raise AssertionError("inalcançável")

    def _registrar_cota(self, cab: dict, url: str) -> None:
        """Guarda em ``self.cota`` o saldo informado pelo site (x-ratelimit-*).

        O site mantém uma cota separada por endereço, com limites diferentes.
        """

        def num(nome):
            v = cab.get(nome, "")
            return int(v) if v.isdigit() else None

        limite, restante = num("x-ratelimit-limit"), num("x-ratelimit-remaining")
        if limite is None and restante is None:
            return
        chave = urllib.parse.urlsplit(url).path.rsplit("/", 1)[-1]
        anterior = self.cota.get(chave, {}).get("restante")
        self.cota[chave] = {"limite": limite, "restante": restante, "em": datetime.now()}
        if restante is not None and 0 < restante <= 10 and (anterior is None or anterior > 10):
            log.warning("restam %d requisições na cota do site para %s", restante, chave)

    def _url(self, nome: str, data: date | None, diario: int) -> str:
        ep = SPEC["endpoints"][nome]
        params = {k: _codificar(t, data, diario) for k, t in ep["params"].items()}
        url = SPEC["base_api"] + ep["caminho"]
        return url + ("?" + urllib.parse.urlencode(params) if params else "")

    def _consultar(self, nome: str, data: date | None = None, diario: int = 1):
        ep = SPEC["endpoints"][nome]
        url = self._url(nome, data, diario)
        try:
            dado = json.loads(self._baixar(url))
        except json.JSONDecodeError as e:
            raise FormatoInesperado(f"{nome}: resposta não é JSON ({url})") from e
        esperado = ep["resposta"]
        if esperado == "lista":
            if not isinstance(dado, list):
                raise FormatoInesperado(f"{nome}: esperava lista, veio {type(dado).__name__}")
            for item in dado:
                falta = [c for c in ep.get("campos", []) if c not in item]
                if falta:
                    raise FormatoInesperado(f"{nome}: item sem os campos {falta}")
        elif esperado == "logico":
            if not isinstance(dado, bool):
                raise FormatoInesperado(f"{nome}: esperava true/false, veio {dado!r}")
        elif esperado == "data_barras":
            try:
                dado = datetime.strptime(dado, "%d/%m/%Y").date()
            except (TypeError, ValueError) as e:
                raise FormatoInesperado(f"{nome}: esperava data, veio {dado!r}") from e
        return dado

    # --- consultas ------------------------------------------------------

    def materias(
        self, data: date | str, diario: int = 1, edicao: str = "todas"
    ) -> list[Materia]:
        """Matérias publicadas num dia. Dia sem edição devolve lista vazia.

        edicao: ``"todas"`` (padrão) traz a edição normal e a extra, se houver;
            ``"normal"`` ou ``"extra"`` trazem só uma. O campo ``extra`` de cada
            matéria diz de qual edição ela veio. ``"todas"`` custa duas requisições
            por dia ainda não guardado em cache.
        """
        if edicao not in ("todas", "normal", "extra"):
            raise ValueError('edicao deve ser "todas", "normal" ou "extra"')
        dia = _como_data(data)
        saida = []
        if edicao != "extra":
            saida += self._edicao(dia, diario, extra=False)
        if edicao != "normal":
            # A consulta normal pode já trazer matérias da edição extra (com texto);
            # a consulta extra as repete sem texto. Fica a primeira de cada código.
            vistos = {m.codigo for m in saida}
            saida += [m for m in self._edicao(dia, diario, extra=True) if m.codigo not in vistos]
        return saida

    def _edicao(self, dia: date, diario: int, extra: bool) -> list[Materia]:
        nome = "materias_extra" if extra else "materias"
        arquivo = None
        if self.cache is not None and dia < date.today():
            arquivo = self.cache / str(diario) / f"{dia.isoformat()}{'E' if extra else ''}.json"
            if arquivo.exists():
                return [_materia(m, extra) for m in json.loads(arquivo.read_text("utf-8"))]
        bruto = [{k: v for k, v in m.items() if k != "file"} for m in self._consultar(nome, dia, diario)]
        if arquivo is not None:
            arquivo.parent.mkdir(parents=True, exist_ok=True)
            tmp = arquivo.with_suffix(".tmp")
            tmp.write_text(json.dumps(bruto, ensure_ascii=False), "utf-8")
            tmp.replace(arquivo)
        return [_materia(m, extra) for m in bruto]

    def materias_periodo(
        self, inicio: date | str, fim: date | str, diario: int = 1, edicao: str = "todas"
    ) -> Iterator[Materia]:
        """Matérias de todas as edições entre duas datas (inclusive)."""
        dia, ultimo = _como_data(inicio), _como_data(fim)
        while dia <= ultimo:
            log.info("edição de %s", dia.isoformat())
            yield from self.materias(dia, diario, edicao)
            dia += timedelta(days=1)

    def categorias(self, diario: int = 1) -> list[dict]:
        """Árvore de categorias (órgãos): ``id``, ``nome``, ``idPai``, ``nomePai``, ``ativo``."""
        return self._consultar("categorias", diario=diario)

    def existe_edicao(self, data: date | str, diario: int = 1, extra: bool = False) -> bool:
        nome = "existe_extra" if extra else "existe_edicao"
        return self._consultar(nome, _como_data(data), diario)

    def ultima_edicao(self, diario: int = 1) -> date:
        return self._consultar("ultima_edicao", diario=diario)

    def diarios(self) -> list[dict]:
        """Diários hospedados no sistema (``codigo``, ``nomeFantasia``)."""
        return self._consultar("diarios")

    def limpar_cache(self, antes_de: date | str | None = None) -> int:
        """Apaga as edições guardadas em cache; devolve quantos arquivos saíram.

        antes_de: se informada, apaga só as edições anteriores a essa data.
        """
        if self.cache is None or not self.cache.exists():
            return 0
        limite = _como_data(antes_de) if antes_de is not None else None
        apagados = 0
        for arquivo in self.cache.glob("*/????-??-??*.json"):
            if limite is None or date.fromisoformat(arquivo.name[:10]) < limite:
                arquivo.unlink()
                apagados += 1
        log.info("%d arquivo(s) apagado(s) do cache", apagados)
        return apagados

    # --- arquivos -------------------------------------------------------

    def url_pdf(self, data: date | str, diario: int = 1, extra: bool = False) -> str:
        return self._url_arquivo("pdf", data, diario, extra)

    def url_capa(self, data: date | str, diario: int = 1, extra: bool = False) -> str:
        return self._url_arquivo("capa", data, diario, extra)

    def _url_arquivo(self, tipo: str, data, diario: int, extra: bool) -> str:
        caminho = SPEC["arquivos"][tipo].format(
            diario=diario,
            data_iso=_como_data(data).isoformat(),
            sufixo_extra=SPEC["sufixo_extra"] if extra else "",
        )
        return SPEC["base_arquivos"] + "/" + caminho

    def baixar_pdf(
        self, data: date | str, destino: str | Path, diario: int = 1, extra: bool = False
    ) -> Path:
        """Baixa o PDF da edição completa. ``destino`` pode ser pasta ou arquivo."""
        url = self.url_pdf(data, diario, extra)
        destino = Path(destino)
        if destino.is_dir():
            destino = destino / url.rsplit("/", 1)[1]
        destino.write_bytes(self._baixar(url))
        return destino


def _materia(m: dict, extra: bool = False) -> Materia:
    try:
        return Materia(
            codigo=int(m["codigo"]),
            data=date.fromisoformat(m["dataPublicacao"]),
            diario=int(m["codigoDiario"]),
            categoria=m["nomeCategoria"],
            codigo_categoria=int(m["codigoCategoria"]),
            texto=m["texto"] or "",
            titulo=m.get("titulo") or None,
            subtitulo=m.get("subtitulo") or None,
            resumo=m.get("resumo") or None,
            codigo_categoria_pai=m.get("codigoCategoriaPai"),
            extra=extra,
        )
    except (KeyError, TypeError, ValueError) as e:
        raise FormatoInesperado(f"matéria em formato inesperado: {e!r}") from e
