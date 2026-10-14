# Simulador de Escalonador de Transações por Strict 2PL

> **Simulador acadêmico de escalonador de transações com controle de concorrência por Strict Two-Phase Locking (2PL Estrito) para SGBD multiusuário, desenvolvido em Object Pascal (Free Pascal Compiler - `fpc`).**

---

## 📋 Sumário
- [Visão Geral](#-visão-geral)
- [Funcionalidades e Destaques](#-funcionalidades-e-destaques)
- [O Protocolo Strict 2PL](#-o-protocolo-strict-2pl)
- [Tratamento de Deadlocks](#-tratamento-de-deadlocks)
- [Estrutura do Projeto](#-estrutura-do-projeto)
- [Como Compilar e Executar](#-como-compilar-e-executar)
- [Exemplos e Cenários Pré-configurados](#-exemplos-e-cenários-pré-configurados)
- [Parâmetros de Linha de Comando (CLI)](#-parâmetros-de-linha-de-comando-cli)
- [Bateria de Testes Automatizados](#-bateria-de-testes-automatizados)
- [Relatório Técnico para Entrega no AVA](#-relatório-técnico-para-entrega-no-ava)

---

## 🎯 Visão Geral

Em sistemas de gerenciamento de bancos de dados (SGBDs) concorrentes, múltiplas transações competem pelo acesso a dados compartilhados. O protocolo **Strict 2PL** garante a **Seriabilidade** e a **Recuperabilidade Estrita**, evitando perdas de atualização, leituras sujas e anomalias de isolamento.

Este software simula:
1. A chegada cronológica de operações a partir de uma **História Inicial (HI)**;
2. A solicitação, upgrade e concessão automática de bloqueios (*S-lock* e *X-lock*);
3. A suspensão de transações em **Delay** quando ocorre conflito;
4. A detecção de ciclos de espera no **Grafo de Espera (WFG)**;
5. A resolução de **Deadlocks** com escolha de vítima, **Rollback** de escrita no banco de dados em memória, extração das operações abortadas da **História Final (HF)** e reinserção ao final da HI;
6. A liberação estrita de todos os bloqueios no momento do **Commit**, permitindo o avanço das transações que estavam em espera.

---

## ✨ Funcionalidades e Destaques

- **100% em Object Pascal:** Código modular, legível e compilável com o Free Pascal Compiler (`fpc 3.2.2`).
- **Arquitetura Orientada a Objetos Pura:** Polimorfismo de operações (`TOperation`, `TReadOperation`, `TWriteOperation`, `TCommitOperation`, `TAbortOperation`) e abstração de banco de dados (`TDatabase`).
- **Persistência Dupla (Memória RAM & PostgreSQL Real):** Suporte nativo tanto para banco em memória quanto para banco relacional real via PostgreSQL (`sqldb` / `pqconnection`), persistindo variáveis (`simulador_dados`), Undo Log (`simulador_undo_log`) e histórico de auditoria (`simulador_historico_execucoes`).
- **Construção Passo a Passo da HF:** Visualização interativa no console com cores ANSI, tabelas dinâmicas de locks, filas de espera FIFO e grafo WFG.
- **Detecção Precisa de Ciclos:** Algoritmo DFS com coloração de 3 estados para ciclos de 2, 3 ou mais transações.
- **5 Critérios de Seleção de Vítima:**
  - Menor número de operações na HF (Minimiza esforço perdido - *Padrão*);
  - Transação mais jovem (*Youngest*);
  - Transação mais antiga (*Oldest*);
  - Solicitante mais recente (*Most Recent Requester*);
  - Transação com menos locks retidos.
- **Banco de Dados com Undo Log Transacional:** Restaura valores das variáveis com exatidão após abortos por deadlock.
- **Parser Flexível e Tolerante:** Aceita notações como `r1(x) w1(x) c1`, `r1[x]; w1[x, 50]; c1` e `r(1, x) c(1)`.
- **Suíte com 47 Testes Automatizados:** Testes unitários e de integração cobrindo todos os casos limite, cenários concorrentes e integração com PostgreSQL real.

---

## 🔒 O Protocolo Strict 2PL

### Matriz de Compatibilidade de Bloqueios

| Modo Retido \ Modo Solicitado | Compartilhado ($S$) | Exclusivo ($X$) |
|:------------------------------|:--------------------:|:----------------:|
| **Nenhum (Livre)**            | Concedido            | Concedido        |
| **Compartilhado ($S$)**       | Concedido (Compartilhado) | Bloqueado (*Delay*) |
| **Exclusivo ($X$)**           | Bloqueado (*Delay*)  | Bloqueado (*Delay*) |

- **Upgrade de Lock ($S \rightarrow X$):** Se uma transação que já possui $S(x)$ solicitar escrita $w(x)$, o lock é promovido para $X(x)$ se ela for a única detentora de $S$. Se outras transações também tiverem $S(x)$, ela entra em espera.
- **Liberação Estrita:** Todos os bloqueios são retidos até o encerramento da transação (`commit` ou `abort`).

---

## 🛑 Tratamento de Deadlocks

1. **Detecção:** Construção dinâmica do Grafo de Espera (*Wait-For Graph - WFG*). Arestas $T_i \rightarrow T_j$ indicam dependência. Sempre que uma nova dependência é criada, o WFG é verificado em busca de ciclos direcionados via DFS.
2. **Vítima:** Escolhida pelo critério configurado (ex: menor número de operações concluídas na HF).
3. **Rollback:** Variáveis alteradas pela vítima são revertidas para seus valores originais através do Undo Log.
4. **Expurgo da HF:** Todas as operações da vítima que já haviam sido executadas são retiradas da HF.
5. **Re-escalonamento:** A sequência original integral da vítima é colocada novamente no final da HI.
6. **Desbloqueio:** Os locks da vítima são liberados, permitindo que a outra transação continue sua execução.

---

## 📁 Estrutura do Projeto

```
escalonador-de-transacoes/
├── Makefile                          # Script de compilação, teste e limpeza
├── README.md                         # Documentação principal do repositório
├── RELATORIO.md                      # Relatório técnico completo para envio no AVA
├── DESCRICAO_DO_TRABALHO.md          # Enunciado original completo da proposta do professor
├── src/                              # Código-fonte em Object Pascal
│   ├── uTypes.pas                    # Tipos, hierarquia de exceções, operações polimórficas
│   ├── uLogger.pas                   # Subsistema de logs NASA-grade com timestamps e níveis
│   ├── uDatabase.pas                 # Simulação do BD em memória e Undo Log de rollback
│   ├── udmDatabase.pas               # DataModule Lazarus (TDataModule) para persistência
│   ├── udmDatabase.lfm               # Metadados do formulário/DataModule para o Lazarus IDE
│   ├── uPostgresDatabase.pas         # Banco de dados persistente no PostgreSQL (sqldb/pqconnection)
│   ├── uLockManager.pas              # Gerenciador da Tabela de Bloqueios Strict 2PL e filas FIFO
│   ├── uDeadlockDetector.pas         # Grafo de Espera (WFG), detecção DFS e seleção de vítima
│   ├── uParser.pas                   # Parser robusto para histórias de entrada
│   ├── uScheduler.pas                # Motor central do escalonador Strict 2PL
│   ├── uUI.pas                       # Interface rica no console (ANSI, tabelas, relatórios)
│   └── simulador.pas                 # Ponto de entrada (CLI e menu interativo)
├── tests/
│   └── test_suite.pas                # Bateria com 55 testes automatizados (0 falhas)
└── exemplos/
    ├── cenario1_sem_conflito.txt     # Execução serial sem atrasos
    ├── cenario2_delay_commit.txt     # Conflito X vs S e liberação no commit
    ├── cenario3_lock_upgrade.txt     # Upgrade de lock compartilhado para exclusivo
    ├── cenario4_deadlock_classico.txt# Deadlock 2x2 com ciclo, abort e reinício
    ├── cenario5_deadlock_ciclo3.txt  # Deadlock em ciclo de 3 transações
    ├── cenario6_leituras_concorrentes.txt # Múltiplos S-locks concorrentes
    └── cenario7_multiplas_transacoes.txt # Múltiplas transações com valores explícitos
```

---

## 🚀 Como Compilar e Executar

### Pré-requisitos
- Compilador Free Pascal (`fpc 3.2.0` ou superior).
- Utilitário `make`.
- *(Opcional)* PostgreSQL (`psql`) local para persistência real em disco.

### Compilação Rápida
```bash
# Compilar tudo:
make

# Ou compilar via Lazarus (lazbuild):
make lazarus
# ou:
lazbuild escalonador.lpi

# Ou diretamente pelo fpc:
fpc -Mobjfpc -Sh -O2 -Fusrc escalonador.lpr -obin/simulador
fpc -Mobjfpc -Sh -O2 -Fusrc tests/test_suite.pas -obin/test_suite
```

### Executar em Modo Interativo
```bash
make run
# Ou:
./bin/simulador
```

### 🖥️ Como Abrir e Executar no Lazarus IDE
1. Inicie o Lazarus IDE: `lazarus-ide`;
2. No menu superior, vá em **Projeto** $\rightarrow$ **Abrir Projeto...**;
3. Abra o arquivo `escalonador.lpi` localizado na raiz deste repositório;
4. Pressione **F9** (ou clique no botão verde *Executar*) para rodar com suporte a depuração visual e breakpoints.

---

## 🧪 Bateria de Testes Automatizados

Para rodar todos os 55 testes automatizados com validação instantânea:
```bash
make test
# Ou:
./bin/test_suite
```

Todos os testes validam:
- Formatos flexíveis do parser;
- Concessão de leituras concorrentes;
- Retenção estrita até o commit e desbloqueio em cascata;
- Upgrades de lock ($S \rightarrow X$);
- Resolução de deadlock 2x2 e ciclo de 3 transações;
- Rollback fiel no banco de dados e restauração da HF;
- Conexão, persistência, rollback e auditoria no PostgreSQL real;
- Hierarquia de exceções personalizadas (`ELockException`, `EDatabaseException`, `EDeadlockException`);
- Subsistema de logs tripartido e isolado (`execucao.log`, `erro.log`, `resultado.log`).

---

## 🛡️ Tratamento de Exceções e Subsistema de Logs Tripartido

O simulador adota robustez industrial ("nível NASA"):
- **Hierarquia de Exceções OO:** Herdeiras de `ESimulatorException` (`EParserException`, `ELockException`, `EDeadlockException`, `EDatabaseException`, `ETransactionException`).
- **Validação Defensiva:** Checagem rigorosa de nomes de itens, IDs de transação e estados inconsistentes.
- **Logs Separados por Finalidade (`uLogger.pas`):**
  1. **Log de Execução (`execucao.log`):** Trilha cronológica completa com todos os passos do escalonador, requisições de lock, entradas em delay, upgrades e commits (`DEBUG`, `INFO`, `WARN`).
  2. **Log de Erros (`erro.log`):** Exclusivo para exceções, erros sintáticos do parser, falhas de I/O e erros de banco de dados (`ERROR`, `FATAL`).
  3. **Log de Resultados (`resultado.log`):** Relatório consolidado gerado ao término de cada simulação (História Inicial, História Final, estado final do banco de dados, estatísticas de deadlocks e tabela completa de passos executados).
- **Zero Memory Leaks:** Gerenciamento com `heaptrc` atestando 0 blocos de memória não liberados.

---

## 💻 Parâmetros de Linha de Comando (CLI)

O executável `./bin/simulador` pode ser executado diretamente por scripts de correção ou linha de comando:

```bash
# Executar um cenário pré-definido em modo automático contínuo:
./bin/simulador --scenario 4 --auto

# Executar com logs detalhados (DEBUG) e arquivos de log customizados:
./bin/simulador -s 4 --auto --verbose --log-exec exec.log --log-error err.log --log-result res.log

# Configurar diretório base de logs:
./bin/simulador -s 4 --auto --log-dir logs/

# Exibir logs simultaneamente no console:
./bin/simulador -s 4 --auto --log-console

# Executar com backend do PostgreSQL real:
./bin/simulador --scenario 4 --postgres --auto

# Executar uma história a partir de um arquivo e salvar relatório em texto:
./bin/simulador -f exemplos/cenario4_deadlock_classico.txt -a -o relatorio.txt

# Informar a história diretamente como argumento:
./bin/simulador -h "r1(x) r2(y) w1(y) w2(x) c1 c2" --auto

# Escolher o critério de seleção de vítima (1 a 5):
./bin/simulador -s 4 -a -c 2

# Desativar cores ANSI (ideal para pipes e logs limpos):
./bin/simulador -s 4 -a --no-color
```

---

## 📑 Relatório Técnico para Entrega no AVA

O arquivo [`RELATORIO.md`](file:///home/rafinha/Projetos/escalonador-de-transacoes/RELATORIO.md) contém a descrição textual completa e formal pronta para upload no AVA, cobrindo:
1. Características implementadas e não implementadas;
2. Como é o tratamento de deadlocks;
3. Como deve ser a entrada dos dados;
4. O que é gerado como saída de dados;
5. Estruturas de dados detalhadas utilizadas para transações, histórias, controle de execução, tabela de bloqueios e banco de dados.