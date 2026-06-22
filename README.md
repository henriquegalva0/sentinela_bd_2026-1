# Protótipo de Arquitetura de Banco de Dados: Nuvem vs Local (Koppa Engine)

Este repositório apresenta o protótipo e Proof of Concept (PoC) da arquitetura de persistência e persistência híbrida desenvolvida para o projeto **Koppa**. O objetivo acadêmico deste demonstrador é exemplificar como coordenar um banco de dados relacional distribuído na nuvem com um banco de dados local embarcado leve para atingir consistência, escalabilidade e resiliência offline-first.

---

## 1. Arquitetura do Sistema: Divisão Nuvem vs Local

O modelo arquitetural do sistema é baseado na descentralização inteligente dos dados, separando o processamento pesado na nuvem do consumo e interações na borda (edge):

```
                       ┌─────────────────────────────┐
                       │   Nuvem (Neon PostgreSQL)   │
                       │   - Users & Sessions        │
                       │   - RAG Indices & Chunks    │
                       │   - Audit Logs & Processing │
                       └──────────────┬──────────────┘
                                      ▲
                                      │ Sincronização via API
                                      ▼
                       ┌─────────────────────────────┐
                       │   Local SQLite (Embedded)   │
                       │   - offline work            │
                       │   - fast disk writes        │
                       │   - Audit Log offline       │
                       └─────────────────────────────┘
```

### 1.1 Persistência na Nuvem (PostgreSQL)
Implementada com o **PostgreSQL** hospedado na nuvem (NeonDB). É a base canônica de dados do sistema global. Ela gerencia o controle de acessos (JWT), o armazenamento de chunks textuais de alta granularidade e embeddings para consultas vetoriais (RAG), o gerenciamento seguro e criptografado de dados pessoais (LGPD) e a fila de processamento pesado em segundo plano.

### 1.2 Persistência Local (SQLite)
Implementada com o **SQLite** no ambiente do cliente (Desktop/CLI). Permite a importação instantânea de arquivos, salvamento de rascunhos de Atas de Registro de Preços (ARP), e registros locais de auditoria de alterações. Isso garante latência zero na interface gráfica do usuário, mesmo quando a internet está lenta ou inexistente.

---

## 2. Estrutura do Repositório e Função dos Arquivos

O projeto está organizado de forma estrita em dois componentes:

```
├── README.md                          # Explicação arquitetural acadêmica do projeto
├── database_documentation.md          # Dicionário de dados, MER e fundamentos teóricos
├── nuvem/                             # Componentes da persistência centralizada
│   ├── create_database.sql            # Schema DDL completo do PostgreSQL na nuvem
│   ├── connection.py                  # Gerenciador de conexões, pools e transações (Python)
│   └── storage.py                     # Funções CRUD e controle de concorrência (Python)
└── local/                             # Componentes da persistência embarcada
    ├── state.ts                       # Inicialização do SQLite local e DDL V5 (TypeScript)
    ├── helpers.ts                     # Prepared Statements e sanitização de dados (TypeScript)
    └── teste_demonstracao.ts          # Script executável de validação das transações (TypeScript)
```

### Detalhamento dos Códigos:

1. **`nuvem/connection.py`:** Módulo em Python que gerencia as conexões físicas com a nuvem. Ele suporta o driver assíncrono preferencial `asyncpg` e possui fallback automatizado para `psycopg2` em caso de incompatibilidade de SSL ou falhas de rede. Fornece o context manager `transaction()` que gerencia o início de transações ACID e realiza rollback automático em caso de exceções no código da aplicação.
2. **`nuvem/storage.py`:** Camada de persistência (CRUD) em Python que abstrai as operações relacionais complexas de usuários, documentos, chunks RAG, histórico de chat e tarefas de processamento. Apresenta estratégias avançadas de concorrência como `SKIP LOCKED` para leitura e reserva atômica de Jobs concorrentes.
3. **`local/state.ts`:** Módulo em TypeScript que cria e abre o arquivo físico de banco de dados SQLite local (`local_koppa.db`). Ele define a estrutura de tabelas do V5 (Editais, Propostas, Itens e Logs de Auditoria) e ativa o modo **WAL (Write-Ahead Logging)** para permitir concorrência rápida de leitura/escrita local.
4. **`local/helpers.ts`:** Classe utilitária local que compila e gerencia **Prepared Statements** pré-compilados no SQLite para aumentar o rendimento das escritas offline. Implementa funções de sanitização gramatical de licitações e "autocura" de arquivos XML quebrados por formatação do LibreOffice.

---

## 3. Guia de Execução da Demonstração Prática

Para que o professor possa testar a consistência transacional da persistência local sem precisar configurar chaves de banco de dados na nuvem, criamos o script `local/teste_demonstracao.ts`. Ele opera sobre o banco de dados SQLite físico no diretório do projeto e executa um ciclo completo de inserção, sanitização, atualização e auditoria.

### Pré-requisitos
Ter o runtime **Bun** instalado em sua máquina. O Bun foi escolhido por possuir o motor nativo e ultrarápido `bun:sqlite`. 

*Se não tiver o Bun instalado:*
- **Windows (PowerShell):**
  ```powershell
  powershell -c "irm bun.sh/install.ps1 | iex"
  ```
- **macOS / Linux:**
  ```bash
  curl -fsSL https://bun.sh/install | bash
  ```

### Como Executar

1. Abra o terminal na raiz da pasta do projeto (`bancodedados`).
2. Execute o script de testes com o comando:
   ```bash
   bun run local/teste_demonstracao.ts
   ```

### O que o teste demonstrará na prática:
1. **Abertura do Banco SQLite:** O Bun criará o arquivo `local_koppa.db` no diretório e rodará as definições do schema V5.
2. **Inserção com Prepared Statements:** Insere um Edital bruto recebido na tabela `local_editais`.
3. **Log de Auditoria:** Grava um registro na tabela `local_audit_log` marcando o evento de criação.
4. **Sanitização de Dados:** O helper de sanitização pegará um texto de objeto de licitação poluído com jargões burocráticos e o limpará de forma automática.
5. **Atualização Relacional:** Atualiza o registro no banco local aplicando o objeto sanitizado e alterando o estado de sincronia para `'synced'`.
6. **Log de Auditoria de Modificação:** Registra o campo editado, o valor anterior e o novo valor no log de auditoria local.
7. **Exibição dos Dados:** O script realiza um `SELECT` em ambas as tabelas e renderiza o estado físico das tabelas diretamente em tabelas formatadas no console.
