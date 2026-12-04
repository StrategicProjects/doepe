<img src="logos/logo-r.svg" align="right" height="120" alt="" />
<img src="logos/logo-python.svg" align="right" height="120" alt="" />

# doepe

Clientes finos, **não oficiais**, da consulta pública do Diário Oficial do Estado de
Pernambuco (`diariooficial.cepe.com.br`), em Python e em R. Devolvem as matérias de uma
edição já em texto, sem leitura de PDF.

> **Aviso.** Os dados são da [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/),
> responsável pelo [Diário Oficial do Estado](https://diariooficial.cepe.com.br/diariooficialweb/).
> Este pacote apenas consulta o serviço público do diário; não é oficial, não tem vínculo
> com a CEPE e não altera nem substitui a publicação original, que é a fonte válida.

A API usada é interna do site: não tem contrato nem garantia e pode mudar ou ser fechada
sem aviso.

## Python

```python
import doepe

c = doepe.Cliente()
materias = c.materias("2026-12-04")            # lista de Materia (edição normal + extra)
doepe.filtrar(materias, texto=["condepe", "fidem"])
doepe.filtrar(materias, categoria="governo do estado")

c.existe_edicao("2026-12-04")                  # True / False
c.ultima_edicao()                              # date
c.url_pdf("2026-12-04")                        # endereço do PDF da edição
for m in c.materias_periodo("2026-12-01", "2026-12-04"):
    ...
```

Sem dependências além da biblioteca padrão. Instalação: `pip install doepe` (depois de publicado) ou `pip install ./python`.
Documentação: <https://strategicprojects.github.io/doepe/python/>.

## R

```r
library(doepe)

m <- doe_materias("2026-12-04")                # tibble (edição normal + extra)
doe_filtrar(m, texto = c("condepe", "fidem"))
doe_filtrar(m, categoria = "governo do estado")

doe_existe_edicao("2026-12-04")
doe_ultima_edicao()
doe_url_pdf("2026-12-04")
doe_materias_periodo("2026-12-01", "2026-12-04")
```

Instalação: `remotes::install_github("StrategicProjects/doepe", subdir = "r")`.
Documentação: <https://strategicprojects.github.io/doepe/r/>.

## Comportamento comum

- **Ritmo:** uma requisição a cada 2 segundos (`Cliente(intervalo=)` /
  `options(doepe.intervalo=)`).
- **Cota do site:** cada endereço tem a sua cota por janela, informada nos cabeçalhos
  `x-ratelimit-*`: vimos 50 para a consulta de matérias e 100 para as demais. Esgotada, o
  site responde 429 e manda esperar (vimos 15 minutos). O cliente espera o tempo pedido e
  continua, até 3 vezes e até o teto de 30 minutos por espera (`espera_maxima` /
  `options(doepe.espera_maxima=)`); acima disso, dá erro. O saldo fica em `Cliente.cota` /
  `doe_cota()`. Uma carga histórica longa leva dias: planeje em lotes e conte com o cache.
- **Requisições no R:** tudo pelo `httr2`: `req_throttle()` dá o ritmo e `req_retry()`
  repete 5xx e 429.
- **Mensagens:** no R saem pelo pacote cli (`options(doepe.quiet = TRUE)` silencia); no
  Python, pelo `logging` padrão, registrador `"doepe"`
  (`logging.basicConfig(level=logging.INFO)` para vê-las).
- **Edições:** por padrão vêm a edição normal e a extra do dia, sem repetir matéria; a
  coluna/campo `extra` diz de qual consulta veio. `edicao="normal"` ou `"extra"` traz só
  uma e custa uma requisição em vez de duas.
- **Cache em disco:** edições de dias anteriores a hoje são guardadas e não são pedidas de
  novo (`Cliente(cache=False)` / `options(doepe.cache = FALSE)` desliga).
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
