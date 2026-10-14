---
name: strict-2pl-simulator
description: >-
  Use this skill to run simulations of transaction histories, analyze concurrency conflicts,
  verify Strict 2PL lock granting, step-by-step HF construction, and diagnose Deadlocks and WFG cycles.
---

# Simulador de Escalonador Strict 2PL

Este guia descreve os procedimentos para executar, depurar e inspecionar simulações no escalonador Strict 2PL.

## Comandos Rápidos de Execução

### 1. Execução de Cenários Pré-configurados
O projeto possui 7 cenários pré-configurados cobrindo diferentes aspectos de concorrência:

```bash
# Cenário 1: Execução serial sem conflitos
./bin/simulador --scenario 1 --auto

# Cenário 2: Conflito de escrita, delay e liberação no commit
./bin/simulador --scenario 2 --auto

# Cenário 3: Upgrade de Lock compartilhado para exclusivo (S -> X)
./bin/simulador --scenario 3 --auto

# Cenário 4: Deadlock clássico 2x2 com detecção, rollback e reinício
./bin/simulador --scenario 4 --auto

# Cenário 5: Deadlock em ciclo de 3 transações (T1 -> T2 -> T3 -> T1)
./bin/simulador --scenario 5 --auto

# Cenário 6: Múltiplas leituras concorrentes (S-Lock compartilhado)
./bin/simulador --scenario 6 --auto
```

### 2. Execução de Histórias Personalizadas via Linha de Comando
Para testar qualquer história pontual:

```bash
./bin/simulador -h "r1(x) r2(y) w1(y) w2(x) c1 c2" --auto
```

### 3. Seleção do Critério de Vítima de Deadlock
Utilize a flag `-c <1..5>` para definir a estratégia de desempate da vítima:
- `1`: Menor número de operações na HF (Minimiza esforço perdido - *Padrão*);
- `2`: Transação mais jovem (*Youngest*);
- `3`: Transação mais antiga (*Oldest*);
- `4`: Solicitante mais recente (*Most Recent Requester*);
- `5`: Menor quantidade de locks detidos (*Fewest Locks Held*).

Exemplo:
```bash
./bin/simulador --scenario 4 -c 2 --auto
```

### 4. Salvar Relatório Completo em Arquivo Texto
```bash
./bin/simulador --scenario 4 --auto -o relatorio_saida.txt
```
