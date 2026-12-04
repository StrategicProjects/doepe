# Primeiros passos

Os exemplos dependem da rede e gastam a cota de requisições do site.

## As matérias de um dia

```python
import doepe

c = doepe.Cliente()
materias = c.materias("2026-12-04")
len(materias)
materias[0]
```

Cada item é uma `Materia`:

| Campo | Conteúdo |
|---|---|
| `codigo` | identificador da matéria no sistema do diário |
| `data` | data da edição (`datetime.date`) |
| `diario` | código do diário (1 = Diário Oficial do Estado) |
| `categoria` | caminho da categoria, por exemplo `Secretarias de Estado > Fazenda` |
| `codigo_categoria`, `codigo_categoria_pai` | códigos da categoria e da categoria acima dela |
| `titulo`, `subtitulo` | quando a matéria tem; senão `None` |
| `texto` | texto completo |
| `resumo` | começo do texto |
| `extra` | `True` se a matéria veio da consulta da edição extra |

A data pode ser um `date` ou texto em `"AAAA-MM-DD"` ou `"DD/MM/AAAA"`. Dia sem edição
devolve lista vazia, não erro.

## Edição normal e edição extra

Por padrão vêm as duas edições do dia, sem repetir matéria. Para pedir só uma:

```python
c.materias("2026-12-04", edicao="normal")
c.materias("2026-11-15", edicao="extra")
```

`edicao="todas"` custa duas requisições por dia ainda não guardado em cache; `"normal"`
ou `"extra"` custam uma.

## Filtrar

`filtrar()` procura termos no título e no texto e trechos no nome da categoria. A
comparação ignora maiúsculas e acentos.

```python
doepe.filtrar(materias, texto=["condepe", "fidem"])
doepe.filtrar(materias, categoria="governo do estado")
doepe.filtrar(materias, texto="exonerar", categoria="governo do estado")
```

## Para uma tabela

O pacote não depende de pandas, mas a conversão é direta:

```python
import pandas as pd

tabela = pd.DataFrame(m.como_dict() for m in materias)
```

## Um período

```python
for m in c.materias_periodo("2026-11-30", "2026-12-04"):
    print(m.data, m.categoria)
```

`materias_periodo()` é um gerador: as edições são pedidas à medida que o laço avança.
Antes de pedir um período longo, leia a página sobre cota e cache.

## Há edição? Qual foi a última?

```python
c.existe_edicao("2026-12-04")
c.existe_edicao("2026-11-15", extra=True)
c.ultima_edicao()
```

## Categorias e diários

```python
c.categorias()
c.diarios()
```

O sistema hospeda outros diários além do estadual. O pacote foi conferido só com o
diário `1`.

## O PDF da edição

```python
c.url_pdf("2026-12-04")
c.url_capa("2026-12-04")
c.baixar_pdf("2026-12-04", "/tmp")
```

## Limites conhecidos

- A versão eletrônica começa em 2019, e os primeiros meses podem estar incompletos.
- Tabelas chegam achatadas no texto.
- As matérias trazem nomes de pessoas. São atos públicos, mas quem montar uma base
  consultável por pessoa responde pela finalidade desse uso.

## Nomes em inglês e apelidos em português

O pacote tem nomes em inglês e um apelido em português para cada um. Estas páginas usam
os apelidos; a [referência](referencia.md) descreve os nomes em inglês. Os campos de cada
matéria (`categoria`, `titulo`, `texto`...) seguem a fonte e ficam em português.

| Inglês | Português |
|---|---|
| `Client` | `Cliente` |
| `Client.items()` | `Cliente.materias()` |
| `Client.items_range()` | `Cliente.materias_periodo()` |
| `filter_items()` | `filtrar()` |
| `edition_exists()` | `existe_edicao()` |
| `last_edition()` | `ultima_edicao()` |
| `categories()` | `categorias()` |
| `gazettes()` | `diarios()` |
| `pdf_url()`, `cover_url()` | `url_pdf()`, `url_capa()` |
| `download_pdf()` | `baixar_pdf()` |
| `quota` | `cota` |
| `clear_cache()` | `limpar_cache()` |
| `Item`, `Item.as_dict()` | `Materia`, `Materia.como_dict()` |
| `RateLimited`, `Blocked`, `UnexpectedFormat` | `LimiteExcedido`, `Bloqueado`, `FormatoInesperado` |

Os argumentos acompanham a língua: `Client().items(date, gazette, edition="regular")` e
`Cliente().materias(data, diario, edicao="normal")`.
