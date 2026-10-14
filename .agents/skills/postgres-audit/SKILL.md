---
name: postgres-audit
description: >-
  Use this skill to inspect, audit, or reset the PostgreSQL database backend (escalonador_sgbd),
  including viewing persistent tables (simulador_dados, simulador_undo_log, simulador_historico_execucoes).
---

# Auditoria e Gestão do Banco de Dados PostgreSQL

Este guia descreve como auditar e interagir com o backend persistente no PostgreSQL.

## Configuração do Banco
- **Banco de Dados:** `escalonador_sgbd`
- **Usuário:** `rafinha`
- **Conexão:** Socket local Unix (`/var/run/postgresql`)

## Consultas de Diagnóstico

### 1. Visualizar Valores Consolidados das Variáveis
```bash
psql -d escalonador_sgbd -c "SELECT variavel, valor, valor_inicial, ultima_tx FROM simulador_dados ORDER BY variavel;"
```

### 2. Verificar Histórico de Auditoria Passo a Passo
```bash
psql -d escalonador_sgbd -c "
SELECT passo, tipo, tx_id, operacao, mensagem 
FROM simulador_historico_execucoes 
ORDER BY id DESC LIMIT 15;"
```

### 3. Verificar Registros Pendentes no Undo Log
```bash
psql -d escalonador_sgbd -c "
SELECT id, tx_id, variavel, valor_antigo, valor_novo, criado_em 
FROM simulador_undo_log 
ORDER BY id;"
```

### 4. Limpar Dados de Testes
Para reiniciar o banco antes de uma nova demonstração:
```bash
psql -d escalonador_sgbd -c "
TRUNCATE TABLE simulador_dados;
TRUNCATE TABLE simulador_undo_log;
TRUNCATE TABLE simulador_historico_execucoes;"
```
