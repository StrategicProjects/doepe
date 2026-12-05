"""Client for the public search of the Official Gazette of the State of Pernambuco.

The data belong to Companhia Editora de Pernambuco (CEPE, https://www.cepe.com.br/),
publisher of the gazette. This package is not official and is not affiliated with
CEPE; the original publication is the valid source.

The service is internal to the gazette's website: it has no contract or guarantee.
Addresses and parameter formats live in ``api.json`` (a copy of ``spec/api.json``,
the single source shared with the R package).

Names are in English, and every public name has a Portuguese alias
(``Cliente.materias()`` for ``Client.items()``, and so on). Field names of the
returned data follow the source and are in Portuguese.
"""

from __future__ import annotations

import base64
import json
import logging
import os
import re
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

# Messages go through the standard logging module, logger "doepe": quota warnings
# at WARNING, progress at INFO, each request at DEBUG. To see them:
# logging.basicConfig(level=logging.INFO)
log = logging.getLogger("doepe")

USER_AGENT = "doepe-python/0.2.0.dev0 (unofficial client; research)"

_EDITIONS = ("all", "regular", "extra")
_EDITIONS_PT = {"todas": "all", "normal": "regular", "extra": "extra"}
_HIGHLIGHT = re.compile(r'<span class="highlight">(.*?)</span>', re.S)


class DoepeError(Exception):
    """Base class of the package errors."""


class HTTPError(DoepeError):
    """An HTTP error answered by the site."""

    def __init__(
        self,
        status: int,
        url: str,
        retry_after: float | None = None,
        headers: dict | None = None,
    ):
        super().__init__(f"HTTP {status} at {url}")
        self.status = status
        self.url = url
        self.retry_after = retry_after
        self.headers = headers or {}


class Blocked(HTTPError):
    """The site refused the request (403). Do not insist: slow down or stop."""


class RateLimited(HTTPError):
    """The site answered 429: the request quota ran out.

    ``retry_after`` holds, when the site reports it, how many seconds to wait.
    """


class UnexpectedFormat(DoepeError):
    """The response does not have the expected format; the service probably changed."""


@dataclass(frozen=True)
class Item:
    """An item ("matéria") published in the gazette.

    Field names follow the source and are in Portuguese: ``codigo`` (identifier),
    ``data`` (edition date), ``diario`` (gazette code), ``categoria`` (category
    path), ``codigo_categoria``, ``codigo_categoria_pai``, ``titulo``,
    ``subtitulo``, ``texto`` (full text), ``resumo`` (beginning of the text) and
    ``extra`` (``True`` if the item came from the extra-edition query).
    """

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

    def as_dict(self) -> dict:
        """The item as a dictionary, with the date as ISO text."""
        d = asdict(self)
        d["data"] = self.data.isoformat()
        return d

    def como_dict(self) -> dict:
        """Portuguese alias of :meth:`as_dict`."""
        return self.as_dict()


@dataclass(frozen=True)
class SearchResult:
    """An item found by :meth:`Client.search` (experimental).

    ``codigo`` (identifier of the item), ``data`` (edition date), ``categoria``
    (name of the category), ``texto`` (excerpts where the term was found, not
    the full text), ``resumo`` (beginning of the item) and ``termos`` (the
    words the site matched, as written in the item). For the full text, query
    the day with :meth:`Client.items` and pick the item by ``codigo``.

    The site matches loosely: a search for "fidem" also returned items with
    "fiduciária" and "fidedignas". Check ``termos`` before trusting a result.
    """

    codigo: int
    data: date
    categoria: str
    texto: str
    resumo: str | None = None
    termos: tuple[str, ...] = ()

    def as_dict(self) -> dict:
        """The result as a dictionary, with the date as ISO text."""
        d = asdict(self)
        d["data"] = self.data.isoformat()
        d["termos"] = list(self.termos)
        return d

    def como_dict(self) -> dict:
        """Portuguese alias of :meth:`as_dict`."""
        return self.as_dict()


def _as_date(value: date | str) -> date:
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y"):
        try:
            return datetime.strptime(value, fmt).date()
        except ValueError:
            pass
    raise ValueError(f"unrecognised date: {value!r} (use YYYY-MM-DD or DD/MM/YYYY)")


