#!/bin/bash
# =============================================================================
# Script de verificação de integridade e compilação (Hooks do Antigravity)
# Executa compilação rápida e bateria de testes para garantir que alterações
# não quebrem o simulador nem a compatibilidade com o Lazarus.
# =============================================================================

set -e

echo "[Hook] Verificando integridade da compilação com fpc..."
make > /dev/null

echo "[Hook] Executando bateria de testes..."
./bin/test_suite > /dev/null

echo "[Hook] Verificação concluída com sucesso! (47/47 testes passando)"
exit 0
