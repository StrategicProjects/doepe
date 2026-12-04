<img src="https://raw.githubusercontent.com/StrategicProjects/doepe/main/logos/logo-python.svg" align="right" height="139" alt="" />

# doepe

Cliente **não oficial** da consulta pública do Diário Oficial do Estado de Pernambuco.
Devolve as matérias de uma edição já em texto, sem leitura de PDF, e não tem dependências
além da biblioteca padrão.

> **Aviso.** Os dados são da [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/),
> responsável pelo [Diário Oficial do Estado](https://diariooficial.cepe.com.br/diariooficialweb/).
> Este pacote apenas consulta o serviço público do diário; não é oficial, não tem vínculo
> com a CEPE e não altera nem substitui a publicação original, que é a fonte válida.

A consulta usada é interna do site do diário: não tem contrato nem garantia e pode mudar
sem aviso.

Documentação: <https://strategicprojects.github.io/doepe/python/>. Usa R? Há um pacote com
o mesmo nome e as mesmas consultas:
[doepe para R](https://strategicprojects.github.io/doepe/r/).

## Instalação

```sh
pip install doepe
```

## Uso

```python
import doepe

c = doepe.Cliente()
materias = c.materias("2026-12-04")          # lista de Materia (edição normal + extra)

doepe.filtrar(materias, texto=["condepe", "fidem"])
doepe.filtrar(materias, categoria="governo do estado")

c.existe_edicao("2026-12-04")                # True / False
c.ultima_edicao()                            # date
c.url_pdf("2026-12-04")                      # endereço do PDF da edição

for m in c.materias_periodo("2026-12-01", "2026-12-04"):
    print(m.data, m.categoria, m.titulo)
```

Cada `Materia` tem `codigo`, `data`, `diario`, `categoria`, `codigo_categoria`,
`codigo_categoria_pai`, `titulo`, `subtitulo`, `texto`, `resumo` e `extra`.
`m.como_dict()` devolve um dicionário, pronto para `pandas.DataFrame`.

## O que o pacote cuida

- **Ritmo e cota.** Uma requisição a cada 2 segundos. O site limita o número de consultas
  por janela; quando a cota acaba, o cliente espera o tempo pedido e continua.
  `Cliente.cota` guarda o saldo.
- **Cache.** Edições de dias anteriores ficam em disco (`~/.cache/doepe`) e não são
  pedidas de novo. `Cliente(cache=False)` desliga; `limpar_cache()` apaga.
- **Formato.** Se o site mudar a resposta, o erro `FormatoInesperado` diz isso em vez de
  devolver dados errados.
- **Mensagens.** Pelo `logging` padrão, registrador `"doepe"`.

## Limites conhecidos

- A versão eletrônica começa em 2019.
- Tabelas chegam achatadas no texto.
- Só o diário `1` (Diário Oficial do Estado) foi conferido.
- As matérias trazem nomes de pessoas; o uso desses dados é responsabilidade de quem os
  trata.

Licença MIT.
