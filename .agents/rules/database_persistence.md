# Regras da Camada de Banco de Dados e Persistência

1. **Abstração Base (`TDatabase`):**
   - O escalonador deve ser acoplado exclusivamente à classe base abstrata `TDatabase`.
   - Todas as operações de leitura, escrita, commit, rollback e auditoria devem ser despachadas através dos métodos virtuais de `TDatabase`.

2. **Backend em Memória (RAM):**
   - Implementado diretamente em `TDatabase` (`uDatabase.pas`).
   - Mantém as variáveis na lista `FVars: TObjectList` (`TDatabaseVariable`).
   - Mantém o histórico reversível no `FUndoLog: TObjectList` (`TUndoEntry`).
   - O rollback percorre o Undo Log em ordem inversa (LIFO) e restaura o `OldValue`.

3. **Backend Persistente no PostgreSQL:**
   - Implementado em `TPostgresDatabase` (`uPostgresDatabase.pas`) que delega ao DataModule `TdmDatabase` (`udmDatabase.pas`).
   - Utiliza os componentes nativos do Free Pascal / Lazarus (`sqldb` / `pqconnection`).
   - Tabelas gerenciadas:
     - `simulador_dados` (estado consolidado das variáveis)
     - `simulador_undo_log` (histórico de alterações por transação)
     - `simulador_historico_execucoes` (trilha de auditoria passo a passo)
   - Conecta-se via socket local (`HostName := ''`) com o usuário da máquina (`rafinha`) e banco `escalonador_sgbd`.
