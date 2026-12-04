# Cota do site, cache e funcionamento

## Como uma consulta acontece

![Fluxo de uma consulta de matérias: cache em disco, ritmo, site do diário, validação e resultado.](assets/funcionamento.svg){ .diagrama }

1. **Cache.** Se a edição é de um dia anterior a hoje e já foi baixada, ela é lida do
   disco e nenhuma requisição é feita.
2. **Ritmo.** Caso contrário, a requisição espera a sua vez: uma a cada 2 segundos.
3. **Site.** A resposta chega em JSON. Se a cota acabou, o site responde 429 e diz quanto
   esperar; o cliente espera e tenta de novo.
4. **Validação.** A resposta é conferida contra os campos esperados. Se o site mudou o
   formato, o erro diz isso em vez de devolver dados errados.
5. **Resultado.** As matérias viram uma lista de `Materia`.

## A cota do site

O site permite um número limitado de requisições por janela de tempo, com uma cota
separada para cada tipo de consulta, e informa o saldo em cada resposta. Nos testes de
dezembro de 2026 os limites eram:

| Consulta | Saldo por janela | Consultas possíveis |
|---|---|---|
| matérias (`materias()`) | 50 | 25 |
| existência de edição (`existe_edicao()`) | 100 | 50 |
| última edição (`ultima_edicao()`) | 100 | 50 |

Cada consulta descontou 2 do saldo nas medições que fizemos, por isso o número de
consultas possíveis é a metade do saldo. O tamanho da janela não é informado. Quando a cota acaba, o site pede uma espera; a que
observamos foi de 15 minutos.

`Cliente.cota` guarda o último saldo visto, por endereço consultado:

```python
c = doepe.Cliente()
c.existe_edicao("2026-12-04")
c.cota
# {'existeDiarioHome': {'limit': 100, 'remaining': 98, 'at': datetime(...)}}
```

O cliente avisa (no `logging`) quando restam 10 requisições ou menos. Ao esgotar, ele
espera o tempo pedido pelo site e continua sozinho. Só há erro (`LimiteExcedido`) se a
espera pedida passar do teto ou depois de três tentativas.

## Parâmetros do cliente

Os nomes abaixo são os de `Cliente`; em `Client` eles são `interval`, `max_wait`,
`retry_wait`, `retries` (os demais são iguais).

| Parâmetro | Padrão | Efeito |
|---|---|---|
| `intervalo` | `2.0` | segundos entre requisições |
| `espera_maxima` | `1800` | maior espera aceita, em segundos, quando a cota acaba |
| `espera_limite` | `60` | espera usada quando o site não diz quanto esperar |
| `cache` | `~/.cache/doepe` | `False` desliga; um caminho troca a pasta |
| `tentativas` | `3` | tentativas por requisição |
| `timeout` | `60` | segundos |

## Mensagens

As mensagens saem pelo `logging` padrão, no registrador `"doepe"`: avisos de cota em
`WARNING`, andamento em `INFO`, cada requisição em `DEBUG`.

```python
import logging

logging.basicConfig(level=logging.INFO)
```

## O cache

Só edições de dias anteriores a hoje são guardadas: a edição do dia ainda pode receber
matérias. Cada edição vira um arquivo JSON pequeno.

```python
c.cache                                  # pasta em uso
c.limpar_cache(antes_de="2026-01-01")    # apaga as edições anteriores a 2026
c.limpar_cache()                         # apaga tudo
```

## Cargas históricas

Com cerca de 25 consultas de matérias por janela, uma carga de vários anos leva dias, não horas. O
caminho é pedir o período e deixar o cliente trabalhar: ele pausa quando a cota acaba,
retoma sozinho e não repete o que já está em cache. Se o processo for interrompido, basta
rodar de novo.

```python
c = doepe.Cliente(espera_maxima=3600)
ano = list(c.materias_periodo("2025-01-01", "2025-12-31", edicao="normal"))
```

Pedir só a edição normal corta pela metade o número de consultas. Em um dia conferido que
só teve edição extra (15/11/2026), a consulta normal já trouxe a matéria da extra; ainda
não foi conferido um dia com as duas edições.

## Erros

| Exceção | Quando |
|---|---|
| `LimiteExcedido` | cota esgotada e espera acima do teto; `retry_after` traz a espera pedida |
| `Bloqueado` | o site recusou a requisição (403); não é repetida |
| `FormatoInesperado` | a resposta não tem o formato esperado |
| `ErroHTTP` | outro erro HTTP |

Todas herdam de `ErroDoepe`.

## Arquitetura

![Arquitetura: um contrato comum lido pelos pacotes R e Python, que consultam a API do diário e os arquivos e guardam edições em cache.](assets/arquitetura.svg){ .diagrama }

O pacote Python e o pacote R de mesmo nome leem o mesmo contrato, um arquivo JSON com os
endereços da consulta, o formato de cada parâmetro e os campos esperados em cada resposta.
Quando o site muda um endereço, a correção é feita nesse arquivo e vale para os dois.
