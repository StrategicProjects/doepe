"""Testes sem rede: o transporte é trocado por um que devolve as amostras de spec/fixtures."""

import json
from datetime import date
from pathlib import Path

import pytest

import doepe
from doepe.client import SPEC

RAIZ = Path(__file__).resolve().parents[2]
AMOSTRAS = Path(__file__).resolve().parent / "fixtures"


class Falso:
    def __init__(self, respostas):
        self.respostas = respostas
        self.urls = []
        self.envios = []

    def __call__(self, url, user_agent, timeout, data=None, headers=None):
        self.urls.append(url)
        self.envios.append((data, headers))
        for trecho, corpo in self.respostas.items():
            if trecho in url:
                if isinstance(corpo, Exception):
                    raise corpo
                return corpo if isinstance(corpo, tuple) else (corpo, {})
        raise AssertionError(f"url inesperada: {url}")


def cliente(respostas, **kw):
    falso = Falso(respostas)
    return doepe.Client(interval=0, cache=False, _fetch=falso, **kw), falso


def amostra(nome):
    return (AMOSTRAS / nome).read_bytes()


@pytest.mark.skipif(
    not (RAIZ / "spec" / "api.json").exists(), reason="fora do repositório completo"
)
def test_spec_do_pacote_igual_a_fonte():
    assert SPEC == json.loads((RAIZ / "spec" / "api.json").read_text("utf-8"))


def test_materias_monta_url_e_converte():
    c, falso = cliente({"buscarDiario?": amostra("materias.json")})
    ms = c.items("2026-12-04", edition="regular")
    assert falso.urls == [
        "https://diariooficial.cepe.com.br/diariooficial/public/visualizar-diario/"
        "buscarDiario?dataPublicacao=04-12-2026&codigoDiarioOficial=MQ%3D%3D"
    ]
    assert len(ms) == 3
    assert ms[0].data == date(2026, 12, 4) and ms[0].diario == 1
    assert ms[0].titulo and ms[0].subtitulo
    assert ms[1].titulo is None
    assert ms[2].codigo_categoria_pai is None
    assert ms[0].as_dict()["data"] == "2026-12-04"


def test_datas_aceitas():
    c, falso = cliente({"buscarDiario?": b"[]"})
    for d in ("04/12/2026", "04-12-2026", date(2026, 12, 4)):
        assert c.items(d, edition="regular") == []
    assert len(set(falso.urls)) == 1
    with pytest.raises(ValueError):
        c.items("ontem")


def test_extra_usa_endpoint_e_formatos_proprios():
    c, falso = cliente({"buscarDiarioExtra?": b"[]"})
    c.items("2026-12-04", edition="extra")
    assert len(falso.urls) == 1
    assert "dataPublicacao=04%2F12%2F2026&codigoDiarioOficial=1" in falso.urls[0]
    with pytest.raises(ValueError):
        c.items("2026-12-04", edition="other")


def test_todas_junta_as_duas_sem_repetir():
    normal = json.loads(amostra("materias.json"))
    repetida = dict(normal[0], texto="", file="JVBERi0=")
    so_extra = dict(normal[1], codigo=999001, texto="DECRETO da extra")
    c, falso = cliente(
        {
            "buscarDiario?": amostra("materias.json"),
            "buscarDiarioExtra?": json.dumps([repetida, so_extra]).encode(),
        }
    )
    ms = c.items("2026-12-04")
    assert len(falso.urls) == 2
    assert [m.codigo for m in ms] == [m["codigo"] for m in normal] + [999001]
    assert ms[0].texto and ms[0].extra is False
    assert ms[-1].extra is True
    assert len(c.items("2026-12-04", edition="regular")) == 3


def test_limite_429_espera_e_desiste():
    c, falso = cliente({"buscarDiario?": doepe.RateLimited(429, "x")}, retry_wait=0)
    with pytest.raises(doepe.RateLimited):
        c.items("2026-12-04", edition="regular")
    assert len(falso.urls) == 3


def test_consultas_simples():
    c, falso = cliente(
        {
            "existeDiarioHome": b"true",
            "existeDiarioExtraHome": b"false",
            "dataUltimoJornalPublicado": b'"04/12/2026"',
            "/diarios": amostra("diarios.json"),
            "consultarTodasCategoriasDiario": amostra("categorias.json"),
        }
    )
    assert c.edition_exists("2026-12-04") is True
    assert c.edition_exists("2026-12-04", extra=True) is False
    assert c.last_edition() == date(2026, 12, 4)
    assert {d["codigo"] for d in c.gazettes()} >= {1, 81}
    assert "nome" in c.categories()[0]
    assert "codigoDiario=1&dataPublicacao=04%2F12%2F2026" in falso.urls[0]


