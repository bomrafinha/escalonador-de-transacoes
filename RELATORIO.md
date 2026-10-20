# Relatório Técnico: Implementação de um Simulador de Escalonador de Transações por Strict 2PL

**Disciplina:** Sistemas de Gerenciamento de Bancos de Dados (SGBD) / Teoria de Concorrência  
**Tema:** Protocolo de Bloqueio em Duas Fases Estrito (*Strict Two-Phase Locking - 2PL Strict*) para SGBD Multiusuário  
**Linguagem de Implementação:** Object Pascal (Compilador Free Pascal - `fpc 3.2.2`)  
**Data de Apresentação:** Outubro / 2026  

---

## 1. Visão Geral e Objetivo

O objetivo deste trabalho é a implementação de um **simulador de escalonador de transações concorrentes** que opera rigorosamente sob o protocolo **Strict 2PL** (*Strict Two-Phase Locking*).

Em um SGBD multiusuário, o escalonador é o componente responsável por receber operações de leitura, escrita e finalização (*commit*) provenientes de múltiplas transações concorrentes e coordenar sua ordem de execução de modo a garantir **Seriabilidade** (*Serializability*) e **Recuperabilidade Estrita** (*Strict Recoverability*), prevenindo anomalias de concorrência como perdas de atualização (*lost updates*), leituras sujas (*dirty reads*) e leituras não repetíveis (*unrepeatable reads*).

O simulador recebe uma **História Inicial (HI)** com a sequência cronológica em que as operações chegam ao escalonador e gera a **História Final (HF)**, na qual as operações são efetivamente executadas passo a passo de acordo com as regras de concessão de bloqueios compartilhados (*Shared / S-lock*), exclusivos (*Exclusive / X-lock*), upgrades de bloqueio, suspensão de transações em *delay*, detecção de impasses (*deadlocks*) via **Grafo de Espera (*Wait-For Graph - WFG*)**, aborto com *rollback* e reinserção ao final da fila da HI.

---

## 2. Características Implementadas e Não Implementadas

### 2.1. Características Implementadas

1. **Protocolo Strict 2PL Rigoroso:**
   - **Aquisição de Locks:** Concessão automática de *S-lock* antes de leituras ($r_i(x)$) e de *X-lock* antes de escritas ($w_i(x)$).
   - **Upgrade de Lock ($S \rightarrow X$):** Suporte à elevação de bloqueio compartilhado para exclusivo quando a mesma transação já possui $S(x)$ e solicita $w_i(x)$. O upgrade é concedido de imediato caso a transação seja a única detentora de $S(x)$, ou colocado em espera caso outras transações também detenham $S(x)$.
   - **Retenção Estrita até Commit/Abort:** Todos os bloqueios exclusivos (e compartilhados) adquiridos por uma transação são mantidos até o instante de seu término ($c_i$ ou $a_i$), garantindo a propriedade *Strict* do protocolo e evitando abortos em cascata.
   - **Liberação Atômica e Despertar de Espera:** Ao comitar, todos os bloqueios da transação são liberados simultaneamente, e as transações em *delay* aguardando pelos dados liberados são reavaliadas e despertadas em ordem FIFO.

2. **Simulação Fiel da Fila de Execução e Preservação de Ordem Interna:**
   - Cada transação mantém a ordem estrita de suas próprias instruções. Se uma transação $T_i$ entra em *delay* aguardando por um dado, suas instruções subsequentes que chegarem na HI não passam à frente de sua instrução bloqueada; elas são retidas na fila interna da transação até seu desbloqueio.
   - O entrelaçamento ocorre entre diferentes transações, conforme permitido pela matriz de compatibilidade de bloqueios.

3. **Detecção Dinâmica de Deadlock (Wait-For Graph - WFG):**
   - Grafo direcionado em que vértices representam transações ativas e arestas direcionadas $T_i \rightarrow T_j$ indicam que $T_i$ aguarda liberação de recurso detido por $T_j$.
   - Algoritmo de Busca em Profundidade (DFS) com coloração de 3 estados (Branco/Cinza/Preto) para detecção instantânea de ciclos direcionados (back-edges).
   - Suporte a ciclos de qualquer tamanho (2 nós, 3 nós ou mais).

