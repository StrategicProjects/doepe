# doepe <img src="man/figures/logo.svg" align="right" height="139" alt="" />

<!-- badges: start -->
[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.24836010.svg)](https://doi.org/10.5281/zenodo.24836010)
<!-- badges: end -->

An **unofficial** client for the public search of the Official Gazette of the
State of Pernambuco, Brazil (*Diário Oficial do Estado de Pernambuco*). It
returns the items published in an edition as plain text, with no PDF parsing.

> **Disclaimer.** The data belong to
> [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/), publisher
> of the [Official Gazette of the State](https://diariooficial.cepe.com.br/diariooficialweb/).
> This package only queries the public service of the gazette; it is not
> official, it is not affiliated with CEPE and it neither changes nor replaces
> the original publication, which is the valid source.

The service used is internal to the gazette's website: it has no contract or
guarantee and may change without notice.

> Em português: toda função tem um apelido em português (`doe_materias()`,
> `doe_filtrar()`...), e as vinhetas estão em português.
> Using Python? There is a package with the same name and the same queries:
> [doepe for Python](https://strategicprojects.github.io/doepe/python/).

## Installation

```r
# install.packages("remotes")
remotes::install_github("StrategicProjects/doepe", subdir = "r")
```

## Usage

```r
library(doepe)

items <- doe_items("2026-12-04")           # a tibble, one row per item
doe_filter(items, text = c("condepe", "fidem"))
doe_filter(items, category = "governo do estado")

doe_edition_exists("2026-12-04")
doe_last_edition()
doe_items_range("2026-12-01", "2026-12-04")
doe_pdf_url("2026-12-04")
```

The same, with the Portuguese aliases:

```r
materias <- doe_materias("2026-12-04")
doe_filtrar(materias, texto = c("condepe", "fidem"))
doe_existe_edicao("2026-12-04")
```

Column names of the returned data (`categoria`, `titulo`, `texto`...) follow
the source and are in Portuguese.

## What the package takes care of

- **Pacing and quota.** One request every 2 seconds. The site limits the
  number of queries per time window; when the quota runs out, the package
  waits for the time requested and carries on. `doe_quota()` shows the balance.
- **Cache.** Editions of past days are stored on disk and are not requested
  again.
- **Format.** If the site changes its response, the error says so instead of
  returning wrong data.
- **Messages.** Warnings and progress through the cli package;
  `options(doepe.quiet = TRUE)` silences them.

## How it works

<img src="man/figures/funcionamento.svg" alt="Flow of a query: cache, pacing, site, validation and result." width="100%" />

## Known limits

- The electronic version starts in 2019.
- Tables arrive flattened into the text.
- Only gazette `1` (Official Gazette of the State) was checked.
- The items carry names of people; the use of these data is the
  responsibility of whoever processes them.
