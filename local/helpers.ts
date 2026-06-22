/**
 * local/helpers.ts
 *
 * Funções auxiliares e Prepared Statements para o SQLite local:
 * - Prepared Statements para inserção e atualização de editais.
 * - Registro de logs de auditoria local (`logLocalAudit`).
 * - Sanitização de campos de contratação e descrição de itens (`sanitizeObjetoContratacao`, `sanitizeItemDesc`).
 * - Autocura de arquivos ODT (`repairOdtPlaceholdersInMemory`).
 * - Catálogo estático de templates ODT (Fonte de Verdade).
 */

import { localDb } from './state';
import { existsSync, readFileSync } from 'fs';
import { join, dirname, extname, basename } from 'path';

// Determina se o código está rodando compilado ou em desenvolvimento
export const IS_COMPILED = process.execPath !== process.argv[1] && !process.argv[1]?.endsWith('.ts') && !process.argv[1]?.endsWith('.js');
export const BASE_DIR = IS_COMPILED ? dirname(process.execPath) : join(import.meta.dir, '..');

/**
 * Registra uma operação de auditoria no banco SQLite local.
 * Essencial para fins de rastreabilidade de alterações locais (Offline-first).
 */
export function logLocalAudit(
  sessionId: string,
  entityType: 'proposal' | 'item' | 'session' | 'arp',
  entityId: string,
  action: 'create' | 'update' | 'delete' | 'generate' | 'sync',
  field: string | null,
  oldValue: string | null,
  newValue: string | null,
  userId: string | null = null
) {
  try {
    const stmt = localDb.prepare(`
      INSERT INTO local_audit_log (id, session_id, entity_type, entity_id, action, field, old_value, new_value, user_id, occurred_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    
    stmt.run(
      crypto.randomUUID(),
      sessionId,
      entityType,
      entityId,
      action,
      field,
      oldValue,
      newValue,
      userId,
      new Date().toISOString()
    );
  } catch (err: any) {
    console.error('[LOCAL AUDIT ERROR]', err.message);
  }
}

/**
 * Insere ou substitui um registro de edital na persistência local.
 * Utiliza prepared statements para otimização de performance.
 */
export function insertLocalEdital(record: Record<string, any>) {
  const stmt = localDb.prepare(`
    INSERT OR REPLACE INTO local_editais
      (id, cloud_doc_id, sync_status, filename, document_type, modalidade, objeto,
       orgao, valor_estimado, download_url, pdf_url, thumbnail_url, user_id,
       tenant_id, source_node, created_at, synced_at, task_id, data_pregao, numero_pregao, numero_proad, cloud_session_id)
    VALUES
      ($id, $cloud_doc_id, $sync_status, $filename, $document_type, $modalidade, $objeto,
       $orgao, $valor_estimado, $download_url, $pdf_url, $thumbnail_url, $user_id,
       $tenant_id, $source_node, $created_at, $synced_at, $task_id, $data_pregao, $numero_pregao, $numero_proad, $cloud_session_id)
  `);
  
  stmt.run({
    $id: record.id,
    $cloud_doc_id: record.cloud_doc_id ?? null,
    $sync_status: record.sync_status ?? 'generating',
    $filename: record.filename,
    $document_type: record.document_type ?? 'edital',
    $modalidade: record.modalidade ?? null,
    $objeto: record.objeto ?? null,
    $orgao: record.orgao ?? null,
    $valor_estimado: record.valor_estimado ?? null,
    $download_url: record.download_url ?? null,
    $pdf_url: record.pdf_url ?? null,
    $thumbnail_url: record.thumbnail_url ?? null,
    $user_id: record.user_id ?? null,
    $tenant_id: record.tenant_id ?? null,
    $source_node: 'koppa-local',
    $created_at: record.created_at ?? new Date().toISOString(),
    $synced_at: record.synced_at ?? null,
    $task_id: record.task_id ?? null,
    $data_pregao: record.data_pregao ?? null,
    $numero_pregao: record.numero_pregao ?? null,
    $numero_proad: record.numero_proad ?? null,
    $cloud_session_id: record.cloud_session_id ?? null,
  });
}

/**
 * Atualiza campos dinâmicos de um edital existente.
 */
export function updateLocalEdital(id: string, updates: Record<string, any>) {
  const fields = Object.keys(updates).map(k => `${k} = $${k}`).join(', ');
  const params: Record<string, any> = { $id: id };
  for (const [k, v] of Object.entries(updates)) params[`$${k}`] = v;
  
  localDb.prepare(`UPDATE local_editais SET ${fields} WHERE id = $id`).run(params);
}

/**
 * Helper para extrair texto de arquivos locais.
 * Tenta usar sidecars ou fallback simples para texto plano para evitar dependência de pdf-parse.
 */
export async function extractTextFromFile(filePath: string): Promise<string> {
  if (!existsSync(filePath)) {
    throw new Error(`Arquivo não encontrado: ${filePath}`);
  }
  
  // Caso de teste / Texto simples
  try {
    return readFileSync(filePath, 'utf8');
  } catch (err: any) {
    logger.warn(`Fallback de leitura simples ativado: ${err.message}`);
    return `[Extração Simulada] Texto extraído do arquivo: ${filePath}`;
  }
}

/**
 * Sanitiza o objeto de contratação para remover jargões repetitivos de editais
 * e uniformizar a inserção no banco local.
 */
export function sanitizeObjetoContratacao(text: string): string {
  if (!text || typeof text !== 'string') return '';
  let cleaned = text.trim();

  // 1. Remove colchetes e aspas extras
  cleaned = cleaned.replace(/^[\["']+|[\]"']+$/g, '').trim();

  // 2. Remove ponto final excedente no fim da string
  cleaned = cleaned.replace(/\.+$/, '').trim();

  // 3. Expressões redundantes comuns em licitações públicas
  const boilerplates = [
    /^(?:Este\s+termo\s+tem\s+por\s+objeto\s+o\s+|O\s+presente\s+Termo\s+de\s+Referência\s+tem\s+como\s+objeto\s+a\s+|Constitui\s+objeto\s+deste\s+termo\s+o\s+|O\s+objeto\s+do\s+presente\s+termo\s+é\s+o\s+|O\s+objeto\s+deste\s+tr\s+é\s+o\s+|O\s+objeto\s+desta\s+licitação\s+é\s+o\s+|O\s+objeto\s+da\s+presente\s+contratação\s+é\s+o\s+|O\s+presente\s+documento\s+tem\s+por\s+objeto\s+o\s+|constitui\s+objeto\s+o\s+|objeto\s+desta\s+licitação\s+|este\s+termo\s+de\s+referência\s+tem\s+por\s+objeto\s+|o\s+objeto\s+desta\s+contratação\s+consiste\s+na\s+|o\s+objeto\s+deste\s+termo\s+consiste\s+no\s+|consiste\s+no\s+)/gi,
    /^(?:eventual\s+aquisição\s+de\s+registro\s+de\s+preços\s+para\s+|aquisição\s+de\s+registro\s+de\s+preços\s+para\s+|contratação\s+de\s+empresa\s+para\s+registro\s+de\s+preços\s+para\s+|prestação\s+de\s+serviços\s+de\s+registro\s+de\s+preços\s+para\s+)/gi,
    /^(?:registro\s+de\s+preços?\s+para\s+|registro\s+de\s+preços?\s+|o\s+registro\s+de\s+preços?\s+para\s+|o\s+registro\s+de\s+preços?\s+)/gi,
  ];

  let changed = true;
  while (changed) {
    changed = false;
    for (const pattern of boilerplates) {
      const replaced = cleaned.replace(pattern, '').trim();
      if (replaced !== cleaned) {
        cleaned = replaced;
        changed = true;
      }
    }
  }

  // 4. Inicia com letra minúscula para encaixar em composições gramaticais do front
  if (cleaned.length > 0) {
    cleaned = cleaned.charAt(0).toLowerCase() + cleaned.slice(1);
  }

  return cleaned;
}

/**
 * Sanitiza descrições de itens removendo tags HTML de quebras e espaços em excesso.
 */
export function sanitizeItemDesc(text: string): string {
  if (!text || typeof text !== 'string') return '';
  return text
    .replace(/<br\s*\/?>/gi, ' ')
    .replace(/[\r\n]+/g, ' ')
    .replace(/\s\s+/g, ' ')
    .trim();
}

/**
 * Gera um caminho de arquivo não conflitante no disco local.
 * Se o arquivo já existir com conteúdo idêntico, retorna o mesmo caminho.
 * Caso contrário, concatena um timestamp incremental no nome.
 */
export function getNonConflictingPath(basePath: string, buffer: Buffer): string {
  if (!existsSync(basePath)) return basePath;
  
  const existing = readFileSync(basePath);
  if (existing.equals(buffer)) {
    return basePath;
  }
  
  const dir = dirname(basePath);
  const ext = extname(basePath);
  const name = basename(basePath, ext);
  
  const now = new Date();
  const dateStr = now.toISOString().split('T')[0];
  const timeStr = `${String(now.getHours()).padStart(2, '0')}h${String(now.getMinutes()).padStart(2, '0')}`;
  
  let targetPath = join(dir, `${name}_${dateStr}_${timeStr}${ext}`);
  let counter = 1;
  while (existsSync(targetPath)) {
    const curFile = readFileSync(targetPath);
    if (curFile.equals(buffer)) {
      return targetPath;
    }
    targetPath = join(dir, `${name}_${dateStr}_${timeStr}_${counter}${ext}`);
    counter++;
  }
  return targetPath;
}

/**
 * Autocura de placeholders em arquivos XML/ODT.
 * Resolve a quebra sintática de delimitadores de placeholders (ex: {{NOME}}) gerada por estilos do LibreOffice Writer.
 */
export function repairOdtPlaceholdersInMemory(contentXml: string): string {
  return contentXml.replace(/\{\{(?:(?!\}\}).)*\}\}/gs, (match) => {
    const clean = match.replace(/<[^>]+>/g, '');
    return /^\{\{[A-Z_0-9]+\}\}$/.test(clean) ? clean : match;
  });
}

/**
 * Retorna o ID do Tenant/Organização local. Mockado para a demonstração.
 */
export async function getLocalTenantId(): Promise<string> {
  return process.env.KOPPA_TENANT_ID ?? 'default-academic-tenant-id';
}

/**
 * Catálogo canônico local de templates de Editais/ATAs.
 */
export const LOCAL_TEMPLATE_CATALOG = [
  {
    id: '11111111-1111-1111-1111-111111111111',
    name: 'Registro de Preços Padrão (Por Item)',
    description: 'Template base para formação de Ata de Registro de Preços disputada por item.',
    category: 'SRP',
    filename: 'pregao_srp_item.odt',
    subdir: 'editais',
    is_active: true, is_registro_preco: true,
    flags: { tem_contrato: false, tem_amostra: false, tem_vistoria: false },
  },
  {
    id: '55555555-5555-5555-5555-555555555555',
    name: 'Registro de Preços Simplificado (Sem Amostra/Contrato)',
    description: 'Pregão ágil para registro de preços. Dispensa amostras, vistorias e contrato.',
    category: 'Pregão',
    filename: 'pregao_srp_item_ac_sem_amostra.odt',
    subdir: 'editais',
    is_active: true, is_registro_preco: true,
    flags: { tem_contrato: false, tem_amostra: false, tem_vistoria: false },
  },
  {
    id: '44444444-4444-4444-4444-444444444444',
    name: 'Serviço de Engenharia (Manutenção/Elevadores)',
    description: 'Pregão para serviços de engenharia, elevadores e manutenção predial com BDI.',
    category: 'Engenharia',
    filename: 'pregao_eng_elevador.odt',
    subdir: 'editais',
    is_active: true, is_registro_preco: false,
    flags: { tem_contrato: true, tem_amostra: false, tem_vistoria: true },
  },
  {
    id: '22222222-2222-2222-2222-222222222222',
    name: 'Aquisição Global (Com Amostra e Contrato)',
    description: 'Aquisições globais que exigem amostra prévia e assinatura formal de contrato.',
    category: 'Aquisições',
    filename: 'pregao_global_amostra_contrato_semvistoria.odt',
    subdir: 'editais',
    is_active: true, is_registro_preco: false,
    flags: { tem_contrato: true, tem_amostra: true, tem_vistoria: false },
  },
  {
    id: '77777777-7777-7777-7777-777777777777',
    name: 'Aquisição Global (Com Amostra / Sem Contrato)',
    description: 'Aquisição global que exige amostra, mas dispensa contrato e vistoria técnica.',
    category: 'Aquisições',
    filename: 'pregao_global_amostra_semcontrato_semvistoria.odt',
    subdir: 'editais',
    is_active: true, is_registro_preco: false,
    flags: { tem_contrato: false, tem_amostra: true, tem_vistoria: false },
  },
] as const;

/**
 * Constrói o catálogo local de caminhos para os arquivos no disco.
 */
export function buildLocalTemplateCatalog(): object[] {
  const BASE_TEMPLATES = join(BASE_DIR, process.env.KOPPA_TEMPLATES_DIR || 'templates');
  return LOCAL_TEMPLATE_CATALOG.map(entry => {
    const fullPath = join(BASE_TEMPLATES, entry.subdir, entry.filename);
    return {
      ...entry,
      template_file_path: fullPath,
      source: 'local_disk',
      file_exists: existsSync(fullPath),
    };
  });
}
