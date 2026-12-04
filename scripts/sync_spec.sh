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
