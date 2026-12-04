"""Testes sem rede: o transporte é trocado por um que devolve as amostras de spec/fixtures."""

import json
from datetime import date
from pathlib import Path

import pytest

import doepe
from doepe.cliente import SPEC

RAIZ = Path(__file__).resolve().parents[2]
AMOSTRAS = Path(__file__).resolve().parent / "fixtures"


class Falso:
    def __init__(self, respostas):
        self.respostas = respostas
        self.urls = []

    def __call__(self, url, user_agent, timeout):
        self.urls.append(url)
        for trecho, corpo in self.respostas.items():
            if trecho in url:
                if isinstance(corpo, Exception):
                    raise corpo
                return corpo if isinstance(corpo, tuple) else (corpo, {})
        raise AssertionError(f"url inesperada: {url}")


def cliente(respostas, **kw):
    falso = Falso(respostas)
    return doepe.Cliente(intervalo=0, cache=False, _buscar=falso, **kw), falso


def amostra(nome):
    return (AMOSTRAS / nome).read_bytes()


@pytest.mark.skipif(
    not (RAIZ / "spec" / "api.json").exists(), reason="fora do repositório completo"
)
def test_spec_do_pacote_igual_a_fonte():
    assert SPEC == json.loads((RAIZ / "spec" / "api.json").read_text("utf-8"))


def test_materias_monta_url_e_converte():
    c, falso = cliente({"buscarDiario?": amostra("materias.json")})
    ms = c.materias("2026-12-04", edicao="normal")
    assert falso.urls == [
        "https://diariooficial.cepe.com.br/diariooficial/public/visualizar-diario/"
        "buscarDiario?dataPublicacao=04-12-2026&codigoDiarioOficial=MQ%3D%3D"
    ]
    assert len(ms) == 3
    assert ms[0].data == date(2026, 12, 4) and ms[0].diario == 1
    assert ms[0].titulo and ms[0].subtitulo
    assert ms[1].titulo is None
    assert ms[2].codigo_categoria_pai is None
    assert ms[0].como_dict()["data"] == "2026-12-04"


def test_datas_aceitas():
    c, falso = cliente({"buscarDiario?": b"[]"})
    for d in ("04/12/2026", "04-12-2026", date(2026, 12, 4)):
        assert c.materias(d, edicao="normal") == []
    assert len(set(falso.urls)) == 1
    with pytest.raises(ValueError):
        c.materias("ontem")


def test_extra_usa_endpoint_e_formatos_proprios():
    c, falso = cliente({"buscarDiarioExtra?": b"[]"})
    c.materias("2026-12-04", edicao="extra")
    assert len(falso.urls) == 1
    assert "dataPublicacao=04%2F12%2F2026&codigoDiarioOficial=1" in falso.urls[0]
    with pytest.raises(ValueError):
        c.materias("2026-12-04", edicao="outra")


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
    ms = c.materias("2026-12-04")
    assert len(falso.urls) == 2
    assert [m.codigo for m in ms] == [m["codigo"] for m in normal] + [999001]
    assert ms[0].texto and ms[0].extra is False
    assert ms[-1].extra is True
    assert len(c.materias("2026-12-04", edicao="normal")) == 3


def test_limite_429_espera_e_desiste():
    c, falso = cliente({"buscarDiario?": doepe.LimiteExcedido(429, "x")}, espera_limite=0)
    with pytest.raises(doepe.LimiteExcedido):
        c.materias("2026-12-04", edicao="normal")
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
    assert c.existe_edicao("2026-12-04") is True
    assert c.existe_edicao("2026-12-04", extra=True) is False
    assert c.ultima_edicao() == date(2026, 12, 4)
    assert {d["codigo"] for d in c.diarios()} >= {1, 81}
    assert "nome" in c.categorias()[0]
    assert "codigoDiario=1&dataPublicacao=04%2F12%2F2026" in falso.urls[0]


def test_formato_inesperado():
    c, _ = cliente({"buscarDiario?": b'{"erro": 1}'})
    with pytest.raises(doepe.FormatoInesperado):
        c.materias("2026-12-04", edicao="normal")
    c, _ = cliente({"buscarDiario?": b'[{"codigo": 1}]'})
    with pytest.raises(doepe.FormatoInesperado):
        c.materias("2026-12-04", edicao="normal")
    c, _ = cliente({"buscarDiario?": b"<html>"})
    with pytest.raises(doepe.FormatoInesperado):
        c.materias("2026-12-04", edicao="normal")


