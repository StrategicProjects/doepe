# Monitorar o diário: três exemplos

O pacote baixa e filtra; a interpretação do texto fica com quem usa. Estes exemplos
mostram o caminho para três usos comuns.

## 1. Menções a um órgão

Uma rotina diária que guarda as matérias em que um órgão é citado:

```python
import doepe

c = doepe.Cliente()
materias = c.materias(c.ultima_edicao())
citacoes = doepe.filtrar(materias, texto=["condepe", "fidem"])

for m in citacoes:
    print(m.data, m.categoria, m.titulo)
```

O filtro ignora acentos e maiúsculas, então `"condepe"` casa com `"CONDEPE/FIDEM"`.

## 2. Nomeações e exonerações

Os atos da governadora saem numa matéria da categoria `Governo do Estado`, num bloco em
que cada ato é numerado (`Nº 6292 - Exonerar ...`). Separar os atos é um corte de texto:

```python
import re
from collections import Counter

gov = doepe.filtrar(materias, categoria="governo do estado")

atos = []
for m in gov:
    atos += [a for a in re.split(r"(?=Nº \d+ - )", m.texto) if re.match(r"Nº \d+ - ", a)]

verbo = [re.match(r"Nº \d+ - (\w+)", a).group(1) for a in atos]
Counter(verbo)

[a for a, v in zip(atos, verbo) if v in ("Nomear", "Exonerar")]
```

Três cuidados:

- Atos de cargo em comissão seguem um padrão fixo. Atos de concurso trazem listas de
  aprovados que eram tabelas e chegam achatadas no texto.
- Funções gratificadas saem em portarias das secretarias, com os verbos "designar" e
  "dispensar", fora da matéria da governadora.
- A data da edição não é a data do ato: muitos trazem "com efeito retroativo a ...".

## 3. Atos normativos de um tema

```python
periodo = c.materias_periodo("2026-11-01", "2026-11-30", edicao="normal")
gov = doepe.filtrar(periodo, categoria="governo do estado")
icms = doepe.filtrar(gov, texto=["icms", "benefício fiscal", "crédito suplementar"])

for m in icms:
    print(m.data, m.resumo)
```

Para períodos longos, veja a página sobre cota e cache.

## Dados pessoais

As matérias trazem nomes, matrículas e às vezes CPF. São atos públicos, e estatísticas
agregadas (por órgão, por cargo, por período) têm pouco risco. Uma base consultável pelo
nome da pessoa pede finalidade declarada e cuidado com a Lei Geral de Proteção de Dados.