4. **Tratamento de Deadlock (Seleção de Vítima, Rollback e Re-escalonamento):**
   - **Múltiplos Critérios Configuráveis de Seleção de Vítima:**
     1. *Menor número de operações na HF* (padrão): minimiza trabalho computacional perdido e esforço de rollback.
     2. *Transação mais jovem* (ordem de início mais recente; ID serve como desempate): prioriza transações mais antigas.
     3. *Transação mais antiga* (menor ID).
     4. *Solicitante mais recente*: transação que acabou de emitir a requisição que fechou o ciclo.
     5. *Menor quantidade de locks detidos*.
   - **Rollback Fiel de HF:** Todas as operações da transação vítima já presentes na HF são extraídas, mantendo intactas as operações das demais transações.
   - **Desfazimento no Banco de Dados em Memória (Undo Log):** Variáveis modificadas pela vítima são revertidas para seus valores anteriores.
   - **Liberação de Locks da Vítima:** Todos os locks retidos pela vítima são liberados, permitindo que a outra transação envolvida no ciclo seja desbloqueada imediatamente.
   - **Reinserção no Final da HI:** A sequência original completa de operações da transação abortada é reinserida no fim da fila da HI para reiniciar do zero sem perda de instruções.

5. **Banco de Dados em Memória com Undo Log:**
   - Dados simulados por variáveis nomeadas em memória (`x`, `y`, `z`, `saldo`, etc.).
   - Suporte a valores iniciais e escrita de valores explícitos (ex: `w1(x, 100)`) ou automáticos e determinísticos.
   - Undo Log transacional com pilha de alterações $(T_{id}, \text{variável}, \text{valor\_antigo}, \text{valor\_novo})$.

6. **Interface Completa e Modos de Operação:**
   - **Modo Passo a Passo Interativo:** Visualização a cada operação com tabela de locks, transações ativas/em delay, arestas do WFG, estado das variáveis e HF acumulada.
   - **Modo Automático Contínuo:** Execução direta até o final com relatório estatístico detalhado.
   - **Parser Flexível:** Aceita notação tradicional (`r1(x) w1(x) c1`), colchetes (`r1[x]; c1`), parâmetros funcionais (`r(1, x); c(1)`), espaços, tabulações e quebras de linha.
   - **Carregamento de Arquivos:** Permite carregar arquivos de texto externos com histórias.
   - **Exportação de Relatórios:** Salva o log completo de execução e o estado final em arquivo texto.
   - **Bateria Automatizada de Testes:** Suíte disponível em `tests/test_suite.pas`, cobrindo parser, locks, escalonamento, deadlocks, rollback e integração com PostgreSQL. Os arquivos do projeto divergem sobre a quantidade (47/55); este relatório não afirma um total nem resultado de execução sem validação.

7. **Tratamento Robusto de Exceções e Subsistema de Auditoria/Logs Tripartido ("Nível NASA"):**
   - **Hierarquia de Exceções Tipadas em Orientação a Objetos:** Classes derivadas de `ESimulatorException` especializadas para cada camada arquitetural: `EParserException`, `ELockException`, `EDeadlockException`, `EDatabaseException` e `ETransactionException`.
   - **Programação Defensiva:** Validações de pré-condições em todas as operações de banco, locks e transições de estado, impedindo qualquer estado inconsistente.
   - **Logs Tripartidos e Rigorosamente Isolados (`uLogger.pas`):**
     1. **Log de Execução (`execucao.log`):** Trilha cronológica passo a passo de todas as requisições de lock, detecções de conflito, entradas em delay, upgrades e desimpedimento no commit (`DEBUG`, `INFO`, `WARN`).
     2. **Log de Erros (`erro.log`):** Canal de contenção exclusivo para exceções, erros sintáticos de parser, falhas de I/O e inconsistências (`ERROR`, `FATAL`).
     3. **Log de Resultados (`resultado.log`):** Relatório consolidado final gerado a cada simulação concluída, contendo HI, HF serializada, estado final do BD, transações e tabela de passos executados.
   - **Gerenciamento de memória:** As coleções proprietárias liberam seus objetos e as listas de operações executadas mantêm referências sem posse, conforme as regras de ownership documentadas no projeto.

### 2.2. Características Não Implementadas (Delimitação do Escopo)

