<img src="https://raw.githubusercontent.com/StrategicProjects/doepe/main/logos/logo-python.svg" align="right" height="139" alt="" />

# doepe

[![PyPI](https://img.shields.io/pypi/v/doepe.svg)](https://pypi.org/project/doepe/) [![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.24836010.svg)](https://doi.org/10.5281/zenodo.24836010)

An **unofficial** client for the public search of the Official Gazette of the State of
Pernambuco, Brazil (*Diário Oficial do Estado de Pernambuco*). It returns the items
published in an edition as plain text, with no PDF parsing, and has no dependencies
beyond the standard library.

> **Disclaimer.** The data belong to
> [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/), publisher of the
> [Official Gazette of the State](https://diariooficial.cepe.com.br/diariooficialweb/).
> This package only queries the public service of the gazette; it is not official, it is
> not affiliated with CEPE and it neither changes nor replaces the original publication,
> which is the valid source.

The service used is internal to the gazette's website: it has no contract or guarantee
and may change without notice.

Documentation (in Portuguese): <https://strategicprojects.github.io/doepe/python/>.
Using R? There is a package with the same name and the same queries:
[doepe for R](https://strategicprojects.github.io/doepe/r/).

## Installation

```sh
pip install doepe
```

## Usage

```python
import doepe

c = doepe.Client()
items = c.items("2026-12-04")                # list of Item (regular + extra edition)

doepe.filter_items(items, text=["condepe", "fidem"])
doepe.filter_items(items, category="governo do estado")

c.edition_exists("2026-12-04")               # True / False
c.last_edition()                             # date
c.pdf_url("2026-12-04")                      # address of the edition's PDF

for m in c.items_range("2026-12-01", "2026-12-04"):
    print(m.data, m.categoria, m.titulo)
```

Every public name has a Portuguese alias, so a script can stay in one language:

```python
c = doepe.Cliente()
materias = c.materias("2026-12-04")
doepe.filtrar(materias, texto=["condepe", "fidem"])
c.existe_edicao("2026-12-04")
```

Each `Item` has `codigo`, `data`, `diario`, `categoria`, `codigo_categoria`,
`codigo_categoria_pai`, `titulo`, `subtitulo`, `texto`, `resumo` and `extra`. Field names
follow the source and are in Portuguese. `m.as_dict()` returns a dictionary, ready for
`pandas.DataFrame`.

## What the package takes care of

- **Pacing and quota.** One request every 2 seconds. The site limits the number of
  queries per time window; when the quota runs out, the client waits for the time
  requested and carries on. `Client.quota` holds the balance.
- **Cache.** Editions of past days are stored on disk (`~/.cache/doepe`) and are not
  requested again. `Client(cache=False)` turns it off; `clear_cache()` removes it.
- **Format.** If the site changes its response, `UnexpectedFormat` says so instead of
  returning wrong data.
- **Messages.** Through the standard `logging` module, logger `"doepe"`.

## Known limits

- The electronic version starts in 2019.
- Tables arrive flattened into the text.
- Only gazette `1` (Official Gazette of the State) was checked.
- The items carry names of people; the use of these data is the responsibility of
  whoever processes them.

MIT licence.
