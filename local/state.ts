/**
 * local/state.ts
 *
 * Configuração e inicialização da persistência local (SQLite):
 * - Inicializa a conexão com o banco SQLite em disco usando bun:sqlite.
 * - Define a estrutura de tabelas do V5 (Editais, Sessões ARP, Propostas, Itens e Auditoria Local).
 * - Remove dependências externas de produção (Supabase, Chokidar, utilitários locais).
 */

import { Database } from 'bun:sqlite';
import { join } from 'path';

// Define o caminho físico para o arquivo de banco de dados SQLite local
const LOCAL_DB_PATH = join(process.cwd(), 'local_koppa.db');

console.log(`[LOCAL DB] 🔌 Inicializando persistência local SQLite em: ${LOCAL_DB_PATH}`);
export const localDb = new Database(LOCAL_DB_PATH);

// Configurações de performance para o SQLite
// WAL (Write-Ahead Logging) permite leituras e escritas concorrentes eficientes
localDb.exec('PRAGMA journal_mode = WAL;');
localDb.exec('PRAGMA foreign_keys = ON;'); // Garante integridade referencial

// Criação do Schema V5 Completo
localDb.exec(`
  -- 1. Tabela de editais locais
  CREATE TABLE IF NOT EXISTS local_editais (
    id                TEXT PRIMARY KEY,
    cloud_doc_id      TEXT,
    sync_status       TEXT NOT NULL DEFAULT 'generating',
    filename          TEXT NOT NULL,
    document_type     TEXT NOT NULL DEFAULT 'edital',
    modalidade        TEXT,
    objeto            TEXT,
    orgao             TEXT,
    valor_estimado    TEXT,
    download_url      TEXT,
    pdf_url           TEXT,
    thumbnail_url     TEXT,
    user_id           TEXT,
    tenant_id         TEXT,
    source_node       TEXT NOT NULL DEFAULT 'koppa-local',
    created_at        TEXT NOT NULL,
    synced_at         TEXT,
    task_id           TEXT,
    data_pregao       TEXT,
    numero_pregao     TEXT,
    numero_proad      TEXT,
    cloud_session_id  TEXT,
    dossier_id        TEXT,
    template_used     TEXT,
    cloud_stats       TEXT,
    cloud_alerts      TEXT
  );

  -- 2. Tabela de sessões de ARP (Ata de Registro de Preços)
  CREATE TABLE IF NOT EXISTS local_arp_sessions (
    id                  TEXT PRIMARY KEY,
    dossier_id          TEXT,
    workspace_path      TEXT NOT NULL,
    status              TEXT DEFAULT 'active',
    extraction_status   TEXT DEFAULT 'idle',
    last_synced_at      TEXT,
    created_at          TEXT NOT NULL
  );

  -- 3. Tabela de documentos vinculados à ARP
  CREATE TABLE IF NOT EXISTS local_arp_documents (
    id                    TEXT PRIMARY KEY,
    session_id            TEXT NOT NULL,
    filename              TEXT NOT NULL,
    file_path             TEXT NOT NULL,
    doc_type              TEXT NOT NULL,
    status                TEXT DEFAULT 'uploaded',
    source_format         TEXT NOT NULL DEFAULT 'pdf',
    parsed_from           TEXT,
    extraction_started_at TEXT,
    extraction_timeout_at TEXT,
    created_at            TEXT NOT NULL,
    FOREIGN KEY(session_id) REFERENCES local_arp_sessions(id) ON DELETE CASCADE
  );

  -- 4. Tabela de propostas extraídas para ARP
  CREATE TABLE IF NOT EXISTS local_arp_proposals (
    id                  TEXT PRIMARY KEY,
    session_id          TEXT NOT NULL,
    empresa_nome        TEXT,
    empresa_cnpj        TEXT,
    representante_nome  TEXT,
    valor_total_cents   INTEGER,
    version             INTEGER DEFAULT 1,
    last_synced_at      TEXT,
    updated_at_cloud    TEXT,
    local_changes       TEXT DEFAULT '{}',
    synced_snapshot     TEXT,
    created_at          TEXT NOT NULL,
    deleted_at          TEXT,
    FOREIGN KEY(session_id) REFERENCES local_arp_sessions(id) ON DELETE CASCADE
  );

  -- 5. Tabela de itens vinculados às propostas de ARP
  CREATE TABLE IF NOT EXISTS local_arp_items (
    id                  TEXT PRIMARY KEY,
    session_id          TEXT NOT NULL,
    proposal_id         TEXT,
    descricao           TEXT,
    quantidade          REAL,
    valor_unitario_microcents INTEGER,
    valor_total_cents   INTEGER,
    version             INTEGER DEFAULT 1,
    last_synced_at      TEXT,
    updated_at_cloud    TEXT,
    local_changes       TEXT DEFAULT '{}',
    synced_snapshot     TEXT,
    created_at          TEXT NOT NULL,
    deleted_at          TEXT,
    FOREIGN KEY(session_id) REFERENCES local_arp_sessions(id) ON DELETE CASCADE
  );

  -- 6. Tabela de ARPs físicas geradas
  CREATE TABLE IF NOT EXISTS local_generated_arps (
    id                              TEXT PRIMARY KEY,
    session_id                      TEXT NOT NULL,
    proposal_id                     TEXT,
    filename                        TEXT NOT NULL,
    file_path                       TEXT NOT NULL,
    is_active                       INTEGER DEFAULT 1,
    proposal_version_at_generation  INTEGER NOT NULL,
    proposal_snapshot               TEXT NOT NULL,
    generated_at                    TEXT NOT NULL,
    FOREIGN KEY(session_id) REFERENCES local_arp_sessions(id) ON DELETE CASCADE
  );

  -- 7. Cache local de templates armazenados em nuvem
  CREATE TABLE IF NOT EXISTS cloud_templates_cache (
    id                  TEXT PRIMARY KEY,
    filename            TEXT NOT NULL,
    category            TEXT NOT NULL,
    flags               TEXT DEFAULT '{}',
    etag                TEXT,
    cached_at           TEXT NOT NULL
  );

  -- 8. Log de auditoria local (Offline-first Audit Log)
  CREATE TABLE IF NOT EXISTS local_audit_log (
    id           TEXT PRIMARY KEY,
    session_id   TEXT NOT NULL,
    entity_type  TEXT NOT NULL,
    entity_id    TEXT NOT NULL,
    action       TEXT NOT NULL,
    field        TEXT,
    old_value    TEXT,
    new_value    TEXT,
    user_id      TEXT,
    occurred_at  TEXT NOT NULL
  );

  -- 9. Histórico de execuções de aprendizado de checklist por inteligência artificial
  CREATE TABLE IF NOT EXISTS checklist_learning_runs (
    id                    TEXT PRIMARY KEY,
    session_id            TEXT NOT NULL,
    documento_definitivo  TEXT,
    acertos_respostas     INTEGER DEFAULT 0,
    total_respostas       INTEGER DEFAULT 0,
    acertos_paginas       INTEGER DEFAULT 0,
    total_paginas         INTEGER DEFAULT 0,
    total_erros           INTEGER DEFAULT 0,
    scorecard_json        TEXT,
    analise_md            TEXT,
    process_metadata      TEXT,
    created_at            TEXT NOT NULL
  );

  -- Índices para otimização das consultas
  CREATE INDEX IF NOT EXISTS idx_local_editais_status ON local_editais(sync_status);
  CREATE INDEX IF NOT EXISTS idx_local_editais_user ON local_editais(user_id);
  CREATE INDEX IF NOT EXISTS idx_proposals_session_id ON local_arp_proposals(session_id);
  CREATE INDEX IF NOT EXISTS idx_items_session_id ON local_arp_items(session_id);
  CREATE INDEX IF NOT EXISTS idx_documents_session_id ON local_arp_documents(session_id);
  CREATE INDEX IF NOT EXISTS idx_generated_arps_session_id ON local_generated_arps(session_id);
  CREATE INDEX IF NOT EXISTS idx_audit_session_id ON local_audit_log(session_id);
  CREATE INDEX IF NOT EXISTS idx_audit_entity_id ON local_audit_log(entity_type, entity_id);
  CREATE INDEX IF NOT EXISTS idx_checklist_learning_session ON checklist_learning_runs(session_id);
`);

console.log("[LOCAL DB] ✅ Tabelas SQLite locais (V5) criadas com sucesso.");

// Logger local simplificado para auditoria diagnóstica
export function logLocalForensic(level: 'INFO' | 'WARN' | 'ERROR' | 'FATAL', component: string, message: string) {
  const prefix = level === 'ERROR' || level === 'FATAL' ? '❌' : level === 'WARN' ? '⚠️' : '✅';
  console.log(`[LOCAL AUDIT][${level}][${component}] ${prefix} ${message}`);
}
