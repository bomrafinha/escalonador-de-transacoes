---
name: lazarus-build
description: >-
  Use this skill when compiling, testing, or building the Lazarus project (escalonador.lpi),
  validating DataModules, inspecting compiler flags, or preparing the project for Lazarus IDE import.
---

# Procedimentos de Compilação e Lazarus IDE

Este guia descreve o pipeline de compilação com `fpc` e `lazbuild`, manutenção dos arquivos de projeto do Lazarus e validação contínua.

## Pipeline de Compilação

### 1. Compilação via Makefile
O `Makefile` gerencia a compilação do executável principal e da bateria de testes:

```bash
# Limpeza completa de binários e artefatos intermediários (.o, .ppu)
make clean

# Compilação padrão (gera bin/simulador e bin/test_suite)
make

# Compilação oficial pelo Lazarus (lazbuild escalonador.lpi)
make lazarus

# Execução da bateria completa de testes automatizados (47 testes)
make test
```

### 2. Compilação Direta pelo Free Pascal Compiler (`fpc`)
Caso deseje compilar manualmente sem o `make`:

```bash
# Compilar o simulador:
fpc -Mobjfpc -Sh -O2 -Fusrc escalonador.lpr -obin/simulador

# Compilar a bateria de testes:
fpc -Mobjfpc -Sh -O2 -Fusrc tests/test_suite.pas -obin/test_suite
```

### 3. Abertura e Execução no Lazarus IDE
Para abrir o projeto na interface gráfica do Lazarus:
1. Abra o Lazarus (`lazarus-ide` ou `lazarus &`);
2. Vá em **Projeto** $\rightarrow$ **Abrir Projeto...**;
3. Selecione o arquivo `escalonador.lpi` na raiz do repositório;
4. Para visualizar o DataModule no Designer Visual, abra `src/udmDatabase.pas` e pressione **F12**;
5. Para compilar e executar com depurador ativo, pressione **F9**.

## Estrutura do Projeto Lazarus
- `escalonador.lpr`: Ponto de entrada do programa.
- `escalonador.lpi`: Metadados do projeto Lazarus (unidades registradas, flags de compilação, otimizações).
- `src/udmDatabase.pas` e `src/udmDatabase.lfm`: DataModule registrado com suporte ao visual designer.
