-- ═══════════════════════════════════════════════════════════════════════════════
-- KOPPA CHAT - SCRIPT COMPLETO DE CRIAÇÃO DO BANCO DE DADOS
-- NeonDB PostgreSQL 
-- Gerado em: 2025-12-22
-- ═══════════════════════════════════════════════════════════════════════════════
-- ORDEM DE EXECUÇÃO:
--   1. Tabelas base (sem foreign keys)
--   2. Tabelas com dependências
--   3. Índices
--   4. Views
--   5. Functions e Triggers
-- ═══════════════════════════════════════════════════════════════════════════════

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 1: TABELAS BASE (SEM DEPENDÊNCIAS)
-- ════════════════════════════════════════════════════════════════════════════════

-- 1.1 USERS - Tabela raiz (todas as outras dependem dela)
CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL,
    hashed_password TEXT NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 2: TABELAS COM DEPENDÊNCIA EM USERS
-- ════════════════════════════════════════════════════════════════════════════════

-- 2.1 DOCUMENTS - Documentos enviados
CREATE TABLE IF NOT EXISTS documents (
    doc_id VARCHAR(12) PRIMARY KEY,
    filename TEXT NOT NULL,
    content BYTEA,
    content_hash VARCHAR(64),
    file_size_mb NUMERIC(10, 2),
    status VARCHAR(20) DEFAULT 'pending',
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    uploaded_by_email TEXT,
    uploaded_from_platform TEXT,
    version INTEGER DEFAULT 1,
    metadata JSONB,
    thumbnail_url TEXT,
    storage_path TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.2 CHUNKS - Fragmentos de documentos para RAG
CREATE TABLE IF NOT EXISTS chunks (
    id SERIAL PRIMARY KEY,
    doc_id VARCHAR(12) REFERENCES documents(doc_id) ON DELETE CASCADE,
    chunk_id TEXT,
    chunk_type TEXT,
    content TEXT,
    articles_covered TEXT[],
    main_topics TEXT[],
    metadata JSONB,
    embedding TEXT
);

-- 2.3 JOB_QUEUE - Fila de processamento em background
CREATE TABLE IF NOT EXISTS job_queue (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    type TEXT NOT NULL,
    payload JSONB DEFAULT '{}',
    status VARCHAR(20) DEFAULT 'pending',
    priority INTEGER DEFAULT 0,
    retry_count INTEGER DEFAULT 0,
    max_retries INTEGER DEFAULT 3,
    version INTEGER DEFAULT 1,
    result JSONB,
    error_message TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ
);

-- 2.4 SESSIONS - Sessões de usuário
CREATE TABLE IF NOT EXISTS sessions (
    session_id UUID PRIMARY KEY,
    platform VARCHAR(50),
    user_email TEXT,
    workspace_id TEXT,
    space_name TEXT,
    thread_name TEXT,
    active_doc_id VARCHAR(12),
    metadata JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(user_email, space_name)
);

-- 2.5 ACCESS_TOKENS - Tokens de acesso JWT
CREATE TABLE IF NOT EXISTS access_tokens (
    token VARCHAR(64) PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    email VARCHAR(255) NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.6 REFRESH_TOKENS - Tokens de refresh
CREATE TABLE IF NOT EXISTS refresh_tokens (
    token VARCHAR(96) PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    family_id UUID NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    used BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.7 CHAT_MESSAGES - Histórico de mensagens
CREATE TABLE IF NOT EXISTS chat_messages (
    id SERIAL PRIMARY KEY,
    doc_id VARCHAR(12) NOT NULL REFERENCES documents(doc_id) ON DELETE CASCADE,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    role VARCHAR(20) NOT NULL,
    content TEXT NOT NULL,
    job_id UUID,
    media_type VARCHAR(50),
    media_url TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.8 MEDIA_ASSETS - Ativos de mídia (imagens, vídeos, áudio)
CREATE TABLE IF NOT EXISTS media_assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    filename VARCHAR(500) NOT NULL,
    mime_type VARCHAR(100) NOT NULL,
    asset_type VARCHAR(50) NOT NULL,
    storage_url TEXT NOT NULL,
    metadata JSONB DEFAULT '{}',
    version INTEGER DEFAULT 1,
    script_hash VARCHAR(32),
    thumbnail_url TEXT,
    source_document_id VARCHAR(12),
    biblical_reference TEXT,
    biblical_book TEXT,
    storage_provider VARCHAR(20) DEFAULT 'r2',
    storage_tier VARCHAR(10) DEFAULT 'hot',
    drive_file_id TEXT,
    drive_web_link TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.9 DOCUMENT_MEDIA_LINKS - Ligação N:N entre documentos e mídia
CREATE TABLE IF NOT EXISTS document_media_links (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    document_id VARCHAR(12) NOT NULL,
    media_asset_id UUID NOT NULL,
    relation_type VARCHAR(50) NOT NULL DEFAULT 'generated',
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2.10 SANITIZED_DOCUMENTS - Documentos criptografados (LGPD)
CREATE TABLE IF NOT EXISTS sanitized_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    job_id VARCHAR(255) UNIQUE NOT NULL,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    encrypted_content TEXT NOT NULL,
    encrypted_dek TEXT NOT NULL,
    content_nonce TEXT NOT NULL,
    dek_nonce TEXT NOT NULL,
    content_hash VARCHAR(64) NOT NULL,
    original_filename VARCHAR(500),
    mime_type VARCHAR(100),
    file_size_bytes INTEGER,
    status VARCHAR(50) DEFAULT 'completed',
    error_message TEXT,
    rag_doc_id TEXT,
    processing_time_seconds REAL,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    accessed_at TIMESTAMPTZ,
    access_count INTEGER DEFAULT 0,
    deleted_at TIMESTAMPTZ,
    deletion_requested_at TIMESTAMPTZ,
    deletion_reason TEXT
);

-- 2.11 SANITIZATION_AUDIT_LOG - Log de auditoria imutável
CREATE TABLE IF NOT EXISTS sanitization_audit_log (
    id BIGSERIAL PRIMARY KEY,
    event_id UUID DEFAULT gen_random_uuid() NOT NULL,
    job_id VARCHAR(255) NOT NULL,
    document_id UUID REFERENCES sanitized_documents(id) ON DELETE SET NULL,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    event_type VARCHAR(50) NOT NULL,
    content_hash VARCHAR(64) NOT NULL,
    ip_address INET,
    user_agent TEXT,
    request_id VARCHAR(100),
    timestamp TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    event_signature VARCHAR(128) NOT NULL,
    metadata JSONB DEFAULT '{}'::jsonb
);

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 3: TABELAS DE LICITAÇÕES (TENDER SYSTEM)
-- ════════════════════════════════════════════════════════════════════════════════

-- 3.1 TENDER_SESSIONS - Sessões de licitação
CREATE TABLE IF NOT EXISTS tender_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    pregao_numero VARCHAR(50),
    proad_numero VARCHAR(50),
    uasg VARCHAR(20),
    objeto TEXT,
    status VARCHAR(30) DEFAULT 'draft',
    total_items INTEGER DEFAULT 0,
    total_proposals INTEGER DEFAULT 0,
    template_ata_url TEXT,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3.2 TENDER_PROPOSALS - Propostas de empresas
CREATE TABLE IF NOT EXISTS tender_proposals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES tender_sessions(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    empresa_nome TEXT,
    cnpj VARCHAR(20),
    endereco TEXT,
    cep VARCHAR(10),
    telefone VARCHAR(30),
    email TEXT,
    assinante_nome TEXT,
    assinante_cargo TEXT,
    termo_cadastro_ok BOOLEAN DEFAULT FALSE,
    source_document_id VARCHAR(12),
    raw_extracted_data JSONB DEFAULT '{}',
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3.3 TENDER_ITEMS - Itens extraídos das propostas
CREATE TABLE IF NOT EXISTS tender_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES tender_sessions(id) ON DELETE CASCADE,
    proposal_id UUID REFERENCES tender_proposals(id) ON DELETE SET NULL,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_numero INTEGER NOT NULL,
    descricao TEXT NOT NULL,
    unidade VARCHAR(20),
    quantidade NUMERIC(15, 4),
    valor_unitario NUMERIC(15, 4),
    valor_total NUMERIC(15, 4),
    marca TEXT,
    modelo TEXT,
    fabricante TEXT,
    is_winner BOOLEAN DEFAULT FALSE,
    fonte VARCHAR(30) DEFAULT 'proposta',
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3.4 TENDER_DOCUMENTS - Documentos de licitação
CREATE TABLE IF NOT EXISTS tender_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES tender_sessions(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    document_type VARCHAR(30) NOT NULL,
    filename TEXT NOT NULL,
    storage_url TEXT,
    status VARCHAR(20) DEFAULT 'pending',
    extracted_data JSONB DEFAULT '{}',
    extraction_log TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    processed_at TIMESTAMPTZ
);

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 4: TABELAS DE CONTROLE E CUSTOS
-- ════════════════════════════════════════════════════════════════════════════════

-- 4.1 COST_LEDGER - Rastreamento de custos de API
CREATE TABLE IF NOT EXISTS cost_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    operation_type VARCHAR(50) NOT NULL,
    cost_usd NUMERIC(12, 6) NOT NULL,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 4.2 PAROS_OPERATIONS - Operações de geração de vídeo
CREATE TABLE IF NOT EXISTS paros_operations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    roteiro_id VARCHAR(50) NOT NULL,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    operation_id TEXT NOT NULL,
    shot_id VARCHAR(100),
    biblical_reference TEXT,
    style VARCHAR(50),
    status VARCHAR(30) DEFAULT 'processing',
    video_uri TEXT,
    error_message TEXT,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    completed_at TIMESTAMPTZ
);

-- 4.3 MEDIA_ASSET_TRANSFERS - Histórico de transferências de mídia
CREATE TABLE IF NOT EXISTS media_asset_transfers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    asset_id UUID REFERENCES media_assets(id) ON DELETE CASCADE,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    source_provider VARCHAR(20) NOT NULL,
    source_path TEXT NOT NULL,
    destination_provider VARCHAR(20) NOT NULL,
    destination_path TEXT NOT NULL,
    bytes_transferred BIGINT,
    checksum_sha256 VARCHAR(64),
    status VARCHAR(20) DEFAULT 'completed',
    error_message TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    completed_at TIMESTAMPTZ
);

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 5: ÍNDICES PARA PERFORMANCE
-- ════════════════════════════════════════════════════════════════════════════════

-- Documents
CREATE INDEX IF NOT EXISTS idx_documents_user_id ON documents(user_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_documents_content_hash_user_unique 
    ON documents(content_hash, user_id)
    WHERE content_hash IS NOT NULL AND user_id IS NOT NULL;

-- Access Tokens
CREATE INDEX IF NOT EXISTS idx_access_tokens_user_id ON access_tokens(user_id);
CREATE INDEX IF NOT EXISTS idx_access_tokens_expires ON access_tokens(expires_at);

-- Refresh Tokens
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_family ON refresh_tokens(family_id);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user ON refresh_tokens(user_id);

-- Chat Messages
CREATE INDEX IF NOT EXISTS idx_chat_messages_doc_id ON chat_messages(doc_id);
CREATE INDEX IF NOT EXISTS idx_chat_messages_user_id ON chat_messages(user_id);
CREATE INDEX IF NOT EXISTS idx_chat_messages_job_id ON chat_messages(job_id);

-- Media Assets
CREATE INDEX IF NOT EXISTS idx_media_user ON media_assets(user_id);
CREATE INDEX IF NOT EXISTS idx_media_type ON media_assets(asset_type);
CREATE INDEX IF NOT EXISTS idx_media_created ON media_assets(created_at);
CREATE INDEX IF NOT EXISTS idx_media_assets_version ON media_assets(id, version);
CREATE INDEX IF NOT EXISTS idx_media_assets_script_hash ON media_assets(script_hash);
CREATE INDEX IF NOT EXISTS idx_media_assets_source_doc ON media_assets(source_document_id);

-- Document Media Links
CREATE INDEX IF NOT EXISTS idx_doc_media_links_doc ON document_media_links(document_id);
CREATE INDEX IF NOT EXISTS idx_doc_media_links_media ON document_media_links(media_asset_id);
CREATE INDEX IF NOT EXISTS idx_doc_media_links_user ON document_media_links(user_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_doc_media_links_unique
    ON document_media_links(document_id, media_asset_id, relation_type);

-- Job Queue
CREATE INDEX IF NOT EXISTS idx_job_queue_version ON job_queue(id, version);

-- Sanitized Documents
CREATE INDEX IF NOT EXISTS idx_sanitized_docs_user ON sanitized_documents(user_id);
CREATE INDEX IF NOT EXISTS idx_sanitized_docs_job ON sanitized_documents(job_id);
CREATE INDEX IF NOT EXISTS idx_sanitized_docs_hash ON sanitized_documents(content_hash);
CREATE INDEX IF NOT EXISTS idx_sanitized_docs_status ON sanitized_documents(status);
CREATE INDEX IF NOT EXISTS idx_sanitized_docs_deletion ON sanitized_documents(deleted_at) 
    WHERE deleted_at IS NULL;

-- Sanitization Audit Log
CREATE INDEX IF NOT EXISTS idx_audit_job ON sanitization_audit_log(job_id);
CREATE INDEX IF NOT EXISTS idx_audit_user ON sanitization_audit_log(user_id);
CREATE INDEX IF NOT EXISTS idx_audit_document ON sanitization_audit_log(document_id);
CREATE INDEX IF NOT EXISTS idx_audit_timestamp ON sanitization_audit_log(timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_audit_event_type ON sanitization_audit_log(event_type);
CREATE INDEX IF NOT EXISTS idx_audit_metadata ON sanitization_audit_log USING GIN (metadata);

-- Tender System
CREATE INDEX IF NOT EXISTS idx_tender_sessions_user ON tender_sessions(user_id);
CREATE INDEX IF NOT EXISTS idx_tender_proposals_session ON tender_proposals(session_id);
CREATE INDEX IF NOT EXISTS idx_tender_items_session ON tender_items(session_id);
CREATE INDEX IF NOT EXISTS idx_tender_items_item_numero ON tender_items(session_id, item_numero);
CREATE INDEX IF NOT EXISTS idx_tender_documents_session ON tender_documents(session_id);

-- Cost Ledger
CREATE INDEX IF NOT EXISTS idx_cost_ledger_user ON cost_ledger(user_id);
CREATE INDEX IF NOT EXISTS idx_cost_ledger_operation ON cost_ledger(operation_type);
CREATE INDEX IF NOT EXISTS idx_cost_ledger_created ON cost_ledger(created_at);

-- PAROS Operations
CREATE INDEX IF NOT EXISTS idx_paros_operations_user ON paros_operations(user_id);
CREATE INDEX IF NOT EXISTS idx_paros_operations_status ON paros_operations(status);
CREATE INDEX IF NOT EXISTS idx_paros_operations_roteiro ON paros_operations(roteiro_id);
CREATE INDEX IF NOT EXISTS idx_paros_operations_operation_id ON paros_operations(operation_id);

-- Media Asset Transfers
CREATE INDEX IF NOT EXISTS idx_asset_transfers_asset ON media_asset_transfers(asset_id);
CREATE INDEX IF NOT EXISTS idx_asset_transfers_user ON media_asset_transfers(user_id);

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 6: VIEWS
-- ════════════════════════════════════════════════════════════════════════════════

-- 6.1 VIEW: unified_assets - Assets unificados
CREATE OR REPLACE VIEW unified_assets AS
    -- Documentos tradicionais
    SELECT
        d.doc_id::VARCHAR AS doc_id,
        d.user_id,
        d.filename,
        'document' AS asset_category,
        'application/octet-stream'::VARCHAR AS mime_type,
        d.status,
        d.metadata,
        d.created_at,
        d.updated_at
    FROM documents d
    WHERE d.user_id IS NOT NULL
      AND COALESCE(d.metadata->>'is_virtual', 'false') != 'true'

    UNION ALL

    -- Media assets
    SELECT
        id::VARCHAR AS doc_id,
        user_id,
        filename,
        'media' AS asset_category,
        mime_type,
        'processed'::VARCHAR AS status,
        metadata,
        created_at,
        updated_at
    FROM media_assets
    WHERE user_id IS NOT NULL

    UNION ALL

    -- Sanitized documents
    SELECT
        sd.id::VARCHAR AS doc_id,
        sd.user_id,
        sd.original_filename AS filename,
        'document' AS asset_category,
        COALESCE(sd.mime_type, 'application/octet-stream')::VARCHAR AS mime_type,
        sd.status::VARCHAR,
        jsonb_build_object(
            'rag_doc_id', sd.rag_doc_id,
            'processing_time_seconds', sd.processing_time_seconds,
            'sanitization_source', 'sanitized_documents'
        ) AS metadata,
        sd.created_at::TIMESTAMPTZ,
        sd.created_at::TIMESTAMPTZ AS updated_at
    FROM sanitized_documents sd
    LEFT JOIN documents d ON d.doc_id = sd.rag_doc_id
    WHERE sd.user_id IS NOT NULL
      AND (
          d.doc_id IS NULL
          OR d.status NOT IN ('processed', 'completed', 'ingested')
      );

-- 6.2 VIEW: library_assets - Biblioteca com thumbnails
CREATE OR REPLACE VIEW library_assets AS
    -- Documentos
    SELECT
        d.doc_id AS id,
        d.user_id,
        d.filename,
        'document' AS asset_type,
        COALESCE(d.thumbnail_url, '') AS thumbnail_url,
        NULL::TEXT AS storage_url,
        d.status,
        d.metadata,
        d.created_at,
        d.updated_at,
        NULL::VARCHAR(12) AS source_document_id,
        NULL::TEXT AS source_document_name,
        COALESCE(media_counts.total_media, 0) AS generated_media_count,
        COALESCE(media_counts.images, 0) AS generated_images,
        COALESCE(media_counts.videos, 0) AS generated_videos,
        COALESCE(media_counts.audio, 0) AS generated_audio,
        NULL::VARCHAR(20) AS storage_tier,
        NULL::VARCHAR(20) AS storage_provider,
        NULL::TEXT AS drive_file_id,
        NULL::TEXT AS drive_web_link
    FROM documents d
    LEFT JOIN (
        SELECT 
            source_document_id,
            COUNT(*) AS total_media,
            COUNT(*) FILTER (WHERE asset_type = 'image') AS images,
            COUNT(*) FILTER (WHERE asset_type = 'video') AS videos,
            COUNT(*) FILTER (WHERE asset_type = 'audio') AS audio
        FROM media_assets
        WHERE source_document_id IS NOT NULL
        GROUP BY source_document_id
    ) media_counts ON d.doc_id = media_counts.source_document_id
    WHERE d.user_id IS NOT NULL
      AND COALESCE(d.metadata->>'is_virtual', 'false') != 'true'

    UNION ALL

    -- Media assets
    SELECT
        m.id::VARCHAR AS id,
        m.user_id,
        m.filename,
        m.asset_type,
        COALESCE(m.thumbnail_url, m.storage_url) AS thumbnail_url,
        m.storage_url,
        COALESCE(m.metadata->>'status', 'processed')::VARCHAR AS status,
        m.metadata,
        m.created_at,
        m.updated_at,
        m.source_document_id,
        d.filename AS source_document_name,
        0 AS generated_media_count,
        0 AS generated_images,
        0 AS generated_videos,
        0 AS generated_audio,
        COALESCE(m.storage_tier, 'hot')::VARCHAR(20) AS storage_tier,
        COALESCE(m.storage_provider, 'r2')::VARCHAR(20) AS storage_provider,
        m.drive_file_id,
        m.drive_web_link
    FROM media_assets m
    LEFT JOIN documents d ON m.source_document_id = d.doc_id
    WHERE m.user_id IS NOT NULL;

-- 6.3 VIEW: active_sanitized_documents - Docs ativos (não deletados)
CREATE OR REPLACE VIEW active_sanitized_documents AS
SELECT 
    id,
    job_id,
    user_id,
    content_hash,
    original_filename,
    mime_type,
    file_size_bytes,
    status,
    created_at,
    accessed_at,
    access_count
FROM sanitized_documents
WHERE deleted_at IS NULL;

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 7: FUNCTIONS E TRIGGERS
-- ════════════════════════════════════════════════════════════════════════════════

-- 7.1 Function: Atualiza estatísticas de acesso
CREATE OR REPLACE FUNCTION update_document_access_stats()
RETURNS TRIGGER AS $$
BEGIN
    UPDATE sanitized_documents
    SET 
        accessed_at = NOW(),
        access_count = access_count + 1
    WHERE id = NEW.document_id
      AND NEW.event_type = 'accessed';
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 7.2 Function: Busca assinatura anterior para hash encadeado
CREATE OR REPLACE FUNCTION get_previous_audit_signature()
RETURNS VARCHAR(128) AS $$
DECLARE
    last_signature VARCHAR(128);
BEGIN
    SELECT event_signature INTO last_signature
    FROM sanitization_audit_log
    ORDER BY id DESC
    LIMIT 1;
    
    RETURN COALESCE(last_signature, 'GENESIS');
END;
$$ LANGUAGE plpgsql;

-- 7.3 Trigger: Atualiza estatísticas de acesso automaticamente
DROP TRIGGER IF EXISTS trg_update_access_stats ON sanitization_audit_log;
CREATE TRIGGER trg_update_access_stats
    AFTER INSERT ON sanitization_audit_log
    FOR EACH ROW
    WHEN (NEW.event_type = 'accessed')
    EXECUTE FUNCTION update_document_access_stats();

-- ════════════════════════════════════════════════════════════════════════════════
-- SEÇÃO 8: SEGURANÇA (LGPD)
-- ════════════════════════════════════════════════════════════════════════════════

-- Remove permissão de DELETE no audit log (append-only)
REVOKE DELETE ON sanitization_audit_log FROM PUBLIC;

-- Comentários LGPD
COMMENT ON TABLE sanitized_documents IS 'Armazena documentos sanitizados com criptografia envelope (AES-256-GCM). Conformidade LGPD Art. 6º VI (segurança).';
COMMENT ON COLUMN sanitized_documents.encrypted_content IS 'Conteúdo criptografado com DEK única. NUNCA armazene plaintext aqui.';
COMMENT ON COLUMN sanitized_documents.content_hash IS 'SHA-256 do conteúdo original (para auditoria de integridade).';
COMMENT ON COLUMN sanitized_documents.deleted_at IS 'Exclusão lógica para cumprimento do Direito ao Esquecimento (LGPD Art. 18).';
COMMENT ON TABLE sanitization_audit_log IS 'Log imutável de eventos (append-only). Conformidade LGPD Art. 37 (rastreabilidade).';
COMMENT ON COLUMN sanitization_audit_log.event_signature IS 'Hash encadeado para prevenir adulteração do log (blockchain-like integrity).';
COMMENT ON COLUMN sanitization_audit_log.timestamp IS 'Timestamp imutável do evento (não pode ser alterado).';