def _encode(kind: str, day: date | None, gazette: int) -> str:
    if kind == "data_tracos":
        return day.strftime("%d-%m-%Y")
    if kind == "data_barras":
        return day.strftime("%d/%m/%Y")
    if kind == "diario_base64":
        return base64.b64encode(str(gazette).encode()).decode()
    if kind == "diario_numero":
        return str(gazette)
    raise UnexpectedFormat(f"unknown parameter type in api.json: {kind}")


def _normalise(text: str) -> str:
    plain = unicodedata.normalize("NFKD", text)
    return "".join(c for c in plain if not unicodedata.combining(c)).casefold()


def filter_items(
    items: Iterable[Item],
    text: str | Iterable[str] | None = None,
    category: str | None = None,
) -> list[Item]:
    """Filter items by term (in the title or in the text) and by category.

    Matching ignores case and accents. With several terms, one match is enough.

    Args:
        items: Items returned by :meth:`Client.items`.
        text: One or more terms searched in the title and in the text.
        category: Part of the category name (for example ``"fazenda"``).
    """
    terms = [text] if isinstance(text, str) else list(text or [])
    terms = [_normalise(t) for t in terms]
    cat = _normalise(category) if category else None
    out = []
    for m in items:
        if cat and cat not in _normalise(m.categoria):
            continue
        if terms:
            body = _normalise((m.titulo or "") + "\n" + m.texto)
            if not any(t in body for t in terms):
                continue
        out.append(m)
    return out


def filtrar(
    materias: Iterable[Item],
    texto: str | Iterable[str] | None = None,
    categoria: str | None = None,
) -> list[Item]:
    """Portuguese alias of :func:`filter_items`."""
    return filter_items(materias, texto, categoria)


