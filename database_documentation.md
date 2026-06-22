# Documentação de Modelagem e Arquitetura de Banco de Dados

Esta documentação descreve a arquitetura de persistência, modelagem de dados e decisões de design aplicadas ao protótipo do sistema **Koppa**. O sistema baseia-se em uma arquitetura híbrida de sincronização entre um banco de dados relacional distribuído na nuvem e um banco de dados local embarcado, garantindo o funcionamento do aplicativo no modo offline-first.

---

## 1. Visão Geral da Arquitetura Híbrida

O projeto adota uma arquitetura de banco de dados dual, dividida entre:
1. **Banco na Nuvem (Cloud Database):** Implementado no PostgreSQL (hospedado no NeonDB). Atua como a "Fonte Única da Verdade" (Single Source of Truth), consolidando as informações multi-tenant, índices vetoriais para busca semântica (RAG) e backups centralizados.
2. **Banco Local (Local Database):** Implementado em SQLite (usando o motor rápido `bun:sqlite`). Fica embarcado no cliente (desktop ou CLI), permitindo operações de escrita de alta performance e leitura instantânea sem latência de rede. As alterações locais são enfileiradas e sincronizadas com a nuvem quando há conexão disponível.

```mermaid
graph TD
    subgraph Cliente Local (SQLite)
        A[local_editais] --- B[local_arp_sessions]
        B --- C[local_arp_proposals]
        B --- D[local_arp_items]
        B --- E[local_arp_documents]
        F[local_audit_log]
    end

    subgraph Nuvem Cloud (PostgreSQL)
        U[users] --- DO[documents]
        DO --- CH[chunks]
        U --- S[sessions]
        S --- CM[chat_messages]
        T[tender_sessions] --- TP[tender_proposals]
        TP --- TI[tender_items]
    end

    Cliente Local (SQLite) <.==> |Sincronizador / API Ponte| Nuvem Cloud (PostgreSQL)
```

---

## 2. Dicionário de Dados: Banco na Nuvem (PostgreSQL)

O banco de dados na nuvem é composto por 19 tabelas principais estruturadas na Terceira Forma Normal (3FN), com índices focados em busca e chaves estrangeiras com ações de integridade em cascata (`ON DELETE CASCADE`).

### 2.1 Tabela `users`
* **Propósito:** Armazenamento central dos usuários da plataforma, suas credenciais criptografadas e timestamps de auditoria.
* **Campos Principais:**
  - `id` (UUID, PK): Identificador único universal.
  - `email` (VARCHAR, Unique): E-mail do usuário para login.
  - `hashed_password` (TEXT): Hash de segurança da senha (com salt).

### 2.2 Tabela `documents`
* **Propósito:** Registro dos metadados de documentos (como arquivos PDF de Editais e Termos de Referência) enviados pelos usuários.
* **Campos Principais:**
  - `doc_id` (VARCHAR(12), PK): ID curto de 12 caracteres otimizado para URLs.
  - `content_hash` (VARCHAR(64)): Hash SHA-256 do arquivo físico para prevenção de duplicidade (deduplicação ativa por usuário).
  - `status` (VARCHAR(20)): Estado do pipeline de ingestão (`pending`, `processing`, `completed`, `failed`).
  - `metadata` (JSONB): Campo semiestruturado para flexibilidade de metadados externos.

### 2.3 Tabela `chunks`
* **Propósito:** Fragmentos textuais gerados a partir do particionamento de documentos para alimentação do motor de RAG (Retrieval-Augmented Generation).
* **Campos Principais:**
  - `doc_id` (VARCHAR(12), FK): Referência ao documento original.
  - `content` (TEXT): Bloco de texto plano correspondente ao fragmento.
  - `embedding` (TEXT / VECTOR): Vetor de 1536 dimensões (OpenAI embeddings) para buscas de similaridade de cosseno.

### 2.4 Tabela `job_queue`
* **Propósito:** Fila transacional para processamento assíncrono de arquivos e tarefas pesadas em background.
* **Campos Principais:**
  - `id` (UUID, PK): ID único do Job.
  - `type` (TEXT): Tipo do processamento (ex: `pdf-ingestion`, `arp-generation`).
  - `status` (VARCHAR(20)): Status (`pending`, `processing`, `completed`, `failed`).
  - `priority` (INTEGER): Peso para ordenação de execução na fila.
  - `retry_count` / `max_retries`: Controle de resiliência e tentativas em caso de erro.

