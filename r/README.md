# doepe <img src="man/figures/logo.svg" align="right" height="139" alt="" />

Cliente **não oficial** da consulta pública do Diário Oficial do Estado de
Pernambuco. Devolve as matérias de uma edição já em texto, sem leitura de PDF.

> **Aviso.** Os dados são da [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/),
> responsável pelo [Diário Oficial do Estado](https://diariooficial.cepe.com.br/diariooficialweb/).
> Este pacote apenas consulta o serviço público do diário; não é oficial, não tem vínculo
> com a CEPE e não altera nem substitui a publicação original, que é a fonte válida.

A consulta usada é interna do site do diário: não tem contrato nem garantia e
pode mudar sem aviso.

> Usa Python? Há um pacote com o mesmo nome e as mesmas consultas:
> [documentação do doepe para Python](https://strategicprojects.github.io/doepe/python/).

## Instalação

```r
# install.packages("remotes")
remotes::install_github("StrategicProjects/doepe", subdir = "r")
```

## Uso

```r
library(doepe)

m <- doe_materias("2026-12-04")            # tibble, uma linha por matéria
doe_filtrar(m, texto = c("condepe", "fidem"))
doe_filtrar(m, categoria = "governo do estado")

doe_existe_edicao("2026-12-04")
doe_ultima_edicao()
doe_materias_periodo("2026-12-01", "2026-12-04")
doe_url_pdf("2026-12-04")
```

## O que o pacote cuida

- **Ritmo e cota.** Uma requisição a cada 2 segundos. O site limita o número
  de consultas por janela; quando a cota acaba, o pacote espera o tempo pedido
  e continua. `doe_cota()` mostra o saldo.
- **Cache.** Edições de dias anteriores ficam em disco e não são pedidas de novo.
- **Formato.** Se o site mudar a resposta, o erro diz isso em vez de devolver
  dados errados.
- **Mensagens.** Avisos e progresso pelo pacote cli; `options(doepe.quiet = TRUE)` silencia.

## Como funciona

<img src="man/figures/funcionamento.svg" alt="Fluxo de uma consulta: cache, ritmo, site, validação e resultado." width="100%" />

## Limites conhecidos

- A versão eletrônica começa em 2019.
- Tabelas chegam achatadas no texto.
- Só o diário `1` (Diário Oficial do Estado) foi conferido.
- As matérias trazem nomes de pessoas; o uso desses dados é responsabilidade
  de quem os trata.
