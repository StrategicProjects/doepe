# doepe

Cliente **não oficial** da consulta pública do Diário Oficial do Estado de Pernambuco, em
Python. Devolve as matérias de uma edição já em texto, sem leitura de PDF, e não tem
dependências além da biblioteca padrão.

!!! warning "Aviso"
    Os dados são da [Companhia Editora de Pernambuco (CEPE)](https://www.cepe.com.br/),
    responsável pelo [Diário Oficial do Estado](https://diariooficial.cepe.com.br/diariooficialweb/).
    Este pacote apenas consulta o serviço público do diário; não é oficial, não tem vínculo
    com a CEPE e não altera nem substitui a publicação original, que é a fonte válida.

A consulta usada é interna do site do diário: não tem contrato nem garantia e pode mudar
sem aviso.

## Instalação

```sh
pip install doepe
```

## Em três linhas

```python
import doepe

materias = doepe.Cliente().materias("2026-12-04")
doepe.filtrar(materias, texto=["condepe", "fidem"])
```

Os nomes do pacote são em inglês (`Client().items(...)`), e cada um tem um apelido em
português, usado nestas páginas. Veja a tabela em [Primeiros passos](uso.md).

## O que o pacote cuida

- **Ritmo e cota.** Uma requisição a cada 2 segundos; quando a cota do site acaba, o
  cliente espera o tempo pedido e continua.
- **Cache.** Edições de dias anteriores ficam em disco e não são pedidas de novo.
- **Formato.** Se o site mudar a resposta, o erro diz isso em vez de devolver dados errados.
- **Mensagens.** Pelo `logging` padrão.

![Fluxo de uma consulta: cache, ritmo, site, validação e resultado.](assets/funcionamento.svg){ .diagrama }

Usa R? Há um pacote com o mesmo nome e as mesmas consultas:
[doepe para R](https://strategicprojects.github.io/doepe/r/).
