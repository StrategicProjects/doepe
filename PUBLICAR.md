# Como publicar

## Pacote Python no PyPI

A publicação é feita pelo fluxo `.github/workflows/pypi.yml`, por *Trusted Publishing*: o
PyPI confia no GitHub, e não há senha nem token guardado em lugar nenhum.

### Uma vez só: cadastrar o publicador no PyPI

O nome `doepe` ainda não existe no PyPI, então o cadastro é de um publicador pendente
(*pending publisher*).

1. Entre em <https://pypi.org/manage/account/publishing/> com a conta que será dona do
   projeto.
2. Em "Add a new pending publisher", aba **GitHub**, preencha:

   | Campo | Valor |
   |---|---|
   | PyPI Project Name | `doepe` |
   | Owner | `StrategicProjects` |
   | Repository name | `doepe` |
   | Workflow name | `pypi.yml` |
   | Environment name | `pypi` |

3. Salve. O projeto é criado no PyPI na primeira publicação.

O ambiente `pypi` já existe no repositório do GitHub. Quem quiser uma trava a mais pode
exigir aprovação manual nele (Settings → Environments → pypi → Required reviewers).

### A cada versão

1. Atualize a versão em `python/pyproject.toml` e em `python/src/doepe/__init__.py`
   (`__version__`), e descreva as mudanças em `python/CHANGELOG.md`.
2. Envie ao `main` e espere o fluxo "Testes" passar.
3. Crie a release com a etiqueta `python-v` seguida da versão:

   ```sh
   gh release create python-v0.1.0 --title "doepe (Python) 0.1.0" --notes-file python/CHANGELOG.md
   ```

4. O fluxo "PyPI" roda os testes, confere que a etiqueta bate com a versão, constrói e
   publica. Acompanhe com `gh run watch`.
5. Confira em <https://pypi.org/project/doepe/> e com `pip install doepe`.

Uma versão publicada no PyPI não pode ser substituída: para corrigir, publique outra.

### Ensaio no TestPyPI (opcional)

Para ver a página do projeto antes de publicar de verdade, envie à mão ao TestPyPI com um
token de lá:

```sh
cd python
uv build
uvx twine upload --repository testpypi dist/*
```

### Publicação à mão (alternativa)

Sem o fluxo, com um token de API do PyPI (<https://pypi.org/manage/account/token/>):

```sh
cd python
uv build
uvx twine check dist/*
uvx twine upload dist/*     # usuário: __token__ ; senha: o token
```

## Pacote R no CRAN

```r
setwd("r")
devtools::check(args = "--as-cran")   # 0 erros, 0 avisos
devtools::check_win_devel()           # resposta chega por e-mail ao mantenedor
urlchecker::url_check()
devtools::submit_cran()               # confirma por um link enviado por e-mail
```

As observações ao revisor estão em `r/cran-comments.md`. Depois de aceito, marque a versão:
`gh release create r-v0.1.0 --title "doepe (R) 0.1.0" --notes-file r/NEWS.md`.

## DOI no Zenodo

O repositório está ligado ao Zenodo: cada release do GitHub é arquivada e recebe um DOI. Os
autores e a descrição vêm de `CITATION.cff`. O DOI geral, que sempre aponta para a versão
mais recente, é `10.5281/zenodo.24836010`; a cada release, acrescente o DOI da versão em
`CITATION.cff`. O Zenodo arquiva o repositório inteiro, então as releases `python-v*` e `r-v*`
geram, cada uma, uma versão do mesmo registro.