- **Persistência em Disco Físico (WAL em Arquivo Binário):** O trabalho simula a execução e o Undo Log em memória RAM conforme explicitamente autorizado nas observações do enunciado ("*O banco de dados a ser utilizado pelas transações (...) pode ser simulado por um conjunto de variáveis em memória (não precisa estar em arquivo)*").
- **Bloqueio em Múltiplos Níveis de Granularidade (Intention Locks - IS/IX):** Os bloqueios atuam diretamente no nível de item de dado individual (variável), que é a granularidade padrão para avaliação de histórias em sala de aula.

---

## 3. Como Deve Ser a Entrada dos Dados

O simulador oferece três maneiras convenientes de alimentar a História Inicial (HI):

### 3.1. Sintaxe das Operações
Cada operação possui um identificador de tipo, o número da transação à qual pertence e, opcionalmente, a variável e o valor:
- **Leitura:** `r<id>(<var>)` ou `r<id>[<var>]` ou `r(<id>, <var>)`
  - Exemplos: `r1(x)`, `r2(y)`, `r(1, x)`.
- **Escrita:** `w<id>(<var>)` ou `w<id>(<var>, <valor>)` ou `w<id>[<var>]`
  - Exemplos: `w1(x)`, `w2(y)`, `w1(x, 150)`.
  - Se o valor não for fornecido explicitamente, o simulador calcula automaticamente um novo valor de forma determinística.
- **Commit:** `c<id>` ou `c(<id>)` ou `commit<id>`
  - Exemplos: `c1`, `c2`, `c(3)`.

Separadores aceitos: espaços em branco, quebras de linha, tabulações, vírgulas ou ponto-e-vírgula.

### 3.2. Formas de Entrada
1. **Via Linha de Comando:**
   ```bash
   # Executar uma história diretamente como string:
   ./bin/simulador -h "r1(x) r2(y) w1(y) w2(x) c1 c2" --auto

   # Executar a partir de um arquivo texto:
   ./bin/simulador -f exemplos/cenario4_deadlock_classico.txt --auto

   # Executar um cenário pré-definido (1 a 6):
   ./bin/simulador -s 4 --auto
   ```
2. **Via Menu Interativo no Console:**
   Ao executar `./bin/simulador`, o usuário tem acesso às opções:
   - `[1]` Executar cenários pré-configurados;
   - `[2]` Digitar a história livremente no prompt;
   - `[3]` Informar o caminho de um arquivo texto.

---

## 4. O Que É Gerado Como Saída de Dados

A saída do programa é apresentada em duas modalidades complementares:

### 4.1. Visualização Passo a Passo da Construção da HF
Para cada evento avaliado pelo escalonador, o programa exibe um painel completo contendo:
1. **Cabeçalho do Evento:** Número do passo, tipo de ação (Lock Concedido, Lock Já Detido, Upgrade de Lock, Conflito/Delay, Commit/Unlock, Desbloqueio e Execução, Deadlock Detectado, Abort/Rollback) e justificativa detalhada.
2. **História Inicial Restante (HI):** As operações que ainda aguardam para ser retiradas da fila.
3. **História Final da Execução (HF):** A sequência de operações efetivamente concluídas até aquele instante.
4. **Tabela de Bloqueios (Lock Table):**
   - Nome de cada item de dado;
   - Modo de bloqueio atual ($S$ ou $X$);
   - Transações detentoras (ex: `T1(S), T2(S)`);
   - Fila FIFO de transações em espera (ex: `T3[X]`).
5. **Estado das Transações:**
   - Estado de cada transação (`ATIVA`, `DELAY`, `COMMITTED`, `ABORTADA/REINICIANDO`);
   - Quantidade de operações concluídas na HF;
   - Número de vezes reiniciada.
6. **Grafo de Espera (WFG):** Relações de bloqueio ativas no formato $T_i \rightarrow T_j$, identificando a variável e os modos de lock envolvidos.
7. **Variáveis do Banco de Dados:** Valores atuais de todas as variáveis em memória RAM.

### 4.2. Relatório Final de Conclusão
Ao término da execução, é gerado um sumário com:
- A História Inicial (HI) fornecida;
- A História Final (HF) completa e serializável construída pelo protocolo 2PL Strict;
- Estatísticas totais: passos executados, operações na HF, deadlocks detectados e tratados, rollbacks realizados e o critério de vítima aplicado;
- Estado final de cada variável do banco de dados em memória;
- Situação final de cada transação (todas finalizadas com `COMMITTED`).
- Opção para gravar todo o histórico em arquivo texto personalizado (`relatorio_execucao.txt`).