def test_formato_inesperado():
    c, _ = cliente({"buscarDiario?": b'{"erro": 1}'})
    with pytest.raises(doepe.UnexpectedFormat):
        c.items("2026-12-04", edition="regular")
    c, _ = cliente({"buscarDiario?": b'[{"codigo": 1}]'})
    with pytest.raises(doepe.UnexpectedFormat):
        c.items("2026-12-04", edition="regular")
    c, _ = cliente({"buscarDiario?": b"<html>"})
    with pytest.raises(doepe.UnexpectedFormat):
        c.items("2026-12-04", edition="regular")


def test_bloqueio_nao_repete():
    c, falso = cliente({"buscarDiario?": doepe.Blocked(403, "x")})
    with pytest.raises(doepe.Blocked):
        c.items("2026-12-04", edition="regular")
    assert len(falso.urls) == 1


def test_cache_so_para_dias_passados(tmp_path):
    falso = Falso({"buscarDiario?": amostra("materias.json")})
    c = doepe.Client(interval=0, cache=tmp_path, _fetch=falso)
    assert len(c.items("2023-03-15", edition="regular")) == 3
    assert len(c.items("2023-03-15", edition="regular")) == 3
    assert len(falso.urls) == 1
    assert (tmp_path / "1" / "2023-03-15.json").exists()
    c.items(date.today(), edition="regular")
    c.items(date.today(), edition="regular")
    assert len(falso.urls) == 3


def test_urls_de_arquivo():
    c, _ = cliente({})
    base = "https://cepebr-prod.s3.sa-east-1.amazonaws.com/1/"
    assert c.pdf_url("2026-12-04") == base + "arquivos/resumoDiario/2026-12-04/2026-12-04.pdf"
    assert c.pdf_url("2026-12-04", extra=True).endswith("/2026-12-04/2026-12-04E.pdf")
    assert c.cover_url("2026-12-04") == base + "capas/2026-12-04.png"


def test_baixar_pdf(tmp_path):
    c, _ = cliente({"resumoDiario": b"%PDF-1.4"})
    arq = c.download_pdf("2026-12-04", tmp_path)
    assert arq.name == "2026-12-04.pdf" and arq.read_bytes() == b"%PDF-1.4"


def test_filtrar_ignora_acento_e_caixa():
    c, _ = cliente({"buscarDiario?": amostra("materias.json")})
    ms = c.items("2026-12-04", edition="regular")
    assert len(doepe.filter_items(ms, category="publicacoes municipais")) == 1
    assert len(doepe.filter_items(ms, category="FAZENDA")) == 1
    assert doepe.filter_items(ms, text="termo que nao existe xyz") == []
    palavra = ms[1].texto.split()[0]
    assert ms[1] in doepe.filter_items(ms, text=["xyz-nada", palavra.upper()])


def test_cota_registrada_e_aviso_no_fim(caplog):
    cab = {"x-ratelimit-limit": "100", "x-ratelimit-remaining": "7"}
    c, _ = cliente({"existeDiarioHome": (b"true", cab)})
    with caplog.at_level("WARNING", logger="doepe"):
        assert c.quota == {}
        c.edition_exists("2026-12-04")
        c.edition_exists("2026-12-04")
    assert c.quota["existeDiarioHome"]["limit"] == 100
    assert c.quota["existeDiarioHome"]["remaining"] == 7
    assert [r.message for r in caplog.records] == [
        "7 requests left in the site quota for existeDiarioHome"
    ]


def test_espera_longa_demais_desiste_sem_dormir():
    erro = doepe.RateLimited(429, "x", retry_after=5000, headers={"x-ratelimit-remaining": "0"})
    c, falso = cliente({"buscarDiario?": erro})
    with pytest.raises(doepe.RateLimited) as e:
        c.items("2026-12-04", edition="regular")
    assert len(falso.urls) == 1 and e.value.retry_after == 5000
    assert c.quota["buscarDiario"]["remaining"] == 0


def test_limpar_cache(tmp_path):
    falso = Falso({"buscarDiario?": amostra("materias.json")})
    c = doepe.Client(interval=0, cache=tmp_path, _fetch=falso)
    c.items("2023-03-15", edition="regular")
    c.items("2024-03-15", edition="regular")
    assert c.clear_cache(before="2024-01-01") == 1
    assert (tmp_path / "1" / "2024-03-15.json").exists()
    assert c.clear_cache() == 1
    assert doepe.Client(cache=False).clear_cache() == 0


