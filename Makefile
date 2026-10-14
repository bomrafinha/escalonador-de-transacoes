# =============================================================================
# Makefile - Simulador de Escalonador de Transações por Strict 2PL (SGBD)
# Compatível com Free Pascal Compiler (fpc) e Lazarus IDE (lazbuild)
# =============================================================================

FPC = fpc
FPC_FLAGS = -Mobjfpc -Sh -O2 -Fusrc -FEbin -FUbin/obj

SRC_DIR = src
TEST_DIR = tests
BIN_DIR = bin
OBJ_DIR = bin/obj

TARGET = $(BIN_DIR)/simulador
TEST_TARGET = $(BIN_DIR)/test_suite
LAZARUS_TARGET = $(BIN_DIR)/escalonador

SRCS = $(SRC_DIR)/uTypes.pas \
       $(SRC_DIR)/uLogger.pas \
       $(SRC_DIR)/uDatabase.pas \
       $(SRC_DIR)/udmDatabase.pas \
       $(SRC_DIR)/uPostgresDatabase.pas \
       $(SRC_DIR)/uLockManager.pas \
       $(SRC_DIR)/uDeadlockDetector.pas \
       $(SRC_DIR)/uParser.pas \
       $(SRC_DIR)/uScheduler.pas \
       $(SRC_DIR)/uUI.pas \
       $(SRC_DIR)/simulador.pas

TEST_SRCS = $(TEST_DIR)/test_suite.pas

.PHONY: all clean test run lazarus help directories

all: directories $(TARGET) $(TEST_TARGET)
	@echo "Compilação concluída com sucesso!"

directories:
	@mkdir -p $(BIN_DIR) $(OBJ_DIR)

$(TARGET): $(SRCS) escalonador.lpr | directories
	@echo "Compilando Simulador (via fpc)..."
	@$(FPC) $(FPC_FLAGS) escalonador.lpr -o$(TARGET)

$(TEST_TARGET): $(TEST_SRCS) $(SRCS) | directories
	@echo "Compilando Bateria de Testes..."
	@$(FPC) $(FPC_FLAGS) $(TEST_DIR)/test_suite.pas -o$(TEST_TARGET)

test: $(TEST_TARGET)
	@echo "Executando Bateria de Testes..."
	@$(TEST_TARGET)

run: $(TARGET)
	@$(TARGET)

lazarus: escalonador.lpi escalonador.lpr | directories
	@echo "Compilando via Lazarus (lazbuild)..."
	@lazbuild escalonador.lpi

clean:
	@echo "Limpando artefatos de compilação..."
	@rm -rf $(BIN_DIR)
	@rm -f src/*.o src/*.ppu tests/*.o tests/*.ppu *.o *.ppu *.compiled
	@echo "Limpeza concluída."

help:
	@echo "Comandos disponíveis no Makefile:"
	@echo "  make         - Compila o simulador e a suíte de testes (fpc)"
	@echo "  make run     - Executa o simulador em modo interativo"
	@echo "  make test    - Compila e executa a bateria de 47 testes automatizados"
	@echo "  make lazarus - Compila o projeto Lazarus usando lazbuild"
	@echo "  make clean   - Remove binários e arquivos intermediários (.o, .ppu)"
	@echo "  make help    - Exibe esta mensagem de ajuda"