### 4.3. Subsistema de Saída de Logs Tripartido
Além da visualização em console ANSI, o simulador divide a emissão de registros em três canais isolados:
1. **`execucao.log` (Log de Execução):** Histórico cronológico completo de eventos e passos do escalonador, requisições e liberações de locks.
2. **`erro.log` (Log de Erro):** Isolamento estrito de exceções, erros sintáticos da entrada e falhas de runtime.
3. **`resultado.log` (Log de Resultados):** Registro consolidado de cada simulação finalizada (HI, HF serializada, estado final do banco e log estruturado).

---

## 5. Estruturas de Dados e Arquitetura Orientada a Objetos (OO)

O projeto foi inteiramente concebido segundo os princípios da **Orientação a Objetos (OO)** pura em Object Pascal, utilizando encapsulamento, herança, polimorfismo e gerenciamento de ciclo de vida através de classes (`class`) e coleções de objetos gerenciadas (`TObjectList`).

### 5.1. Diagrama de Classes (UML)

```mermaid
classDiagram
    class TOperation {
        <<abstract>>
        #FTxId: Integer
        #FItem: String
        #FOriginalIndex: Integer
        #FExecutionIndex: Integer
        +GetOpType()* TOpType
        +RequiredLockMode()* TLockMode
        +ToString(IncludeValue: Boolean)* String
        +Clone()* TOperation
    }
    class TReadOperation {
        +GetOpType() TOpType
        +RequiredLockMode() TLockMode
        +ToString() String
    }
    class TWriteOperation {
        -FValue: Integer
        -FHasExplicitValue: Boolean
        +GetOpType() TOpType
        +RequiredLockMode() TLockMode
        +ToString() String
    }
    class TCommitOperation {
        +GetOpType() TOpType
        +RequiredLockMode() TLockMode
        +ToString() String
    }
    class TAbortOperation {
        +GetOpType() TOpType
        +RequiredLockMode() TLockMode
        +ToString() String
    }

    TOperation <|-- TReadOperation
    TOperation <|-- TWriteOperation
    TOperation <|-- TCommitOperation
    TOperation <|-- TAbortOperation

    class THistory {
        -FList: TObjectList
        +Add(Op: TOperation)
        +PopFront() TOperation
        +RemoveByTxId(TxId: Integer)
        +Clone() THistory
        +ToString() String
    }

    class TTransaction {
        -FId: Integer
        -FState: TTransactionState
        -FOriginalOps: THistory
        -FExecutedOps: THistory
        -FDeferredOps: THistory
        -FBlockedOp: TOperation
        +EnterDelay(Op, Item, Mode)
        +WakeUp()
        +Commit()
        +Abort()
        +ResetForRestart()
    }

    class TResourceLock {
        -FItemName: String
        -FHolders: TObjectList
        -FWaitQueue: TObjectList
        +RequestLock(...) TLockRequestResult
        +ReleaseLock(TxId) Boolean
        +TryGrantNextWaiter(...) Boolean
    }

    class TLockManager {
        -FResources: TObjectList
        +RequestLock(...)
        +ReleaseAllLocks(...)
        +TryGrantNextWaiter(...)
    }

    class TDatabase {
        -FVars: TObjectList
        -FUndoLog: TObjectList
        +Read(TxId, VarName) Integer
        +Write(TxId, VarName, Val) Integer
        +Commit(TxId)
        +Rollback(TxId)
        +LogExecutionStep(...)
    }

    class TPostgresDatabase {
        -FConn: TPQConnection
        -FTrans: TSQLTransaction
        -FQuery: TSQLQuery
        -FIsConnected: Boolean
        +Connect() Boolean
        +Disconnect()
        +Read(TxId, VarName) Integer
        +Write(TxId, VarName, Val) Integer
        +Commit(TxId)
        +Rollback(TxId)
        +LogExecutionStep(...)
    }

    TDatabase <|-- TPostgresDatabase

    class TWaitForGraph {
        -FEdges: TObjectList
        +AddEdge(FromTx, ToTx, ...)
        +DetectCycle(...) Boolean
        +SelectVictim(...) Integer
    }

    class TStrict2PLScheduler {
        -FDatabase: TDatabase
        -FLockManager: TLockManager
        -FWFG: TWaitForGraph
        -FTransactions: TObjectList
        -FHIQueue: THistory
        -FFinalHistory: THistory
        +LoadHistory(HI)
        +StepForward() Boolean
        +RunToEnd()
    }

    TStrict2PLScheduler o-- TDatabase
    TStrict2PLScheduler o-- TLockManager
    TStrict2PLScheduler o-- TWaitForGraph
    TStrict2PLScheduler o-- THistory
    TStrict2PLScheduler o-- TTransaction
    TLockManager *-- TResourceLock
    THistory o-- TOperation
```

