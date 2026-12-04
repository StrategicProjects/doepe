# doepe (development version)

* Hortênsia Nunes Braz de Oliveira joins the authors.

# doepe 0.1.0

* First release.
* `doe_items()` and `doe_items_range()`: items of a day or of a date range,
  from the regular and the extra edition.
* `doe_filter()`: filter by term and by category, ignoring case and accents.
* `doe_edition_exists()`, `doe_last_edition()`, `doe_categories()` and
  `doe_gazettes()`.
* `doe_pdf_url()`, `doe_cover_url()` and `doe_download_pdf()`.
* Paced requests, automatic wait when the site quota runs out (`doe_quota()`)
  and a disk cache (`doe_cache_dir()`, `doe_cache_clear()`).
* A Portuguese alias for every function (`doe_materias()`, `doe_filtrar()`...).