def test_apelidos_em_portugues():
    falso = Falso(
        {
            "buscarDiario?": amostra("materias.json"),
            "buscarDiarioExtra?": b"[]",
            "existeDiarioHome": b"true",
            "dataUltimoJornalPublicado": b'"04/12/2026"',
            "/diarios": amostra("diarios.json"),
            "consultarTodasCategoriasDiario": amostra("categorias.json"),
        }
    )
    c = doepe.Cliente(intervalo=0, cache=False, tentativas=2, espera_maxima=10, _fetch=falso)
    assert isinstance(c, doepe.Client) and c.interval == 0 and c.retries == 2 and c.max_wait == 10
    assert c.materias("2026-12-04") == c.items("2026-12-04")
    assert c.materias("2026-12-04", edicao="normal") == c.items("2026-12-04", edition="regular")
    with pytest.raises(ValueError):
        c.materias("2026-12-04", edicao="regular")
    assert len(list(c.materias_periodo("2026-12-03", "2026-12-04", edicao="normal"))) == 6
    ms = c.materias("2026-12-04", edicao="normal")
    assert doepe.filtrar(ms, categoria="fazenda") == doepe.filter_items(ms, category="fazenda")
    assert c.existe_edicao("2026-12-04") is True
    assert c.ultima_edicao() == date(2026, 12, 4)
    assert c.categorias() == c.categories() and c.diarios() == c.gazettes()
    assert c.url_pdf("2026-12-04", extra=True) == c.pdf_url("2026-12-04", extra=True)
    assert c.url_capa("2026-12-04") == c.cover_url("2026-12-04")
    assert c.cota is c.quota
    assert c.limpar_cache() == 0
    assert ms[0].como_dict() == ms[0].as_dict()
    assert doepe.Materia is doepe.Item and doepe.LimiteExcedido is doepe.RateLimited
    assert doepe.Bloqueado is doepe.Blocked and doepe.FormatoInesperado is doepe.UnexpectedFormat
    assert doepe.ErroDoepe is doepe.DoepeError and doepe.ErroHTTP is doepe.HTTPError


def test_busca_experimental_monta_corpo_e_converte(caplog):
    c, falso = cliente({"/public/search": amostra("busca.json")})
    with caplog.at_level("WARNING", logger="doepe"):
        rs = c.search("condepe", "2026-11-01", "30/11/2026")
        c.search("condepe", "2026-11-01", "2026-11-30")
    assert sum("experimental" in r.message for r in caplog.records) == 1
    assert falso.urls[0] == "https://diariooficial.cepe.com.br/diariooficial/public/search"
    corpo, cabecalhos = falso.envios[0]
    assert json.loads(corpo) == {
        "first": 0,
        "maxResults": 100,
        "palavras": "condepe",
        "dataInicial": "01/11/2026",
        "dataFinal": "30/11/2026",
        "intervaloAno": "01/11/2026-30/11/2026",
        "codigoDiario": "1",
    }
    assert cabecalhos["Referer"] == SPEC["endpoints"]["busca"]["referer"]
    assert [r.codigo for r in rs] == [391370, 390009, 387656]
    assert rs[0].data == date(2026, 11, 28) and rs[0].categoria == "Governo do Estado"
    assert "CONDEPE" in rs[0].texto and "<span" not in rs[0].texto
    assert rs[0].termos == ("CONDEPE",)
    assert rs[0].as_dict()["data"] == "2026-11-28" and rs[0].as_dict()["termos"] == ["CONDEPE"]


def test_busca_pagina_ate_o_total_e_respeita_limite():
    itens = json.loads(amostra("busca.json"))["list"]

    class Paginas(Falso):
        def __call__(self, url, user_agent, timeout, data=None, headers=None):
            self.urls.append(url)
            self.envios.append((data, headers))
            q = json.loads(data)
            parte = itens[q["first"] : q["first"] + min(q["maxResults"], 2)]
            return json.dumps({"list": parte, "rowCount": len(itens)}).encode(), {}

    falso = Paginas({})
    c = doepe.Client(interval=0, cache=False, _fetch=falso)
    assert [r.codigo for r in c.search("condepe", "2026-11-01", "2026-11-30")] == [
        m["codigo"] for m in itens
    ]
    assert [json.loads(d)["first"] for d, _ in falso.envios] == [0, 2]
    falso.envios.clear()
    assert len(c.buscar("condepe", "2026-11-01", "2026-11-30", categoria=7, limite=1)) == 1
    q = json.loads(falso.envios[0][0])
    assert q["maxResults"] == 1 and q["codigoCategoria"] == 7 and len(falso.envios) == 1


def test_busca_recusa_entradas_ruins_e_formato_inesperado():
    c, falso = cliente({"/public/search": b"[]"})
    for ruim in (("", "2026-11-01", "2026-11-30"), ("x", "2026-11-30", "2026-11-01")):
        with pytest.raises(ValueError):
            c.search(*ruim)
    with pytest.raises(ValueError):
        c.search("x", "2026-11-01", "2026-11-30", limit=0)
    assert falso.urls == []
    with pytest.raises(doepe.UnexpectedFormat):
        c.search("x", "2026-11-01", "2026-11-30")
    c, falso = cliente({"/public/search": doepe.Blocked(403, "x")})
    with pytest.raises(doepe.Blocked):
        c.search("x", "2026-11-01", "2026-11-30")
    assert len(falso.urls) == 1
