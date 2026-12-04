# Mudanças

## 0.1.0

- Primeira versão.
- `Cliente.materias()` e `Cliente.materias_periodo()`: matérias de um dia ou de um
  período, da edição normal e da extra.
- `filtrar()`: filtro por termo e por categoria, sem distinguir acentos e maiúsculas.
- `existe_edicao()`, `ultima_edicao()`, `categorias()` e `diarios()`.
- `url_pdf()`, `url_capa()` e `baixar_pdf()`.
- Ritmo entre requisições, espera automática quando a cota do site acaba
  (`Cliente.cota`), cache em disco (`limpar_cache()`) e mensagens pelo `logging`.
