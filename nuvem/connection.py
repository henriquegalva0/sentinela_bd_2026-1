"""
nuvem/connection.py

Gerenciamento de conexões com o PostgreSQL na nuvem:
- Suporte a múltiplos drivers (asyncpg preferencial e psycopg2 como fallback síncrono).
- Inicialização resiliente de Pool com circuitos breakers de segurança.
- Gerenciamento de transações ACID integradas através de context managers em Python.
- Mecanismo distribuído de concorrência com travas consultivas (Advisory Locks).
"""

import asyncio
import logging
import re
import time
from contextlib import asynccontextmanager
from typing import Optional, Any, Dict

logger = logging.getLogger(__name__)

# Drivers
try:
    import asyncpg
except ImportError:
    asyncpg = None
    logger.warning("⚠️ asyncpg não encontrado. Modo assíncrono nativo desativado.")

try:
    import psycopg2
    from psycopg2 import pool
except ImportError:
    psycopg2 = None
    logger.warning("⚠️ psycopg2 não encontrado. Fallback síncrono desativado.")


class CloudConnectionManager:
    """
    Controla o ciclo de vida do pool de conexões com o PostgreSQL.
    Implementa resiliência através de fallbacks automáticos e Circuit Breakers.
    """

    def __init__(self, database_url: str, fallback_url: Optional[str] = None):
        self.database_url = database_url
        self.fallback_url = fallback_url
        self.pool = None
        self.use_asyncpg = False
        
        # Circuit Breaker e Estatísticas
        self._init_failures = 0
        self._last_init_attempt = 0
        self._circuit_breaker_cooldown = 30  # segundos
        
        # ID para travas consultivas (Advisory Locks) do PostgreSQL
        self.INIT_LOCK_ID = 742198

    async def initialize(self, min_size: int = 2, max_size: int = 10) -> bool:
        """
        Inicializa o pool de conexões utilizando o driver disponível.
        Se falhar com asyncpg, tenta usar psycopg2 como fallback na thread pool.
        """
        self._last_init_attempt = time.time()
        
        if self.pool is not None:
            self._init_failures = 0
            return True

        # Circuit Breaker check
        if self._init_failures >= 3:
            now = time.time()
            if (now - self._last_init_attempt) < self._circuit_breaker_cooldown:
                logger.warning("🔌 [CIRCUIT BREAKER] Acesso ao banco de dados bloqueado temporariamente por falhas repetidas.")
                return False

        # Tentar asyncpg (Canal Assíncrono Preferencial)
        if asyncpg is not None:
            try:
                logger.info("🔌 Tentando canal PostgreSQL assíncrono via asyncpg...")
                self.pool = await asyncio.wait_for(
                    asyncpg.create_pool(
                        self.database_url,
                        min_size=min_size,
                        max_size=max_size,
                        command_timeout=30
                    ),
                    timeout=10.0
                )
                self.use_asyncpg = True
                self._init_failures = 0
                logger.info("🚀 Pool de conexões asyncpg inicializado com sucesso.")
                return True
            except Exception as e:
                self._init_failures += 1
                logger.error(f"❌ Falha ao inicializar asyncpg: {e}")

        # Tentar psycopg2 (Fallback Síncrono)
        if psycopg2 is not None:
            try:
                logger.warning("⚠️ Iniciando fallback de conexão via psycopg2 (Threaded Pool)...")
                
                def _init_sync_pool():
                    return pool.ThreadedConnectionPool(min_size, max_size, self.database_url)
                
                self.pool = await asyncio.to_thread(_init_sync_pool)
                self.use_asyncpg = False
                self._init_failures = 0
                logger.info("✅ Pool de conexões psycopg2 (Fallback) inicializado com sucesso.")
                return True
            except Exception as e:
                self._init_failures += 1
                logger.error(f"❌ Falha crítica: psycopg2 fallback falhou: {e}")
                
        logger.error("🛑 Não foi possível conectar ao banco de dados por nenhum driver.")
        return False

    async def close(self):
        """Fecha o pool de conexões de forma segura."""
        if self.pool:
            if self.use_asyncpg:
                await self.pool.close()
            else:
                def _close_sync_pool():
                    self.pool.closeall()
                await asyncio.to_thread(_close_sync_pool)
            self.pool = None
            logger.info("🔒 Pool de conexões finalizado.")

    @asynccontextmanager
    async def connection(self):
        """
        Gerenciador de contexto que fornece uma conexão do pool.
        Gerencia o retorno da conexão automaticamente.
        """
        if self.pool is None:
            initialized = await self.initialize()
            if not initialized:
                raise RuntimeError("Banco de dados indisponível.")

        if self.use_asyncpg:
            async with self.pool.acquire() as conn:
                yield conn
        else:
            # psycopg2 Connection management
            conn = await asyncio.to_thread(self.pool.getconn)
            try:
                yield conn
            finally:
                await asyncio.to_thread(self.pool.putconn, conn)

    @asynccontextmanager
    async def transaction(self):
        """
        Garante Atomicidade, Consistência, Isolamento e Durabilidade (ACID).
        Inicia uma transação na conexão e realiza COMMIT/ROLLBACK conforme necessário.
        """
        async with self.connection() as conn:
            if self.use_asyncpg:
                async with conn.transaction():
                    yield conn
            else:
                # psycopg2 Transaction control
                def _begin():
                    # Garante que não estamos em autocommit
                    conn.autocommit = False
                await asyncio.to_thread(_begin)
                try:
                    yield conn
                    await asyncio.to_thread(conn.commit)
                except Exception as tx_err:
                    logger.error(f"🔄 Erro na transação. Executando rollback. Detalhe: {tx_err}")
                    await asyncio.to_thread(conn.rollback)
                    raise tx_err

    # ── Métodos Utilitários de Execução de Baixo Nível ────────────────────────────

    async def execute(self, conn, sql: str, *args) -> str:
        """Executa um comando SQL (INSERT, UPDATE, DELETE) na conexão informada."""
        if self.use_asyncpg:
            return await conn.execute(sql, *args)
        else:
            # Traduz parâmetros $1, $2 para %s (psycopg2)
            sql_p = re.sub(r'\$\d+', '%s', sql)
            def _sync_execute():
                with conn.cursor() as cur:
                    cur.execute(sql_p, args)
                    return f"OK - Rowcount: {cur.rowcount}"
            return await asyncio.to_thread(_sync_execute)

    async def fetch(self, conn, sql: str, *args) -> list:
        """Executa uma consulta e retorna todas as linhas em formato dicionário."""
        if self.use_asyncpg:
            records = await conn.fetch(sql, *args)
            return [dict(r) for r in records]
        else:
            sql_p = re.sub(r'\$\d+', '%s', sql)
            import psycopg2.extras
            def _sync_fetch():
                with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                    cur.execute(sql_p, args)
                    return cur.fetchall()
            return await asyncio.to_thread(_sync_fetch)

    async def fetchrow(self, conn, sql: str, *args) -> Optional[dict]:
        """Executa uma consulta e retorna a primeira linha ou None."""
        if self.use_asyncpg:
            record = await conn.fetchrow(sql, *args)
            return dict(record) if record else None
        else:
            sql_p = re.sub(r'\$\d+', '%s', sql)
            import psycopg2.extras
            def _sync_fetchrow():
                with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                    cur.execute(sql_p, args)
                    return cur.fetchone()
            return await asyncio.to_thread(_sync_fetchrow)

    async def fetchval(self, conn, sql: str, *args) -> Any:
        """Executa uma consulta e retorna o valor da primeira coluna da primeira linha."""
        if self.use_asyncpg:
            return await conn.fetchval(sql, *args)
        else:
            sql_p = re.sub(r'\$\d+', '%s', sql)
            def _sync_fetchval():
                with conn.cursor() as cur:
                    cur.execute(sql_p, args)
                    row = cur.fetchone()
                    return row[0] if row else None
            return await asyncio.to_thread(_sync_fetchval)

    # ── Travas Consultivas (Advisory Locks) para sincronização concorrente ──────

    async def acquire_advisory_lock(self, conn) -> bool:
        """Adquire um Advisory Lock exclusivo para evitar race conditions."""
        logger.info(f"🔒 Solicitando pg_advisory_lock exclusivo (ID: {self.INIT_LOCK_ID})")
        await self.execute(conn, "SELECT pg_advisory_lock($1);", self.INIT_LOCK_ID)
        return True

    async def release_advisory_lock(self, conn) -> bool:
        """Libera o Advisory Lock exclusivo."""
        logger.info(f"🔓 Liberando pg_advisory_lock (ID: {self.INIT_LOCK_ID})")
        await self.execute(conn, "SELECT pg_advisory_unlock($1);", self.INIT_LOCK_ID)
        return True