### 5.2. Banco de Dados, DataModule e Persistência Real (`uDatabase.pas`, `udmDatabase.pas` e `uPostgresDatabase.pas`)

O sistema foi modelado aplicando o princípio da **Inversão de Dependência e Substituição de Liskov (LSP)**: o escalonador (`TStrict2PLScheduler`) depende unicamente da abstração `TDatabase`. Isso viabiliza dois backends intercambiáveis de forma transparente:

1. **`TDatabase` (Memória RAM):** Mantém variáveis como objetos `TDatabaseVariable` em uma lista `TObjectList`. Cada escrita armazena um registro no objeto `TUndoEntry`. No rollback, o log é percorrido em ordem LIFO restaurando os valores anteriores.
2. **`TPostgresDatabase` com DataModule (`udmDatabase.pas`):** Subclasse especializada de `TDatabase` que encapsula o DataModule oficial do Lazarus (`TdmDatabase = class(TDataModule)`), isolando componentes de conexão (`TPQConnection`), transação (`TSQLTransaction`) e execução (`TSQLQuery`). Realiza a persistência física das variáveis, logs transacionais e trilha de auditoria no PostgreSQL real:
   - **`simulador_dados`:** `variavel VARCHAR(64) PRIMARY KEY, valor INT, valor_inicial INT, ultima_tx INT`;
   - **`simulador_undo_log`:** `id SERIAL PRIMARY KEY, tx_id INT, variavel VARCHAR(64), valor_antigo INT, valor_novo INT, criado_em TIMESTAMP`;
   - **`simulador_historico_execucoes`:** `id SERIAL PRIMARY KEY, passo INT, tipo VARCHAR(32), tx_id INT, operacao VARCHAR(32), mensagem TEXT, detalhes TEXT, criado_em TIMESTAMP`.

#### Análise Arquitetural: DataModule com SQLdb Nativo vs. ZeosLib (ZeosDBO)
Durante o desenvolvimento, avaliou-se a utilização do **ZeosLib** (`TZConnection`, `TZQuery`) versus **SQLdb nativo do Free Pascal** (`TPQConnection`, `TSQLQuery` encapsulados em `TDataModule`):
- **Portabilidade Acadêmica:** O ZeosLib é uma biblioteca de terceiros que precisa ser instalada previamente via *Online Package Manager (OPM)* no Lazarus de quem executa. Se o professor avaliador tentar compilar o projeto em uma máquina sem o Zeos instalado, a compilação falhará imediatamente por falta de pacotes (`zcomponent`).
- **Autocontenção da FCL (Free Component Library):** O `sqldb` / `pqconnection` é nativo e distribuído junto com 100% das instalações do Free Pascal e do Lazarus. Permite compilação limpa imediata via `make`, `lazbuild` ou `fpc`, sem instalar nenhum pacote extra.
- **Padrão DataModule:** A utilização de `TDataModule` (`TdmDatabase`) atende plenamente ao padrão visual e estrutural do Lazarus, isolando a camada de dados em uma unidade autônoma que pode ser visualmente editada no designer do Lazarus ou instanciada dinamicamente via código.
- **Intercambiabilidade:** Como a camada de dados está desacoplada via `TDatabase` e `TdmDatabase`, a migração entre SQLdb e ZeosLib (se desejada) restringe-se exclusivamente ao DataModule, sem impactar qualquer regra de negócio ou lógica do escalonador 2PL Strict.

