# Diretrizes do Projeto: Simulador de Escalonador de Transações Strict 2PL (SGBD)

Este arquivo define as instruções, regras de arquitetura e diretrizes operacionais para qualquer agente de IA ou desenvolvedor atuando neste repositório.

---

## 1. Visão Geral e Propósito

Este projeto consiste em um **simulador de controle de concorrência e escalonamento de transações** para SGBD multiusuário baseado no protocolo **Strict Two-Phase Locking (2PL Estrito)**. O sistema recebe uma **História Inicial (HI)**, insere dinamicamente requisições de bloqueio compartilhado ($S$) e exclusivo ($X$), resolve conflitos colocando transações em **Delay**, detecta deadlocks via **Wait-For Graph (WFG)**, aplica **Rollback** em variáveis e reconstrói a **História Final (HF)** serializável.

O software é desenvolvido em **Object Pascal**, suportando compilação nativa com Free Pascal (`fpc`) e compatibilidade total com o ambiente visual **Lazarus IDE** (`.lpi`/`.lpr`).

---

## 2. Princípios Mandatórios de Arquitetura

### 2.1. Orientação a Objetos Pura (OO)
- **Não utilizar registros planos (`record`) para lógica de negócio complexa:** Toda entidade transacional deve ser representada por classes (`class`).
- **Polimorfismo e Herança:**
  - Operações transacionais herdam da classe abstrata `TOperation` (`TReadOperation`, `TWriteOperation`, `TCommitOperation`, `TAbortOperation`).
  - O banco de dados herda da abstração polimórfica `TDatabase`. O escalonador interage exclusivamente com a interface abstrata de `TDatabase`.
  - Persistência em disco via PostgreSQL é implementada em `TPostgresDatabase` encapsulando o DataModule do Lazarus (`TdmDatabase = class(TDataModule)`).
- **Encapsulamento:** Coleções de objetos devem ser encapsuladas em classes gerenciadas (ex: `THistory` encapsula `TObjectList`).

### 2.2. Gerenciamento de Memória e Posse de Objetos (*Ownership*)
- Object Pascal exige gerenciamento explícito de memória.
- **Listas Proprietárias (`OwnsObjects = True`):**
  - `FInitialHistory`, `FHIQueue` e `FFinalHistory` no escalonador possuem seus próprios objetos clonados (`Op.Clone`).
  - `TTransaction.OriginalOps` possui clones para permitir re-escalonamento de transações abortadas.
  - `TTransaction.DeferredOps` possui operações retidas durante o delay.
- **Listas de Referências Fracas (`OwnsObjects = False`):**
  - `TTransaction.ExecutedOps` mantém referências fracas para operações cuja posse é da História Final (`FFinalHistory`).
- **Prevenção de Double-Free:** Nunca transfira ponteiros brutos entre duas listas que possuem `OwnsObjects = True`. Utilize sempre `Op.Clone`.

### 2.3. Compatibilidade Rígida com o Lazarus IDE
- O projeto deve sempre compilar perfeitamente através de:
  1. `make` (compilador `fpc` via linha de comando);
  2. `make lazarus` / `lazbuild escalonador.lpi` (compilador integrado do Lazarus);
  3. Abertura direta do arquivo `escalonador.lpi` no Lazarus IDE com suporte ao Designer Visual (F12) no DataModule (`udmDatabase.lfm`).
- Não introduza dependências de pacotes externos que não façam parte da instalação padrão (FCL). Componentes do PostgreSQL utilizam o framework nativo `sqldb` / `pqconnection`.

---

## 3. Regras de Negócio do Protocolo Strict 2PL

1. **Locks Não Fazem Parte da HI:** O simulador insere autonomamente as solicitações de bloqueio antes de cada operação.
2. **Matriz de Conflito:**
   - $S$ compatível com $S$ (múltiplas leituras simultâneas permitidas);
   - $S$ incompatível com $X$;
   - $X$ incompatível com qualquer outro lock ($S$ ou $X$).
3. **Upgrade de Lock ($S \rightarrow X$):** Se a transação já detém $S(x)$ e solicita $w(x)$, o lock é promovido a $X(x)$ se e somente se for a única detentora de $S$. Se houver outras detentoras, entra em delay.
4. **Preservação de Ordem Interna da Transação:** Quando uma transação $T_i$ entra em delay, todas as suas operações subsequentes na HI devem ser retidas até que a operação bloqueada seja executada.
5. **Liberação Estrita:** Todos os bloqueios concedidos a uma transação são estritamente mantidos até o seu término (`commit` ou `abort`).
6. **Desobstrução FIFO:** Ao liberar locks no commit, transações em delay são despertadas na ordem de requisição.

---

## 4. Tratamento de Deadlocks (Grafo de Espera - WFG)

1. **Construção do Grafo:** A cada conflito de lock onde $T_i$ aguarda recurso detido por $T_j$, cria-se a aresta direcionada $T_i \rightarrow T_j$.
2. **Detecção:** Executada imediatamente após a inserção de arestas no WFG usando Busca em Profundidade (DFS) com detecção de ciclo.
3. **Vítima:** Escolhida pelo critério configurado (`vcFewestOpsInHF`, `vcYoungestTx`, `vcOldestTx`, `vcMostRecentRequester`, `vcFewestLocksHeld`).
4. **Resolução de Deadlock:**
   - Abortar a vítima $T_v$;
   - Executar Rollback das escritas no banco de dados via Undo Log;
   - Expurgar da HF todas as operações pertencentes a $T_v$;
   - Liberar todos os bloqueios de $T_v$;
   - Remover arestas associadas a $T_v$ no WFG;
   - Reinserir a sequência original completa de $T_v$ no fim da HI;
   - Despertar as transações que aguardavam recursos liberados por $T_v$.

---

## 5. Procedimentos de Teste e Qualidade

Sempre que efetuar alterações no código:
1. Execute `make clean && make && make lazarus && make test`.
2. Garanta que todos os 47 testes automatizados continuem passando com 0 falhas.
3. Se adicionar novas funcionalidades ao banco de dados ou escalonador, adicione os respectivos testes unitários em `tests/test_suite.pas`.
