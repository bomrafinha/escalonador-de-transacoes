# =============================================================================
# Makefile - Simulador de Escalonador de Transações por Strict 2PL (SGBD)
# Compilador: Free Pascal Compiler (fpc)
# =============================================================================

FPC = fpc
FPC_FLAGS = -Mobjfpc -Sh -O2 -Fusrc -FEbin -FUbin/obj

SRC_DIR = src
TEST_DIR = tests
BIN_DIR = bin
OBJ_DIR = bin/obj

TARGET = $(BIN_DIR)/simulador
TEST_TARGET = $(BIN_DIR)/test_suite

SRCS = $(SRC_DIR)/uTypes.pas \
       $(SRC_DIR)/uDatabase.pas \
       $(SRC_DIR)/uLockManager.pas \
       $(SRC_DIR)/uDeadlockDetector.pas \
       $(SRC_DIR)/uParser.pas \
       $(SRC_DIR)/uScheduler.pas \
       $(SRC_DIR)/uUI.pas \
       $(SRC_DIR)/simulador.pas

TEST_SRCS = $(TEST_DIR)/test_suite.pas

.PHONY: all clean test run help directories

all: directories $(TARGET) $(TEST_TARGET)
	@echo "Compilação concluída com sucesso!"

directories:
	@mkdir -p $(BIN_DIR) $(OBJ_DIR)

$(TARGET): $(SRCS) | directories
	@echo "Compilando Simulador..."
	$(FPC) $(FPC_FLAGS) $(SRC_DIR)/simulador.pas -o$(TARGET)

$(TEST_TARGET): $(TEST_SRCS) $(SRCS) | directories
	@echo "Compilando Bateria de Testes..."
	$(FPC) $(FPC_FLAGS) $(TEST_DIR)/test_suite.pas -o$(TEST_TARGET)

test: $(TEST_TARGET)
	@echo "Executando Bateria de Testes..."
	@$(TEST_TARGET)

run: $(TARGET)
	@$(TARGET)

clean:
	@echo "Limpando artefatos de compilação..."
	@rm -rf $(BIN_DIR)
	@rm -f src/*.o src/*.ppu tests/*.o tests/*.ppu
	@echo "Limpeza concluída."

help:
	@echo "Comandos disponíveis no Makefile:"
	@echo "  make         - Compila o simulador e a suíte de testes"
	@echo "  make run     - Compila e executa o simulador em modo interativo"
	@echo "  make test    - Compila e executa a bateria de 37 testes automatizados"
	@echo "  make clean   - Remove binários e arquivos intermediários (.o, .ppu)"
	@echo "  make help    - Exibe esta mensagem de ajuda"
