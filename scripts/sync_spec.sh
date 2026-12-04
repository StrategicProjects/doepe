#!/bin/sh
# Copia o contrato da API (fonte única: spec/api.json) para dentro de cada pacote.
# Rode depois de qualquer mudança em spec/api.json.
set -eu
raiz=$(cd "$(dirname "$0")/.." && pwd)
cp "$raiz/spec/api.json" "$raiz/python/src/doepe/api.json"
cp "$raiz/spec/api.json" "$raiz/r/inst/api.json"
echo "api.json copiado para python/src/doepe e r/inst"
mkdir -p "$raiz/r/tests/testthat/fixtures"
cp "$raiz"/spec/fixtures/*.json "$raiz/r/tests/testthat/fixtures/"
echo "amostras copiadas para r/tests/testthat/fixtures"
mkdir -p "$raiz/python/tests/fixtures"
cp "$raiz"/spec/fixtures/*.json "$raiz/python/tests/fixtures/"
# logos e diagramas (fontes em logos/ e diagramas/)
mkdir -p "$raiz/r/man/figures" "$raiz/r/vignettes/figures" "$raiz/python/docs/assets"
cp "$raiz/logos/logo-r.svg" "$raiz/r/man/figures/logo.svg"
cp "$raiz/logos/logo-python.svg" "$raiz/python/docs/assets/logo.svg"
for d in arquitetura funcionamento; do
  cp "$raiz/diagramas/$d.svg" "$raiz/r/man/figures/$d.svg"
  cp "$raiz/diagramas/$d.svg" "$raiz/r/vignettes/figures/$d.svg"
  cp "$raiz/diagramas/$d.svg" "$raiz/python/docs/assets/$d.svg"
done
echo "amostras, logos e diagramas copiados"