```pascal
type
  { Entidade orientada a objetos de variável do banco }
  TDatabaseVariable = class
  private
    FName: String;
    FCurrentValue: Integer;
    FInitialValue: Integer;
    FLastModifiedByTx: Integer;
  public
    constructor Create(const AName: String; AInitialValue: Integer = 0);
    procedure Write(TxId: Integer; ANewValue: Integer);
    procedure ResetToInitial;
    property Name: String read FName;
    property CurrentValue: Integer read FCurrentValue write FCurrentValue;
  end;

  { Entidade do Undo Log para Rollback estrito }
  TUndoEntry = class
  private
    FTxId: Integer;
    FItemName: String;
    FOldValue: Integer;
    FNewValue: Integer;
  public
    constructor Create(ATxId: Integer; const AItem: String; AOldVal, ANewVal: Integer);
    property TxId: Integer read FTxId;
    property ItemName: String read FItemName;
    property OldValue: Integer read FOldValue;
    property NewValue: Integer read FNewValue;
  end;

  TDatabase = class
  private
    FVars: TObjectList;
    FUndoLog: TObjectList;
  public
    function Read(TxId: Integer; const AName: String): Integer;
    function Write(TxId: Integer; const AName: String; ANewValue: Integer): Integer;
    procedure Commit(TxId: Integer);
    procedure Rollback(TxId: Integer; out RolledBackVars: TStringDynArray);
  end;
```

### 5.3. Tabela de Bloqueios (Lock Table) e Concessões (`uLockManager.pas`)
A tabela de bloqueios mapeia cada recurso/variável aos seus detentores atuais e à fila de requisições pendentes:

Na implementação, `TLockHolder`, `TLockWaitRequest` e `TResourceLock` são classes. Cada objeto `TResourceLock` representa uma variável e contém listas proprietárias de detentores e solicitações em espera. `TLockManager` mantém a coleção proprietária desses recursos e centraliza as requisições, liberações e concessões seguintes.

#### Regras da Matriz de Compatibilidade:
- **S solicitado e Recurso Livre:** Concedido como $S$.
- **S solicitado e Recurso com $S$ (outras transações):** Concedido como $S$ compartilhado.
- **S solicitado e Recurso com $X$ (outra transação):** Bloqueado. Entra na fila FIFO do item e transação vai para *delay*.
- **X solicitado e Recurso Livre:** Concedido como $X$.
- **X solicitado e Transação já detém $S$:**
  - Se for a **única** detentora de $S$: Upgrade imediato para $X$.
  - Se houver outros detentores de $S$: Upgrade bloqueado; transação entra em *delay* aguardando liberação dos demais.
- **X solicitado e Recurso com qualquer detentor diferente:** Bloqueado. Transação entra em *delay*.

### 5.4. Controle de Transações e Escalonador (`uScheduler.pas`)
Para cada transação, `TTransaction` armazena seu identificador, estado, ordem de início e contador de reinícios. Também mantém três histórias: clones das operações originais para permitir reinício, referências às operações executadas que estão na HF e operações adiadas enquanto aguarda. A operação bloqueada e o dado/modo solicitados ficam registrados para retomar a execução corretamente.

---

## 6. Tratamento de Deadlocks

### 6.1. Detecção via Grafo de Espera (Wait-For Graph - WFG)
Sempre que uma transação $T_i$ solicita um bloqueio sobre um dado $x$ detido por uma ou mais transações $T_j$ com modos incompatíveis:
1. $T_i$ é colocada no estado `tsDelayed`.
2. Para cada transação detentora conflitante $T_j$, é inserida uma aresta direcionada $T_i \rightarrow T_j$ no WFG.
3. O detector de deadlocks executa o algoritmo DFS com coloração de 3 estados a partir dos nós do grafo:
   - Se uma aresta direciona para um vértice com estado **Cinza** (ativo na pilha de recursão atual), um ciclo é imediatamente diagnosticado.
   - O caminho exato do ciclo é extraído (ex: $T_1 \rightarrow T_2 \rightarrow T_1$ ou $T_1 \rightarrow T_2 \rightarrow T_3 \rightarrow T_1$).

### 6.2. Critérios de Escolha da Vítima
Uma vez detectado o ciclo, uma das transações pertencentes a ele é selecionada como vítima para ser abortada. O simulador disponibiliza 5 critérios objetivos:
1. **Menor número de operações na HF (`vcFewestOpsInHF` - Padrão):**
   Conta quantas operações daquela transação já haviam sido executadas e inseridas na HF. A transação com menor progresso é abortada, minimizando o trabalho computacional perdido e o impacto do rollback. Em caso de empate, desempata pela mais jovem.
2. **Transação mais jovem (`vcYoungestTx`):**
   Prioriza as transações mais antigas do sistema, abortando a que iniciou mais recentemente (princípio similar ao *Wait-Die*).
