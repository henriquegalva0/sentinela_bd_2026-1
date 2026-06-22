"""
nuvem/storage.py

Camada de Persistência e Acesso a Dados (CRUD) do PostgreSQL na nuvem:
- Cadastro e consulta de Usuários.
- Gerenciamento de Documentos e status de processamento.
- Inserção em lote (batch) de Chunks de texto para RAG.
- Fila de Jobs em background com bloqueio concorrente (SKIP LOCKED).
- Histórico de mensagens de chat integradas por documento.
"""

import json
import logging
import uuid
from typing import Optional, List, Dict, Any
from nuvem.connection import CloudConnectionManager

logger = logging.getLogger(__name__)


class CloudStorage:
    """
    Abstração de alto nível para manipulação das tabelas PostgreSQL na nuvem.
    Utiliza o CloudConnectionManager para gerenciar transações e pooling.
    """

    def __init__(self, db_manager: CloudConnectionManager):
        self.db = db_manager

    # ── Módulo de Usuários (Users) ────────────────────────────────────────────────

    async def create_user(self, email: str, hashed_password: str, name: str) -> str:
        """Cadastra um novo usuário no banco de dados. Retorna o ID gerado."""
        query = """
            INSERT INTO users (email, hashed_password, name)
            VALUES ($1, $2, $3)
            RETURNING id;
        """
        async with self.db.transaction() as conn:
            user_id = await self.db.fetchval(conn, query, email, hashed_password, name)
            return str(user_id)

    async def get_user_by_email(self, email: str) -> Optional[Dict[str, Any]]:
        """Consulta um usuário cadastrado pelo seu e-mail."""
        query = "SELECT id, email, hashed_password, name, created_at FROM users WHERE email = $1;"
        async with self.db.connection() as conn:
            row = await self.db.fetchrow(conn, query, email)
            return row

    # ── Módulo de Documentos (Documents) ──────────────────────────────────────────

    async def save_document(
        self,
        doc_id: str,
        filename: str,
        content_hash: str,
        file_size_mb: float,
        user_id: str,
        metadata: Optional[Dict[str, Any]] = None
    ) -> str:
        """Salva os metadados de um novo documento enviado pelo usuário."""
        query = """
            INSERT INTO documents (doc_id, filename, content_hash, file_size_mb, user_id, metadata, status)
            VALUES ($1, $2, $3, $4, $5, $6, 'pending')
            ON CONFLICT (doc_id) DO UPDATE SET
                filename = EXCLUDED.filename,
                content_hash = EXCLUDED.content_hash,
                file_size_mb = EXCLUDED.file_size_mb,
                metadata = EXCLUDED.metadata,
                updated_at = NOW()
            RETURNING doc_id;
        """
        meta_json = json.dumps(metadata or {})
        async with self.db.transaction() as conn:
            result_id = await self.db.fetchval(conn, query, doc_id, filename, content_hash, file_size_mb, uuid.UUID(user_id), meta_json)
            return result_id

    async def get_document(self, doc_id: str) -> Optional[Dict[str, Any]]:
        """Busca as informações e status de um documento pelo seu identificador."""
        query = "SELECT doc_id, filename, content_hash, file_size_mb, status, user_id, metadata, created_at FROM documents WHERE doc_id = $1;"
        async with self.db.connection() as conn:
            row = await self.db.fetchrow(conn, query, doc_id)
            if row and row.get('metadata'):
                # Garante que o JSON de metadados é parseado
                if isinstance(row['metadata'], str):
                    row['metadata'] = json.loads(row['metadata'])
            return row

    async def update_document_status(self, doc_id: str, status: str) -> bool:
        """Atualiza o status de processamento do documento (ex: 'processing', 'completed', 'failed')."""
        query = "UPDATE documents SET status = $1, updated_at = NOW() WHERE doc_id = $2;"
        async with self.db.transaction() as conn:
            await self.db.execute(conn, query, status, doc_id)
            return True

    async def delete_document(self, doc_id: str) -> bool:
        """Remove o documento e cascateia a deleção para chunks e mensagens associadas."""
        query = "DELETE FROM documents WHERE doc_id = $1;"
        async with self.db.transaction() as conn:
            await self.db.execute(conn, query, doc_id)
            return True

    # ── Módulo RAG: Fragmentos de Texto (Chunks) ──────────────────────────────────

    async def save_chunks(self, doc_id: str, chunks: List[Dict[str, Any]]) -> int:
        """
        Insere uma lista de chunks (fragmentos de documentos) sob uma transação ACID única.
        A inserção é feita de forma atômica para garantir a consistência do índice vetorial de busca.
        """
        query = """
            INSERT INTO chunks (doc_id, chunk_id, chunk_type, content, articles_covered, main_topics, metadata, embedding)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8);
        """
        count = 0
        async with self.db.transaction() as conn:
            for chunk in chunks:
                meta_json = json.dumps(chunk.get("metadata", {}))
                await self.db.execute(
                    conn,
                    query,
                    doc_id,
                    chunk.get("chunk_id"),
                    chunk.get("chunk_type", "text"),
                    chunk.get("content"),
                    chunk.get("articles_covered", []),
                    chunk.get("main_topics", []),
                    meta_json,
                    chunk.get("embedding")  # Vetor armazenado como string (ou array se usando pgvector)
                )
                count += 1
        logger.info(f"💾 {count} chunks de texto associados ao documento {doc_id} inseridos com sucesso.")
        return count

    # ── Fila de Processamento em Background (Job Queue) ──────────────────────────

    async def create_job(self, job_type: str, payload: Dict[str, Any]) -> str:
        """Adiciona uma tarefa de processamento na fila (job_queue) com status 'pending'."""
        query = """
            INSERT INTO job_queue (type, payload, status)
            VALUES ($1, $2, 'pending')
            RETURNING id;
        """
        payload_json = json.dumps(payload)
        async with self.db.transaction() as conn:
            job_id = await self.db.fetchval(conn, query, job_type, payload_json)
            return str(job_id)

    async def get_and_lock_next_job(self, job_type: str) -> Optional[Dict[str, Any]]:
        """
        Seleciona e bloqueia a próxima tarefa pendente de forma segura usando concorrência
        no banco de dados. Utiliza 'FOR UPDATE SKIP LOCKED' para evitar condições de corrida
        entre múltiplos workers executando em paralelo.
        """
        select_query = """
            SELECT id, type, payload, status, retry_count
            FROM job_queue
            WHERE status = 'pending' AND type = $1
            ORDER BY priority DESC, created_at ASC
            LIMIT 1
            FOR UPDATE SKIP LOCKED;
        """
        update_query = """
            UPDATE job_queue
            SET status = 'processing', started_at = NOW()
            WHERE id = $1
            RETURNING id, type, payload, status;
        """
        async with self.db.transaction() as conn:
            job = await self.db.fetchrow(conn, select_query, job_type)
            if not job:
                return None
            
            # Bloqueia a tarefa mudando para 'processing'
            locked_job = await self.db.fetchrow(conn, update_query, job['id'])
            if locked_job and isinstance(locked_job.get('payload'), str):
                locked_job['payload'] = json.loads(locked_job['payload'])
            return locked_job

    async def update_job_status(self, job_id: str, status: str, error_message: Optional[str] = None, result: Optional[Dict[str, Any]] = None) -> bool:
        """Atualiza o resultado final de execução de um Job da fila."""
        query = """
            UPDATE job_queue
            SET status = $1, error_message = $2, result = $3, completed_at = NOW()
            WHERE id = $4;
        """
        result_json = json.dumps(result or {})
        async with self.db.transaction() as conn:
            await self.db.execute(conn, query, status, error_message, result_json, uuid.UUID(job_id))
            return True

    # ── Módulo de Histórico de Conversa (Chat History) ───────────────────────────

    async def save_chat_message(self, doc_id: str, user_id: str, role: str, content: str) -> int:
        """Persiste uma mensagem enviada pelo usuário ou pela inteligência artificial no banco."""
        query = """
            INSERT INTO chat_messages (doc_id, user_id, role, content)
            VALUES ($1, $2, $3, $4)
            RETURNING id;
        """
        async with self.db.transaction() as conn:
            msg_id = await self.db.fetchval(conn, query, doc_id, uuid.UUID(user_id) if user_id else None, role, content)
            return msg_id

    async def get_chat_history(self, doc_id: str, limit: int = 50) -> List[Dict[str, Any]]:
        """Resgata o histórico completo das mensagens associadas a um documento específico."""
        query = """
            SELECT id, doc_id, user_id, role, content, created_at
            FROM chat_messages
            WHERE doc_id = $1
            ORDER BY created_at ASC
            LIMIT $2;
        """
        async with self.db.connection() as conn:
            rows = await self.db.fetch(conn, query, doc_id, limit)
            return rows
