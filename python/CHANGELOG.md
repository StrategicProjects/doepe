# Changelog

## 0.1.1

- Hortênsia Nunes Braz de Oliveira joins the authors. No change in the code.

## 0.1.0

- First release.
- `Client.items()` and `Client.items_range()`: items of a day or of a date range, from
  the regular and the extra edition.
- `filter_items()`: filter by term and by category, ignoring case and accents.
- `edition_exists()`, `last_edition()`, `categories()` and `gazettes()`.
- `pdf_url()`, `cover_url()` and `download_pdf()`.
- Paced requests, automatic wait when the site quota runs out (`Client.quota`), a disk
  cache (`clear_cache()`) and messages through `logging`.
- A Portuguese alias for every public name (`Cliente`, `materias()`, `filtrar()`...).