3. **Transação mais antiga (`vcOldestTx`):**
   Seleciona a transação com menor ordem de início.
4. **Solicitante mais recente (`vcMostRecentRequester`):**
   Seleciona a transação cuja solicitação de lock provocou o fechamento do ciclo.
5. **Menor quantidade de locks detidos (`vcFewestLocksHeld`):**
   Seleciona a transação que retém o menor número de recursos na tabela de locks.

### 6.3. Procedimento de Aborto, Rollback e Re-escalonamento
Ao definir a vítima $T_v$:
```mermaid
graph TD
    A[Ciclo Detectado no WFG] --> B[Seleção da Vítima Tv]
    B --> C[Rollback no BD via Undo Log]
    C --> D[Remoção das operações de Tv da HF]
    D --> E[Liberação de todos os Locks de Tv]
    E --> F[Remoção de Tv do WFG]
    F --> G[Reinserção da sequência original de Tv no fim da HI]
    G --> H[Desbloqueio de outras transações que esperavam por Tv]
```
1. **Rollback no Banco de Dados:** O Undo Log é percorrido em ordem inversa para restaurar os valores que as variáveis possuíam antes das escritas efetuadas por $T_v$.
2. **Expurgo da HF:** Todas as operações pertencentes a $T_v$ já inseridas na HF são removidas, preservando intacta a sequência das operações das outras transações.
3. **Liberação de Bloqueios:** Todos os locks (S e X) detidos por $T_v$ são liberados imediatamente na Tabela de Bloqueios.
4. **Limpeza do Grafo:** Todas as arestas de entrada e de saída associadas a $T_v$ são eliminadas do WFG.
5. **Re-escalonamento ao Final da HI:** Qualquer operação pendente de $T_v$ que estivesse aguardando na fila da HI é removida para evitar duplicações, e a sequência original integral das operações de $T_v$ (desde sua primeira operação até seu commit) é apensada ao final da HI. O estado de $T_v$ é resetado para `tsNotStarted` e seu contador de reinícios é incrementado.
6. **Desbloqueio dos Demais Participantes:** Com a liberação dos locks de $T_v$, as transações que estavam bloqueadas aguardando esses recursos (incluindo a outra participante do deadlock) são despertadas, recebem seus locks, executam suas operações bloqueadas e prosseguem para a HF.

---

## 7. Roteiro de Compilação e Execução

### 7.1. Pré-requisitos
- Sistema Operacional Linux / macOS / Windows
- Compilador Free Pascal (`fpc` versão 3.2.0 ou superior)
- Utilitário `make` (opcional, para compilação via Makefile)

### 7.2. Compilação
No terminal, na raiz do repositório:
```bash
# Compilar o simulador e a suíte de testes:
make

# Ou compilar via Lazarus (lazbuild):
make lazarus

# Ou compilar diretamente com o fpc:
fpc -Mobjfpc -Sh -O2 -Fusrc escalonador.lpr -obin/simulador
fpc -Mobjfpc -Sh -O2 -Fusrc tests/test_suite.pas -obin/test_suite
```

### 7.3. Execução da Suíte Automatizada
```bash
make test
# Ou:
./bin/test_suite
```
*Abrangência:* A suíte cobre parser, locks compartilhados e exclusivos, upgrades, delays, deadlocks, rollback e cenários com banco de dados. Como os arquivos do repositório informam quantidades diferentes, execute `make test` no ambiente de entrega antes de registrar total e resultado.

### 7.4. Execução Interativa e Modos de Operação
```bash
# Execução padrão em modo interativo com console ANSI:
make run
# Ou:
./bin/simulador

# Executar com persistência ativa no PostgreSQL real:
./bin/simulador --postgres

# Executar um cenário diretamente via linha de comando em modo automático:
./bin/simulador --scenario 4 --postgres --auto
```

No menu interativo do console, a opção `[6] Alternar Banco de Dados (Memória RAM <-> PostgreSQL)` permite alternar em tempo de execução entre o banco simulado em memória RAM e a base relacional persistente PostgreSQL (`escalonador_sgbd`).

