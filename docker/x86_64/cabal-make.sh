#!/bin/bash
# Run cabal exactly as the Makefile's $(CABAL) does (same flags, so build hashes match `make`).
# Usage: cabal-make build glean:lib:schema
set -euo pipefail
cd /glean-code
cmd=$(make -s --no-print-directory --eval 'print-cabal: ; @echo $(CABAL)' print-cabal)
eval "$cmd" '"$@"'