def _fetch_urllib(
    url: str,
    user_agent: str,
    timeout: float,
    data: bytes | None = None,
    headers: dict | None = None,
) -> tuple[bytes, dict]:
    # with ``data`` the request is a POST; ``headers`` are added to the usual two
    req = urllib.request.Request(
        url,
        data=data,
        headers={"User-Agent": user_agent, "Accept": "application/json", **(headers or {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.read(), {k.lower(): v for k, v in resp.headers.items()}
    except urllib.error.HTTPError as e:
        headers = {k.lower(): v for k, v in e.headers.items()}
        if e.code == 403:
            raise Blocked(e.code, url, headers=headers) from None
        if e.code == 429:
            wait = headers.get("retry-after", "")
            raise RateLimited(
                e.code, url, float(wait) if wait.isdigit() else None, headers
            ) from None
        raise HTTPError(e.code, url, headers=headers) from None


def _default_cache_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")
    return Path(base) / "doepe"


class Client:
    """Queries the Official Gazette of the State of Pernambuco.

    Args:
        interval: Minimum seconds between requests (default 2).
        cache: Directory of the disk cache; ``None`` uses ``~/.cache/doepe``;
            ``False`` turns it off. Only editions of days before today are stored.
        user_agent: Identification sent to the site.
        timeout: Seconds to wait for each response.
        retries: Attempts per request.
        retry_wait: Seconds to pause on a 429 without ``Retry-After`` (default 60).
        max_wait: Longest pause accepted on a 429 (default 1800). The site allows
            a balance of 50 to 100 per time window, depending on the address,
            each query spending 2 of it, and asks for a wait when it runs out
            (15 minutes was observed). If the
            wait requested exceeds this, :class:`RateLimited` is raised instead
            of sleeping.

    Attributes:
        quota: Last request balance reported by the site, per address queried
            (for example ``"buscarDiario"``): ``limit``, ``remaining`` and ``at``.
    """

    def __init__(
        self,
        interval: float = 2.0,
        cache: str | Path | bool | None = None,
        user_agent: str = USER_AGENT,
        timeout: float = 60.0,
        retries: int = 3,
        retry_wait: float = 60.0,
        max_wait: float = 1800.0,
        _fetch: Callable[[str, str, float], tuple[bytes, dict]] | None = None,
    ):
        self.interval = interval
        self.user_agent = user_agent
        self.timeout = timeout
        self.retries = max(1, retries)
        self.retry_wait = retry_wait
        self.max_wait = max_wait
        self._fetch = _fetch or _fetch_urllib
        self._last = 0.0
        self._warned_search = False
        self.quota: dict[str, dict] = {}
        if cache is False:
            self.cache = None
        else:
            self.cache = _default_cache_dir() if cache in (None, True) else Path(cache)

    # --- transport ------------------------------------------------------

    def _pace(self) -> None:
        left = self.interval - (time.monotonic() - self._last)
        if left > 0:
            time.sleep(left)
        self._last = time.monotonic()

    def _download(
        self, url: str, data: bytes | None = None, extra_headers: dict | None = None
    ) -> bytes:
        for attempt in range(1, self.retries + 1):
            self._pace()
            try:
                if data is None:
                    log.debug("GET %s", url)
                    body, headers = self._fetch(url, self.user_agent, self.timeout)
                else:
                    log.debug("POST %s", url)
                    body, headers = self._fetch(
                        url, self.user_agent, self.timeout, data, extra_headers
                    )
                self._record_quota(headers, url)
                return body
            except Blocked:
                raise
            except RateLimited as e:
                self._record_quota(e.headers, url)
                wait = self.retry_wait if e.retry_after is None else e.retry_after
                if attempt == self.retries or wait > self.max_wait:
                    raise
                if wait >= 5:
                    log.warning("site request quota exhausted; waiting %.0f s", wait)
                time.sleep(wait)
                continue
            except HTTPError as e:
                if e.status < 500 or attempt == self.retries:
                    raise
            except (urllib.error.URLError, TimeoutError) as e:
                if attempt == self.retries:
                    raise DoepeError(f"network failure at {url}: {e}") from e
            time.sleep(2**attempt)
        raise AssertionError("unreachable")

    def _record_quota(self, headers: dict, url: str) -> None:
        """Stores in ``self.quota`` the balance reported by the site (x-ratelimit-*).

        The site keeps a separate quota per address, with different limits.
        """

        def num(name):
            v = headers.get(name, "")
            return int(v) if v.isdigit() else None

        limit, remaining = num("x-ratelimit-limit"), num("x-ratelimit-remaining")
        if limit is None and remaining is None:
            return
        key = urllib.parse.urlsplit(url).path.rsplit("/", 1)[-1]
        previous = self.quota.get(key, {}).get("remaining")
        self.quota[key] = {"limit": limit, "remaining": remaining, "at": datetime.now()}
        if remaining is not None and 0 < remaining <= 10 and (previous is None or previous > 10):
            log.warning("%d requests left in the site quota for %s", remaining, key)

    def _url(self, name: str, day: date | None, gazette: int) -> str:
        ep = SPEC["endpoints"][name]
        params = {k: _encode(t, day, gazette) for k, t in ep["params"].items()}
        url = SPEC["base_api"] + ep["caminho"]
        return url + ("?" + urllib.parse.urlencode(params) if params else "")

    def _query(self, name: str, day: date | None = None, gazette: int = 1):
        ep = SPEC["endpoints"][name]
        url = self._url(name, day, gazette)
        try:
            value = json.loads(self._download(url))
        except json.JSONDecodeError as e:
            raise UnexpectedFormat(f"{name}: the response is not JSON ({url})") from e
        expected = ep["resposta"]
        if expected == "lista":
            if not isinstance(value, list):
                raise UnexpectedFormat(f"{name}: expected a list, got {type(value).__name__}")
            for item in value:
                missing = [c for c in ep.get("campos", []) if c not in item]
                if missing:
                    raise UnexpectedFormat(f"{name}: item without the fields {missing}")
        elif expected == "logico":
            if not isinstance(value, bool):
                raise UnexpectedFormat(f"{name}: expected true/false, got {value!r}")
        elif expected == "data_barras":
            try:
                value = datetime.strptime(value, "%d/%m/%Y").date()
            except (TypeError, ValueError) as e:
                raise UnexpectedFormat(f"{name}: expected a date, got {value!r}") from e
        return value

    # --- queries --------------------------------------------------------

    def items(self, date: date | str, gazette: int = 1, edition: str = "all") -> list[Item]:
        """Items published on a day. A day without an edition returns an empty list.

        Args:
            date: Date of the edition: a ``date``, or text as ``"YYYY-MM-DD"`` or
                ``"DD/MM/YYYY"``.
            gazette: Code of the gazette (1 = Official Gazette of the State).
            edition: ``"all"`` (default) returns the regular and the extra edition,
                without repeating items; ``"regular"`` or ``"extra"`` return only
                one. ``"all"`` costs two requests per day not yet cached.
        """
        if edition not in _EDITIONS:
            raise ValueError('edition must be "all", "regular" or "extra"')
        day = _as_date(date)
        out = []
        if edition != "extra":
            out += self._edition(day, gazette, extra=False)
        if edition != "regular":
            # The regular query may already bring the items of the extra edition
            # (with text); the extra query repeats them without text. Keep the
            # first of each code.
            seen = {m.codigo for m in out}
            out += [m for m in self._edition(day, gazette, extra=True) if m.codigo not in seen]
        return out

    def _edition(self, day: date, gazette: int, extra: bool) -> list[Item]:
        name = "materias_extra" if extra else "materias"
        file = None
        if self.cache is not None and day < date.today():
            file = self.cache / str(gazette) / f"{day.isoformat()}{'E' if extra else ''}.json"
            if file.exists():
                return [_item(m, extra) for m in json.loads(file.read_text("utf-8"))]
        # the extra query embeds the PDF in the "file" field; it does not go to the cache
        raw = [{k: v for k, v in m.items() if k != "file"} for m in self._query(name, day, gazette)]
        if file is not None:
            file.parent.mkdir(parents=True, exist_ok=True)
            tmp = file.with_suffix(".tmp")
            tmp.write_text(json.dumps(raw, ensure_ascii=False), "utf-8")
            tmp.replace(file)
        return [_item(m, extra) for m in raw]

    def items_range(
        self, start: date | str, end: date | str, gazette: int = 1, edition: str = "all"
    ) -> Iterator[Item]:
        """Items of every edition between two dates (inclusive), as a generator."""
        day, last = _as_date(start), _as_date(end)
        while day <= last:
            log.info("edition of %s", day.isoformat())
            yield from self.items(day, gazette, edition)
            day += timedelta(days=1)

    def search(
        self,
        text: str,
        start: date | str,
        end: date | str,
        gazette: int = 1,
        category: int | None = None,
        limit: int | None = None,
    ) -> list[SearchResult]:
        """Search by word in a date range, in one request. **Experimental.**

        Uses the word search of the gazette's website, which answers only to
        requests that state the site's own page as their origin (the ``Referer``
        header). The package sends that header; the site may stop accepting
        it, and this method may change or be removed in any version. The
        supported way to find a term is :meth:`items_range` followed by
        :func:`filter_items`.

        The results come in the order of the site (relevance, not date) and
        hold excerpts, not the full text. The site matches loosely (similar
        words also count), so a result may not hold the exact term: see
        :class:`SearchResult`.

        Args:
            text: Word or words to search.
            start: First date of the range, as in :meth:`items`.
            end: Last date of the range (inclusive).
            gazette: Code of the gazette (1 = Official Gazette of the State).
            category: Code of a category (``id`` in :meth:`categories`), to
                restrict the search to it.
            limit: Maximum number of results; ``None`` (default) returns all.
                Each request brings up to 100.
        """
        ep = SPEC["endpoints"]["busca"]
        if not isinstance(text, str) or not text.strip():
            raise ValueError("text must be a word or words to search")
        first, last = _as_date(start), _as_date(end)
        if first > last:
            raise ValueError("start must not be after end")
        if limit is not None and limit < 1:
            raise ValueError("limit must be at least 1")
        if not self._warned_search:
            self._warned_search = True
            log.warning("search() is experimental: it may change or stop working")
        url = SPEC["base_api"] + ep["caminho"]
        headers = {"Content-Type": "application/json", "Referer": ep["referer"]}
        a, b = _encode("data_barras", first, gazette), _encode("data_barras", last, gazette)
        out: list[SearchResult] = []
        while True:
            size = ep["pagina"] if limit is None else min(ep["pagina"], limit - len(out))
            query = {
                "first": len(out),
                "maxResults": size,
                "palavras": text.strip(),
                "dataInicial": a,
                "dataFinal": b,
                "intervaloAno": f"{a}-{b}",
                "codigoDiario": str(gazette),
            }
            if category is not None:
                query["codigoCategoria"] = category
            body = self._download(url, json.dumps(query).encode("utf-8"), headers)
            try:
                value = json.loads(body)
            except json.JSONDecodeError as e:
                raise UnexpectedFormat(f"busca: the response is not JSON ({url})") from e
            if (
                not isinstance(value, dict)
                or not isinstance(value.get("list"), list)
                or not isinstance(value.get("rowCount"), int)
            ):
                raise UnexpectedFormat("busca: expected an object with list and rowCount")
            for m in value["list"]:
                missing = [c for c in ep["campos"] if c not in m]
                if missing:
                    raise UnexpectedFormat(f"busca: item without the fields {missing}")
                out.append(_result(m))
            done = len(out) >= value["rowCount"] or (limit is not None and len(out) >= limit)
            if done or not value["list"]:
                return out

    def categories(self, gazette: int = 1) -> list[dict]:
        """Category tree (government bodies): ``id``, ``nome``, ``idPai``, ``nomePai``, ``ativo``."""
        return self._query("categorias", gazette=gazette)

    def edition_exists(self, date: date | str, gazette: int = 1, extra: bool = False) -> bool:
        """Whether there is an edition (or an extra edition) on the date."""
        name = "existe_extra" if extra else "existe_edicao"
        return self._query(name, _as_date(date), gazette)

    def last_edition(self, gazette: int = 1) -> date:
        """Date of the last published edition."""
        return self._query("ultima_edicao", gazette=gazette)

    def gazettes(self) -> list[dict]:
        """Gazettes hosted by the system (``codigo``, ``nomeFantasia``)."""
        return self._query("diarios")

    # --- cache ----------------------------------------------------------

    def clear_cache(self, before: date | str | None = None) -> int:
        """Removes the cached editions; returns how many files were removed.

        Args:
            before: If given, removes only the editions before this date.
        """
        if self.cache is None or not self.cache.exists():
            return 0
        limit = _as_date(before) if before is not None else None
        removed = 0
        for file in self.cache.glob("*/????-??-??*.json"):
            if limit is None or date.fromisoformat(file.name[:10]) < limit:
                file.unlink()
                removed += 1
        log.info("%d file(s) removed from the cache", removed)
        return removed

    # --- files ----------------------------------------------------------

    def pdf_url(self, date: date | str, gazette: int = 1, extra: bool = False) -> str:
        """Address of the PDF of the full edition. Makes no request."""
        return self._file_url("pdf", date, gazette, extra)

    def cover_url(self, date: date | str, gazette: int = 1, extra: bool = False) -> str:
        """Address of the cover image of the edition. Makes no request."""
        return self._file_url("capa", date, gazette, extra)

    def _file_url(self, kind: str, day, gazette: int, extra: bool) -> str:
        path = SPEC["arquivos"][kind].format(
            diario=gazette,
            data_iso=_as_date(day).isoformat(),
            sufixo_extra=SPEC["sufixo_extra"] if extra else "",
        )
        return SPEC["base_arquivos"] + "/" + path

    def download_pdf(
        self, date: date | str, dest: str | Path, gazette: int = 1, extra: bool = False
    ) -> Path:
        """Downloads the PDF of the full edition. ``dest`` is a directory or a file."""
        url = self.pdf_url(date, gazette, extra)
        dest = Path(dest)
        if dest.is_dir():
            dest = dest / url.rsplit("/", 1)[1]
        dest.write_bytes(self._download(url))
        return dest

    # --- Portuguese aliases ---------------------------------------------
    # Real methods, with Portuguese argument names, so that a script can stay
    # in one language end to end.

    def materias(self, data: date | str, diario: int = 1, edicao: str = "todas") -> list[Item]:
        """Portuguese alias of :meth:`items` (``edicao``: ``"todas"``, ``"normal"``, ``"extra"``)."""
        return self.items(data, diario, _edition_from_pt(edicao))

    def materias_periodo(
        self, inicio: date | str, fim: date | str, diario: int = 1, edicao: str = "todas"
    ) -> Iterator[Item]:
        """Portuguese alias of :meth:`items_range`."""
        return self.items_range(inicio, fim, diario, _edition_from_pt(edicao))

    def buscar(
        self,
        texto: str,
        inicio: date | str,
        fim: date | str,
        diario: int = 1,
        categoria: int | None = None,
        limite: int | None = None,
    ) -> list[SearchResult]:
        """Portuguese alias of :meth:`search`. **Experimental.**"""
        return self.search(texto, inicio, fim, diario, categoria, limite)

    def categorias(self, diario: int = 1) -> list[dict]:
        """Portuguese alias of :meth:`categories`."""
        return self.categories(diario)

    def existe_edicao(self, data: date | str, diario: int = 1, extra: bool = False) -> bool:
        """Portuguese alias of :meth:`edition_exists`."""
        return self.edition_exists(data, diario, extra)

    def ultima_edicao(self, diario: int = 1) -> date:
        """Portuguese alias of :meth:`last_edition`."""
        return self.last_edition(diario)

    def diarios(self) -> list[dict]:
        """Portuguese alias of :meth:`gazettes`."""
        return self.gazettes()

    def limpar_cache(self, antes_de: date | str | None = None) -> int:
        """Portuguese alias of :meth:`clear_cache`."""
        return self.clear_cache(antes_de)

    def url_pdf(self, data: date | str, diario: int = 1, extra: bool = False) -> str:
        """Portuguese alias of :meth:`pdf_url`."""
        return self.pdf_url(data, diario, extra)

    def url_capa(self, data: date | str, diario: int = 1, extra: bool = False) -> str:
        """Portuguese alias of :meth:`cover_url`."""
        return self.cover_url(data, diario, extra)

    def baixar_pdf(
        self, data: date | str, destino: str | Path, diario: int = 1, extra: bool = False
    ) -> Path:
        """Portuguese alias of :meth:`download_pdf`."""
        return self.download_pdf(data, destino, diario, extra)

    @property
    def cota(self) -> dict[str, dict]:
        """Portuguese alias of :attr:`quota`."""
        return self.quota


class Cliente(Client):
    """Portuguese alias of :class:`Client`, with Portuguese constructor arguments.

    ``intervalo``, ``tentativas``, ``espera_limite`` and ``espera_maxima`` are the
    same as ``interval``, ``retries``, ``retry_wait`` and ``max_wait``.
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
        _fetch: Callable[[str, str, float], tuple[bytes, dict]] | None = None,
    ):
        super().__init__(
            interval=intervalo,
            cache=cache,
            user_agent=user_agent,
            timeout=timeout,
            retries=tentativas,
            retry_wait=espera_limite,
            max_wait=espera_maxima,
            _fetch=_fetch,
        )


def _edition_from_pt(edicao: str) -> str:
    try:
        return _EDITIONS_PT[edicao]
    except KeyError:
        raise ValueError('edicao deve ser "todas", "normal" ou "extra"') from None


def _item(m: dict, extra: bool = False) -> Item:
    try:
        return Item(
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
        raise UnexpectedFormat(f"item in an unexpected format: {e!r}") from e


def _result(m: dict) -> SearchResult:
    try:
        # the site marks what it matched with <span class="highlight">: keep the
        # distinct words apart and drop the marks from the text
        text = m["texto"] or ""
        return SearchResult(
            codigo=int(m["codigo"]),
            data=date.fromisoformat(m["dataPublicacao"]),
            categoria=m["nomeCategoria"],
            texto=_HIGHLIGHT.sub(r"\1", text),
            resumo=m.get("resumo") or None,
            termos=tuple(dict.fromkeys(_HIGHLIGHT.findall(text))),
        )
    except (KeyError, TypeError, ValueError) as e:
        raise UnexpectedFormat(f"search result in an unexpected format: {e!r}") from e


# Portuguese aliases of the classes: the same objects under another name.
Materia = Item
ResultadoBusca = SearchResult
ErroDoepe = DoepeError
ErroHTTP = HTTPError
Bloqueado = Blocked
LimiteExcedido = RateLimited
FormatoInesperado = UnexpectedFormat