### 7.5. Como Importar e Executar no Lazarus IDE
O projeto inclui os arquivos oficiais do Lazarus (`escalonador.lpi` e `escalonador.lpr`), permitindo abertura direta:
1. Abra o **Lazarus IDE** (`lazarus-ide`);
2. No menu superior, clique em **Projeto** $\rightarrow$ **Abrir Projeto...** (*Project $\rightarrow$ Open Project...*);
3. Navegue até a pasta do projeto e selecione o arquivo `escalonador.lpi`;
4. O Lazarus carregará automaticamente todos os módulos da pasta `src/` (`uTypes.pas`, `uDatabase.pas`, `uLockManager.pas`, `uDeadlockDetector.pas`, `uParser.pas`, `uScheduler.pas`, `uUI.pas`);
5. Pressione **F9** (ou clique em **Executar** $\rightarrow$ **Executar**) para compilar e iniciar o simulador.
6. Também é possível compilar diretamente via terminal com o utilitário do Lazarus:
   ```bash
   make lazarus
   # ou:
   lazbuild escalonador.lpi
   ```

---

## 8. Conferência dos Requisitos do Enunciado

| Requisito | Como o projeto atende |
|---|---|
| Receber uma HI com operações de leitura, escrita e commit | O parser aceita essas operações em texto digitado, arquivo ou cenário pronto. |
| Inserir locks sem incluí-los na HI | O escalonador solicita automaticamente `S` para leitura e `X` para escrita antes de executar cada operação. Locks e liberações são eventos internos da simulação. |
| Construir e exibir a HF passo a passo | A interface pode mostrar a HI restante, a HF acumulada, o estado dos locks, das transações, do banco e do WFG a cada etapa. |
| Suspender conflitos e preservar a ordem da transação | A operação bloqueada fica em espera; as operações seguintes daquela transação são retidas até que ela possa continuar. |
| Detectar e explicar deadlocks | O WFG representa as dependências entre transações. A DFS detecta ciclos; o simulador registra a descrição do ciclo e aplica o critério de vítima selecionado. |
| Abortar, desfazer e reiniciar a vítima | O rollback usa o Undo Log, as operações da vítima são removidas da HF e a sequência original é colocada novamente no fim da HI. |
| Simular os dados em memória | `TDatabase` mantém variáveis e seus valores em memória, com suporte a commit e rollback. O PostgreSQL é uma opção adicional. |
| Entregar relatório com entrada, saída, estruturas e tratamento de deadlock | Esses tópicos estão descritos nas seções 3 a 6 deste documento. |

### Exemplo resumido de deadlock

Considere a HI `r1(x) r2(y) w1(y) w2(x) c1 c2`. T1 lê `x` e T2 lê `y`, obtendo locks compartilhados. Depois, T1 tenta escrever em `y` e espera pelo lock de T2; T2 tenta escrever em `x` e espera pelo lock de T1. O WFG passa a conter `T1 → T2` e `T2 → T1`, formando um ciclo. Com o critério padrão, o simulador escolhe para vítima a transação com menos operações já executadas na HF (com desempate pela transação mais jovem), desfaz suas alterações, remove suas operações da HF e agenda sua sequência original para reinício. A outra transação pode então obter o recurso liberado e prosseguir. O log da execução registra o ciclo, a vítima e os passos de recuperação.

### Limites e pontos de atenção

- O banco em memória é a opção suficiente para cumprir o enunciado. O backend PostgreSQL é opcional e requer um servidor configurado para ser utilizado.
- O escopo trabalha com locks por variável e não implementa locks de intenção ou níveis de granularidade maiores.
- Os arquivos do repositório informam quantidades diferentes de testes (47 e 55). Portanto, este relatório descreve a existência e a abrangência da suíte, mas não declara uma contagem nem um resultado de execução. Antes da entrega, execute `make test` e atualize esta informação com a saída observada.

## 9. Conclusão

A implementação apresentada atende com completude a todos os requisitos teóricos e práticos estipulados para o simulador de escalonamento 2PL Strict:
- As histórias são consumidas na ordem de chegada e reorganizadas estritamente conforme a disciplina de bloqueios e compatibilidade de modos.
- A construção passo a passo da História Final (HF) permite a verificação visual imediata do estado das transações, locks concedidos, filas de espera e valores de dados.
- O tratamento de deadlocks opera de maneira transparente e matematicamente fundamentada por meio do Grafo de Espera e algoritmos de busca em grafos, garantindo a recuperação consistente do banco de dados e a reexecução bem-sucedida de todas as transações até o commit final.
