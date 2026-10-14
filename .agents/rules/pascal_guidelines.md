# Regras de Codificação em Object Pascal e Lazarus

1. **Modo do Compilador:**
   - Toda unidade deve iniciar com `{$mode objfpc}{$H+}` para garantir sintaxe orientada a objetos moderna e strings dinâmicas ANSI.

2. **Gerenciamento de Ciclo de Vida:**
   - Sempre utilize construtores e destruidores padrão:
     ```pascal
     constructor Create(...);
     destructor Destroy; override;
     ```
   - Em destruidores, sempre libere recursos internos antes de chamar `inherited Destroy;`.
   - Utilize blocos `try ... finally` para garantir desalocação de objetos temporários.

3. **Herança e Polimorfismo:**
   - Métodos da classe base que admitem especialização devem ser declarados como `virtual;` (ou `virtual; abstract;`).
   - Métodos derivados que implementam comportamento específico devem conter a diretiva `override;`.

4. **Tratamento de Coleções:**
   - Utilize `TObjectList` da unidade `Contnrs` ou `fgl.TFPGObjectList`.
   - Defina explicitamente o parâmetro `AOwnsObjects` no construtor de `TObjectList` para documentar quem é o proprietário dos dados em memória.
   - Para transferir objetos entre listas proprietárias, clone a instância (`Op.Clone`).

5. **DataModules no Lazarus:**
   - Em classes herdadas de `TDataModule`, ao criar instâncias dinamicamente sem o streaming LFM do LCL, utilize `inherited CreateNew(AOwner, 0);` no construtor. Isso permite que a mesma classe funcione em modo terminal puro e dentro do designer visual do Lazarus.
