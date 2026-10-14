# Regras do Protocolo Strict 2PL e Deadlock

1. **Atribuição Autônoma de Bloqueios:**
   - Transações nunca solicitam locks diretamente na entrada da História Inicial (HI).
   - O escalonador intercepta leituras (`r`) e gera requisição de Lock Compartilhado ($S$).
   - O escalonador intercepta escritas (`w`) e gera requisição de Lock Exclusivo ($X$).

2. **Upgrades de Bloqueio ($S \rightarrow X$):**
   - Quando uma transação que já detém lock compartilhado $S(x)$ solicita escrita $w(x)$, o escalonador deve tentar promover o bloqueio existente para exclusivo $X(x)$.
   - O upgrade só pode ser concedido de imediato se a transação solicitante for a **única detentora** do lock compartilhado naquele recurso.
   - Se houver outros detentores de $S(x)$, a transação solicitante entra em `DELAY` com requisição pendente de upgrade $X$.

3. **Grafo de Espera (WFG) e Deadlock:**
   - Aresta $T_i \rightarrow T_j$ significa que $T_i$ está em delay aguardando um recurso detido por $T_j$.
   - A detecção de ciclos direcionados é disparada a cada nova dependência via Busca em Profundidade (DFS).
   - Ao detectar ciclo, a seleção de vítima deve respeitar o critério configurado (`TVictimCriterion`).
   - A vítima é abortada: executa rollback no banco de dados via Undo Log, tem todas as suas operações removidas da HF e sua história original integral é reinserida no fim da fila HI.
   - Os locks da vítima são imediatamente liberados para destravar o restante do ciclo.

4. **Liberação Estrita no Commit:**
   - Nenhum bloqueio pode ser liberado durante a fase ativa ou de delay da transação.
   - Todos os bloqueios são mantidos até a operação de `commit` (`Strict 2PL`).
   - No momento do commit, todos os recursos detidos pela transação são liberados em lote, despertando os processos da fila em ordem FIFO.