### 2.5 Tabela `sessions`
* **Propósito:** Sessões ou threads de chat onde os usuários interagem com assistentes baseados em documentos.
* **Campos Principais:**
  - `session_id` (UUID, PK): Identificador da conversa.
  - `user_email` (TEXT) e `space_name` (TEXT): Chave única composta para restaurar sessões por espaço de trabalho.
  - `active_doc_id` (VARCHAR(12)): Documento ativado no contexto atual da conversa.

### 2.6 Tabelas `access_tokens` e `refresh_tokens`
* **Propósito:** Suporte ao protocolo OAuth2/JWT para sessões de API seguras e revogáveis.
* **Campos Principais:**
  - `token` (PK): O hash do token.
  - `user_id` (UUID, FK): Vínculo ao usuário dono da chave.
  - `family_id` (UUID em `refresh_tokens`): Controle de rotação de chaves para identificar roubo de token.

### 2.7 Tabela `chat_messages`
* **Propósito:** Histórico de conversas ligando mensagens (User e Assistant) aos documentos RAG para manter a memória de contexto do LLM.
* **Campos Principais:**
  - `doc_id` (FK): Documento associado à pergunta/resposta.
  - `role` (VARCHAR(20)): Autor da mensagem (`user`, `assistant`, `system`).
  - `content` (TEXT): O texto da conversa.

### 2.8 Tabelas `media_assets` e `document_media_links`
* **Propósito:** Catálogo de mídias geradas (como áudios ou imagens explicativas do edital) e a tabela N:N que associa esses ativos aos documentos de origem.

### 2.9 Tabelas `sanitized_documents` e `sanitization_audit_log`
* **Propósito:** Conformidade estrita com a LGPD (Lei Geral de Proteção de Dados). Armazena documentos mascarados com criptografia de envelope (AES-256-GCM) e um log de auditoria imutável criptograficamente encadeado.
* **Campos Principais de Auditoria:**
  - `event_signature` (VARCHAR(128)): Assinatura digital que combina dados do evento corrente com a assinatura anterior (encadeamento em estilo blockchain).

### 2.10 Tabelas do Tender System (`tender_sessions`, `tender_proposals`, `tender_items`, `tender_documents`)
* **Propósito:** Mapeamento de propostas comerciais de fornecedores em pregões licitatórios.
  - `tender_sessions`: Representa o edital sob análise de concorrência.
  - `tender_proposals`: Proposta física consolidada de cada empresa.
  - `tender_items`: Desmembramento dos itens (descrição, quantidade, valor unitário) oferecidos pelas empresas competidoras.

### 2.11 Tabelas de Controle (`cost_ledger`, `paros_operations`, `media_asset_transfers`)
* **Propósito:** Controle de custos de chamadas de API de IA (`cost_ledger`) e rastreabilidade de processamento e transferência física de arquivos.

---

## 3. Dicionário de Dados: Banco Local (SQLite)

O banco de dados SQLite local foca em otimizar a experiência do usuário em modo offline, registrando as sessões de extração locais e permitindo posterior sincronização.

### 3.1 Tabela `local_editais`
* **Propósito:** Espelho local simplificado dos documentos sob análise do usuário.
* **Campo Especial:** `sync_status` (valores: `generating`, `synced`, `modified`). Define se a alteração foi propagada para a nuvem.

### 3.2 Tabela `local_arp_sessions`
* **Propósito:** Sessões locais de montagem de Atas de Registro de Preços, contendo o caminho físico do diretório de trabalho do usuário (`workspace_path`).

### 3.3 Tabelas `local_arp_documents`, `local_arp_proposals` e `local_arp_items`
* **Propósito:** Armazenamento offline dos arquivos PDF de propostas dos concorrentes, dados de CNPJ extraídos e precificação de itens antes da homologação final.

### 3.4 Tabela `local_audit_log`
* **Propósito:** Log local de auditoria de alterações (criação, edição, exclusão). Garante a integridade e auditoria de ações do usuário mesmo quando sem internet.

---

## 4. Modelo Entidade-Relacionamento (MER)

