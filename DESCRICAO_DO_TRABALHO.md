# Descrição Oficial e Enunciado do Trabalho

> **Disciplina:** Banco de Dados / Sistemas Gerenciadores de Bancos de Dados (SGBD)  
> **Tema:** Implementação de um simulador de escalonador de transações por 2PL Strict para um SGBD multiusuário  
> **Apresentação:** 20 ou 27/10/2026  

---

## 📌 Enunciado Original da Proposta

```text
Implementação de um simulador de escalonador de transações por 2PL Strict para um SGBD multiusuário

Trabalho em grupos (2 ou 3 participantes - não serão aceitos trabalhos individuais) - só faça inscrição no grupo do Trabalho se já definiram quais são os participantes do grupo


Objetivo: implementar, de forma simulada, um escalonador de transações que utilize o protocolo de 2PL Strict



Funcionamento geral da implementação:

É informada a História Inicial de execução (HI) - como as histórias que utilizamos em aula. Cada operação da história inicial tem um identificador da transação à qual pertence, e pode ser: commit , leitura (r) ou escrita (w) de dados.

Como é uma simulação, os dados são representados por variáveis do programa.

Na sequência, essas operações da HI vão sendo enviadas ao escalonador que controla a execução, na ordem em que estão na HI:

- A cada operação de r ou w que chega, o escalonador vai verificando se pode ser executada ou não, seguindo o algoritmo do protocolo de 2PL Strict: se a operação pode receber o lock adequado (compartilhado ou exclusivo, ou upgrade de lock), concede, e executa (se for w atualiza o valor da variável/dado) - quando uma operação pode ser executada, ela é colocada na HF (história final da execução). Se a operação não pode ser executada, coloca a operação (e por consequência a transação) em delay;

- quando chega um commit, libera os locks daquela transação, e verifica se pode tirar alguma transação do delay (conceder o lock que ela precisa para continuar) e seguir sua execução;

- verifica se há deadlock: se sim, abortar uma das transações (definir um critério para a escolha de qual abortar), retirar suas operações da HF, e colocar a transação novamente em execução no final da HI.

Quando uma operação pode ser executada, ela é colocada na HF (história final da execução). Quando uma operação não pode ser executada e a transação tem que ser abortada, se há operações anteriores dessa transação que já estavam na HF, então elas tem que ser retiradas.

No final, a sequência de operações executadas está na HF (a ordem das operações das transações na HF pode ser diferente da ordem em que elas foram fornecidas na HI).

O programa deve exibir a HF: de preferência sua construção passo a passo, retirando cada possível operação da HI e avaliando sua colocação (ou não) na HF.



Observações:

- os locks e unlocks são colocados pelo simulador, não fazem parte da HI.

- apresentar os deadlocks e explicar como foram tratados (detectados, solução escolhida)

- O banco de dados a ser utilizado pelas transações (dados para read e write) pode ser simulado por um conjunto de variáveis em memória (não precisa estar em arquivo), e é composto pelos dados (variáveis) utilizados nas transações.



Para entregar/apresentar (upload no AVA ):

Relatório: Fazer uma pequena descrição textual do trabalho realizado, descrevendo:

características implementadas e não implementadas

como é o tratamento de deadlocks
como deve ser a entrada dos dados

o que é gerado como saída de dados.

estrutura de dados para armazenar: as transações, as histórias, o controle de execução e os dados, como são gerenciadas as concessões e liberações de locks (tabela de locks)

Implementação:

cópia do código fonte

executável (se for o caso)

Apresentação: 20 ou 27/10/2026
```

---

## 🎯 Síntese dos Requisitos e Mapeamento da Solução

### 1. Protocolo Strict 2PL (Two-Phase Locking Estrito)
- **Operações da HI:** Leitura (`r`), Escrita (`w`), Commit (`c`).
- **Locks Dinâmicos:** Inseridos autonomamente pelo escalonador (não fazem parte da HI).
- **Modos de Bloqueio:** Compartilhado ($S$) para leituras e Exclusivo ($X$) para escritas.
- **Upgrade de Lock ($S \rightarrow X$):** Promove o bloqueio se a transação for a única detentora; caso contrário, enfileira em delay.
- **Liberação Estrita:** Todos os bloqueios são retidos até o momento do commit da transação. Ao comitar, desperta as transações retidas na fila FIFO.

### 2. Tratamento Completo de Deadlocks
- **Detecção:** Construção dinâmica do Grafo de Espera (*Wait-For Graph - WFG*), identificando ciclos direcionados via algoritmo de Busca em Profundidade (DFS) com coloração de 3 estados.
- **Seleção de Vítima:** 5 critérios configuráveis (menor quantidade de operações na HF, transação mais jovem, transação mais antiga, solicitante mais recente, menos locks detidos).
- **Rollback Transacional:** Reversão dos valores alterados no banco de dados através do Undo Log.
- **Expurgo e Re-escalonamento:** Operações da vítima são expurgadas da HF, seus bloqueios liberados e a transação integral é reinserida no fim da HI.

### 3. Visualização Passo a Passo da HF
- Exibição rica no terminal com cores ANSI, mostrando:
  - Operação atual avaliada e diagnóstico;
  - HI restante;
  - HF construída até o instante;
  - Tabela de Bloqueios (Lock Table);
  - Estado de cada transação (`ATIVA`, `DELAY`, `COMMITTED`, `ABORTADA`);
  - Grafo de Espera (WFG);
  - Estado dos dados no banco.

### 4. Requisitos Específicos Adicionais Atendidos
- **Orientação a Objetos Pura (OO):** Modelagem com classes, herança, polimorfismo (`TOperation`, `TReadOperation`, `TWriteOperation`, `TCommitOperation`, `TAbortOperation`, `THistory`, `TLockManager`, `TWaitForGraph`, `TDatabase`, `TScheduler`).
- **Compatibilidade Lazarus IDE:** Arquivos de projeto oficiais [`escalonador.lpi`](file:///home/rafinha/Projetos/escalonador-de-transacoes/escalonador.lpi) e [`escalonador.lpr`](file:///home/rafinha/Projetos/escalonador-de-transacoes/escalonador.lpr), compiláveis via IDE e `lazbuild`.
- **Persistência Real no PostgreSQL:** Suporte opcional a banco relacional real via [`udmDatabase.pas`](file:///home/rafinha/Projetos/escalonador-de-transacoes/src/udmDatabase.pas) (`TDataModule`) e [`uPostgresDatabase.pas`](file:///home/rafinha/Projetos/escalonador-de-transacoes/src/uPostgresDatabase.pas).
- **Testes Automatizados:** 47 testes unitários e de integração cobrindo 100% dos requisitos.

---

## 📚 Documentos Relacionados
- [`RELATORIO.md`](file:///home/rafinha/Projetos/escalonador-de-transacoes/RELATORIO.md) — Relatório acadêmico formal completo pronto para envio no AVA.
- [`README.md`](file:///home/rafinha/Projetos/escalonador-de-transacoes/README.md) — Guia de instalação, compilação, execução e uso do simulador.