def test_bloqueio_nao_repete():
    c, falso = cliente({"buscarDiario?": doepe.Bloqueado(403, "x")})
    with pytest.raises(doepe.Bloqueado):
        c.materias("2026-12-04", edicao="normal")
    assert len(falso.urls) == 1


def test_cache_so_para_dias_passados(tmp_path):
    falso = Falso({"buscarDiario?": amostra("materias.json")})
    c = doepe.Cliente(intervalo=0, cache=tmp_path, _buscar=falso)
    assert len(c.materias("2023-03-15", edicao="normal")) == 3
    assert len(c.materias("2023-03-15", edicao="normal")) == 3
    assert len(falso.urls) == 1
    assert (tmp_path / "1" / "2023-03-15.json").exists()
    c.materias(date.today(), edicao="normal")
    c.materias(date.today(), edicao="normal")
    assert len(falso.urls) == 3


def test_urls_de_arquivo():
    c, _ = cliente({})
    base = "https://cepebr-prod.s3.sa-east-1.amazonaws.com/1/"
    assert c.url_pdf("2026-12-04") == base + "arquivos/resumoDiario/2026-12-04/2026-12-04.pdf"
    assert c.url_pdf("2026-12-04", extra=True).endswith("/2026-12-04/2026-12-04E.pdf")
    assert c.url_capa("2026-12-04") == base + "capas/2026-12-04.png"


def test_baixar_pdf(tmp_path):
    c, _ = cliente({"resumoDiario": b"%PDF-1.4"})
    arq = c.baixar_pdf("2026-12-04", tmp_path)
    assert arq.name == "2026-12-04.pdf" and arq.read_bytes() == b"%PDF-1.4"


def test_filtrar_ignora_acento_e_caixa():
    c, _ = cliente({"buscarDiario?": amostra("materias.json")})
    ms = c.materias("2026-12-04", edicao="normal")
    assert len(doepe.filtrar(ms, categoria="publicacoes municipais")) == 1
    assert len(doepe.filtrar(ms, categoria="FAZENDA")) == 1
    assert doepe.filtrar(ms, texto="termo que nao existe xyz") == []
    palavra = ms[1].texto.split()[0]
    assert ms[1] in doepe.filtrar(ms, texto=["xyz-nada", palavra.upper()])


def test_cota_registrada_e_aviso_no_fim(caplog):
    cab = {"x-ratelimit-limit": "100", "x-ratelimit-remaining": "7"}
    c, _ = cliente({"existeDiarioHome": (b"true", cab)})
    with caplog.at_level("WARNING", logger="doepe"):
        assert c.cota == {}
        c.existe_edicao("2026-12-04")
        c.existe_edicao("2026-12-04")
    assert c.cota["existeDiarioHome"]["limite"] == 100
    assert c.cota["existeDiarioHome"]["restante"] == 7
    assert [r.message for r in caplog.records] == [
        "restam 7 requisições na cota do site para existeDiarioHome"
    ]


def test_espera_longa_demais_desiste_sem_dormir():
    erro = doepe.LimiteExcedido(429, "x", retry_after=5000, cabecalhos={"x-ratelimit-remaining": "0"})
    c, falso = cliente({"buscarDiario?": erro})
    with pytest.raises(doepe.LimiteExcedido) as e:
        c.materias("2026-12-04", edicao="normal")
    assert len(falso.urls) == 1 and e.value.retry_after == 5000
    assert c.cota["buscarDiario"]["restante"] == 0


def test_limpar_cache(tmp_path):
    falso = Falso({"buscarDiario?": amostra("materias.json")})
    c = doepe.Cliente(intervalo=0, cache=tmp_path, _buscar=falso)
    c.materias("2023-03-15", edicao="normal")
    c.materias("2024-03-15", edicao="normal")
    assert c.limpar_cache(antes_de="2024-01-01") == 1
    assert (tmp_path / "1" / "2024-03-15.json").exists()
    assert c.limpar_cache() == 1
    assert doepe.Cliente(cache=False).limpar_cache() == 0