O diagrama a seguir detalha o relacionamento lógico das tabelas na nuvem (PostgreSQL) com cardinalidades e chaves estrangeiras:

```mermaid
erDiagram
    users ||--o{ documents : "envia"
    users ||--o{ access_tokens : "possui"
    users ||--o{ refresh_tokens : "possui"
    users ||--o{ tender_sessions : "gerencia"
    users ||--o{ cost_ledger : "gera_custo"
    users ||--o{ sanitized_documents : "criptografa"
    
    documents ||--o{ chunks : "particionado_em"
    documents ||--o{ chat_messages : "contextualiza"
    documents ||--o{ document_media_links : "vincula"
    media_assets ||--o{ document_media_links : "vinculado_por"
    
    tender_sessions ||--o{ tender_proposals : "contem"
    tender_sessions ||--o{ tender_documents : "possui"
    tender_sessions ||--o{ tender_items : "compoe"
    
    tender_proposals ||--o{ tender_items : "especifica"
    
    sanitized_documents ||--o{ sanitization_audit_log : "auditado_por"
    
    users {
        uuid id PK
        varchar email UK
        text hashed_password
        varchar name
        timestamptz created_at
    }
    
    documents {
        varchar doc_id PK
        text filename
        bytea content
        varchar content_hash
        numeric file_size_mb
        varchar status
        uuid user_id FK
        jsonb metadata
        timestamptz created_at
    }
    
    chunks {
        serial id PK
        varchar doc_id FK
        text content
        text embedding
    }
    
    tender_sessions {
        uuid id PK
        uuid user_id FK
        varchar pregao_numero
        text objeto
        varchar status
    }
    
    tender_proposals {
        uuid id PK
        uuid session_id FK
        uuid user_id FK
        text empresa_nome
        varchar cnpj
    }
    
    tender_items {
        uuid id PK
        uuid session_id FK
        uuid proposal_id FK
        text descricao
        numeric quantidade
        numeric valor_unitario
    }
```

---

## 5. Padrões de Projeto e Otimizações de Banco de Dados

### 5.1 Concorrência e Conflitos com `SKIP LOCKED`
Para a tabela `job_queue` de segundo plano, múltiplos servidores (workers) podem tentar buscar tarefas pendentes ao mesmo tempo. Se fizéssemos um `SELECT` simples e depois um `UPDATE`, teríamos uma condição de corrida (Race Condition).
A arquitetura implementa o comando:
```sql
SELECT id FROM job_queue 
WHERE status = 'pending' 
FOR UPDATE SKIP LOCKED 
LIMIT 1;
```
* **O que faz:** O `FOR UPDATE` adquire um bloqueio (lock) de escrita na linha selecionada. O `SKIP LOCKED` faz com que outros servidores que tentem a mesma consulta ignorem aquela linha e passem para a próxima tarefa livre. Isso elimina conflitos concorrentes sem travar o processamento da fila.

### 5.2 Resiliência Concorrente com Travas Consultivas (Advisory Locks)
Na inicialização do backend em Python, múltiplos processos paralelos podem tentar criar as tabelas do banco ao mesmo tempo, gerando erros catastróficos de conflito de DDL (Data Definition Language). 
O adaptador resolve isso utilizando **PostgreSQL Advisory Locks** em nível de sessão:
```python
await conn.execute("SELECT pg_advisory_lock($1)", LOCK_ID)
try:
    # Executa a verificação e criação de tabelas
finally:
    await conn.execute("SELECT pg_advisory_unlock($1)", LOCK_ID)
```
Isso cria um semáforo distribuído diretamente no motor do PostgreSQL, independente de qual instância do backend disparou a requisição.

### 5.3 Otimização Local SQLite com WAL e Prepared Statements
Para obter o máximo de vazão e velocidade no banco embarcado local:
1. **PRAGMA journal_mode = WAL;**
   - Transforma o log do SQLite em Write-Ahead Logging. As operações de leitura podem ocorrer em paralelo a operações de escrita sem bloqueios mútuos, acelerando muito a interface do aplicativo desktop.
2. **Prepared Statements (`db.prepare(...)`):**
   - No arquivo `helpers.ts`, as queries de inserção e atualização são preparadas e pré-compiladas em memória pelo SQLite. Isso reduz o overhead de parsing do SQL a cada inserção do loop de importação.
