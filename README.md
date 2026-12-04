<img src="logos/logo-r.svg" align="right" height="120" alt="" />
<img src="logos/logo-python.svg" align="right" height="120" alt="" />

# doepe

[![PyPI](https://img.shields.io/pypi/v/doepe.svg)](https://pypi.org/project/doepe/) [![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.24836010.svg)](https://doi.org/10.5281/zenodo.24836010)

Clientes finos, **não oficiais**, da consulta pública do Diário Oficial do Estado de
Pernambuco (`diariooficial.cepe.com.br`), em Python e em R. Devolvem as matérias de uma
edição já em texto, sem leitura de PDF.

> **Aviso.** Os dados são da [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/),
> responsável pelo [Diário Oficial do Estado](https://diariooficial.cepe.com.br/diariooficialweb/).
> Este pacote apenas consulta o serviço público do diário; não é oficial, não tem vínculo
> com a CEPE e não altera nem substitui a publicação original, que é a fonte válida.

A API usada é interna do site: não tem contrato nem garantia e pode mudar ou ser fechada
sem aviso.

Os nomes das funções são em inglês, e cada uma tem um apelido em português; as colunas dos
dados seguem a fonte e ficam em português.

## Python

```python
import doepe

c = doepe.Client()
items = c.items("2026-12-04")                  # lista de Item (edição normal + extra)
doepe.filter_items(items, text=["condepe", "fidem"])
doepe.filter_items(items, category="governo do estado")

c.edition_exists("2026-12-04")                 # True / False
c.last_edition()                               # date
c.pdf_url("2026-12-04")                        # endereço do PDF da edição

# os mesmos, pelos apelidos em português
c = doepe.Cliente()
materias = c.materias("2026-12-04")
doepe.filtrar(materias, texto=["condepe", "fidem"])
```

Sem dependências além da biblioteca padrão. Instalação: `pip install doepe`.
Documentação: <https://strategicprojects.github.io/doepe/python/>.

## R

```r
library(doepe)

items <- doe_items("2026-12-04")               # tibble (edição normal + extra)
doe_filter(items, text = c("condepe", "fidem"))
doe_filter(items, category = "governo do estado")

doe_edition_exists("2026-12-04")
doe_last_edition()
doe_pdf_url("2026-12-04")

# os mesmos, pelos apelidos em português
materias <- doe_materias("2026-12-04")
doe_filtrar(materias, texto = c("condepe", "fidem"))
```

Instalação: `remotes::install_github("StrategicProjects/doepe", subdir = "r")`.
Documentação: <https://strategicprojects.github.io/doepe/r/>.

## Comportamento comum

- **Ritmo:** uma requisição a cada 2 segundos (`Client(interval=)` /
  `options(doepe.interval=)`).
- **Cota do site:** cada endereço tem a sua cota por janela, informada nos cabeçalhos
  `x-ratelimit-*`: vimos saldo de 50 para a consulta de matérias e de 100 para as demais, e cada consulta
  descontou 2 (cerca de 25 e 50 consultas por janela). Esgotada, o
  site responde 429 e manda esperar (vimos 15 minutos). O cliente espera o tempo pedido e
  continua, até 3 vezes e até o teto de 30 minutos por espera (`max_wait` /
  `options(doepe.max_wait=)`); acima disso, dá erro. O saldo fica em `Client.quota` /
  `doe_quota()`. Uma carga histórica longa leva dias: planeje em lotes e conte com o cache.
- **Requisições no R:** tudo pelo `httr2`: `req_throttle()` dá o ritmo e `req_retry()`
  repete 5xx e 429.
- **Mensagens:** no R saem pelo pacote cli (`options(doepe.quiet = TRUE)` silencia); no
  Python, pelo `logging` padrão, registrador `"doepe"`
  (`logging.basicConfig(level=logging.INFO)` para vê-las).
- **Edições:** por padrão vêm a edição normal e a extra do dia, sem repetir matéria; a
  coluna/campo `extra` diz de qual consulta veio. `edition="regular"` ou `"extra"` traz só
  uma e custa uma requisição em vez de duas.
- **Cache em disco:** edições de dias anteriores a hoje são guardadas e não são pedidas de
  novo (`Client(cache=False)` / `options(doepe.cache = FALSE)` desliga).
- **Bloqueio (403):** vira erro próprio e não é repetido. Não tente contornar.
- **Formato inesperado:** se a resposta não tiver os campos esperados, o erro diz isso em
  vez de devolver dados errados.
- **Dia sem edição:** devolve vazio, não erro.

## Limites conhecidos

- A versão eletrônica começa em 2019, e os primeiros meses podem estar incompletos.
- Tabelas chegam achatadas no texto (o campo HTML da API vem vazio).
- Edição extra: conferida em um dia só com extra (15/11/2026), em que a consulta normal já
  trouxe a matéria com texto e a consulta extra a repetiu sem texto. Falta conferir um dia
  com as duas edições; se nele a matéria extra vier só pela consulta extra, o texto pode
  chegar vazio (o conteúdo fica no PDF).
- Só o diário `1` (Diário Oficial do Estado) foi conferido.
- As matérias trazem nomes de pessoas. São atos públicos, mas quem montar base
  consultável por pessoa responde pela finalidade (LGPD).

## Organização

![Arquitetura: um contrato comum lido pelos dois pacotes.](diagramas/arquitetura.svg)

```
spec/api.json      contrato da API: endereços, formato de cada parâmetro, campos esperados
spec/fixtures/     amostras reais (texto truncado) usadas nos testes dos dois pacotes
python/            pacote Python (site em mkdocs: python/docs)
r/                 pacote R (site em pkgdown, vinhetas em r/vignettes)
logos/             logos hexagonais em SVG
diagramas/         diagramas em pic (fonte) e SVG
site-raiz/         página de entrada do site
scripts/sync_spec.sh   copia contrato, amostras, logos e diagramas para dentro dos pacotes
```

Os diagramas são gerados com `rpic --prelude theme=<editorial-light.pic> --svg`.

`spec/api.json` é a fonte única. Se o site mudar um endereço ou um formato de parâmetro,
edite esse arquivo, rode `scripts/sync_spec.sh` e os dois pacotes acompanham; um teste do
Python falha se a cópia estiver defasada.

Como publicar no PyPI e no CRAN: [PUBLICAR.md](PUBLICAR.md).

Testes (sem rede):

```sh
cd python && uv run --with pytest --with-editable . pytest
cd r && Rscript -e 'devtools::test()'
```

## Como citar

Leite, A., Wasiliew, M., Vasconcelos, H., Amorim, C., Bezerra, D., & Nascimento Barreto, J.
*doepe: clients for the public search of the Official Gazette of Pernambuco in R and
Python*. Zenodo. <https://doi.org/10.5281/zenodo.24836010>

O DOI acima aponta sempre para a versão mais recente; os metadados estão em `CITATION.cff`.
