# doepe 0.1.0

* Primeira versão.
* `doe_materias()` e `doe_materias_periodo()`: matérias de um dia ou de um
  período, da edição normal e da extra.
* `doe_filtrar()`: filtro por termo e por categoria, sem distinguir acentos e
  maiúsculas.
* `doe_existe_edicao()`, `doe_ultima_edicao()`, `doe_categorias()` e
  `doe_diarios()`.
* `doe_url_pdf()`, `doe_url_capa()` e `doe_baixar_pdf()`.
* Ritmo entre requisições, espera automática quando a cota do site acaba
  (`doe_cota()`) e cache em disco (`doe_cache_dir()`, `doe_cache_limpar()`).
