/**
 * local/teste_demonstracao.ts
 *
 * Script executável para demonstração prática da persistência local (SQLite V5):
 * - Inicializa o banco local através de 'state.ts'.
 * - Executa inserções e atualizações usando as queries de 'helpers.ts'.
 * - Testa rotinas de auditoria local (Audit Log) e sanitização de dados.
 * - Exibe o estado interno das tabelas em formato tabular no console.
 *
 * Como executar:
 *   bun run local/teste_demonstracao.ts
 */

import { localDb } from './state';
import { insertLocalEdital, updateLocalEdital, logLocalAudit, sanitizeObjetoContratacao } from './helpers';

console.log("=====================================================================");
console.log("⚡ DEMONSTRAÇÃO PRÁTICA: ARQUITETURA DE BANCO DE DADOS LOCAL (SQLite) ⚡");
console.log("=====================================================================\n");

// Limpeza de execuções anteriores para garantir um teste reproduzível e isolado
localDb.exec("DELETE FROM local_editais;");
localDb.exec("DELETE FROM local_audit_log;");

console.log("⏳ [1] Inserindo edital bruto recebido no sistema...");
const editalId = crypto.randomUUID();
const editalBruto = {
  id: editalId,
  filename: "pregao_eletronico_11_2025.pdf",
  sync_status: "generating",
  objeto: "O presente Termo de Referência tem como objeto a eventual aquisição de registro de preços para aquisição de computadores desktop de alto desempenho.",
  orgao: "Tribunal Regional Eleitoral",
  created_at: new Date().toISOString()
};

// Executa o Prepared Statement de inserção
insertLocalEdital(editalBruto);
console.log("   ✔ Edital registrado com sucesso na tabela 'local_editais'.");

// Registra auditoria local de criação
logLocalAudit(
  "sessao-teste-123",
  "session",
  editalId,
  "create",
  null,
  null,
  null
);
console.log("   ✔ Log de Auditoria gravado na tabela 'local_audit_log'.\n");

console.log("⏳ [2] Executando processo de sanitização de dados no Objeto da Contratação...");
const objetoLimpo = sanitizeObjetoContratacao(editalBruto.objeto);
console.log(`   🔸 Objeto Original: "${editalBruto.objeto}"`);
console.log(`   🔹 Objeto Sanitizado: "${objetoLimpo}"\n`);

console.log("⏳ [3] Atualizando registro no banco SQLite local com os dados limpos...");
updateLocalEdital(editalId, {
  objeto: objetoLimpo,
  sync_status: "synced",
  synced_at: new Date().toISOString()
});
console.log("   ✔ Registro atualizado com sucesso (Status: 'synced').");

// Registra auditoria local de atualização
logLocalAudit(
  "sessao-teste-123",
  "session",
  editalId,
  "update",
  "objeto",
  editalBruto.objeto,
  objetoLimpo
);
console.log("   ✔ Log de Auditoria de alteração gravado.\n");

console.log("=====================================================================");
console.log("📊 RESULTADO FINAL - TABELA: local_editais");
console.log("=====================================================================");
const editais = localDb.query("SELECT id, filename, sync_status, objeto, orgao FROM local_editais").all();
console.table(editais);

console.log("\n=====================================================================");
console.log("📊 RESULTADO FINAL - TABELA: local_audit_log (Audit trail)");
console.log("=====================================================================");
const auditLogs = localDb.query("SELECT entity_type, action, field, old_value, new_value, occurred_at FROM local_audit_log").all();
console.table(auditLogs);

console.log("\n✅ Demonstração concluída com sucesso!");
console.log("O banco local 'local_koppa.db' foi criado e manipulado com transações ACID.");
console.log("=====================================================================");
