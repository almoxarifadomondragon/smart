# V3.1 — Entrega e implantação oficial

**Estado em 02/12/2026: publicado no GitHub Pages e instalado no Supabase oficial qrcpprvxjgcnlxyushsg.** Banco, Edge Function e frontend estão implantados. Nenhum benchmark de escrita foi executado em produção.

## Diagnóstico e evidência
Base Git atualizada por fetch: d313e5517ed69fb8358414a75abb3ed6a4d06cea, sem novos commits remotos no início desta tarefa. Árvore inicialmente limpa. A leitura local de public/pdf-import-view.js confirmou extração PDF no navegador seguida de nova extração na Edge. A confirmação SQL atualizava items a cada linha, reexecutando triggers sobre JSON crescente. O fornecedor em lote usava save_picking_versioned e transmitia a separação inteira; save_picking_impl tomava a mesma trava global usada para alocações e duplicidades. O trigger procurava itens anteriores dentro de loops e concatenava repetidamente arrays JSONB.

Os tempos foram medidos antes de modificar as funções. Consulte V31_PERFORMANCE.md e V31_BENCHMARKS.json para amostras, mediana, p95 empírico, payloads, escopos e limites. Os 13 PDFs originais foram reprocessados: 521 linhas, 1.888 peças, dois projetos e oito destinos; zero divergências dos hashes de referência. O fluxo completo no navegador gerou oito separações no banco descartável, após justificar o aviso documental já existente na linha 56 de VH21347, sem mudar materiais ou quantidades.

## Alterações
- public/supplier-batch.js: controle do formulário existente, revisão de alterações, bloqueio de cliques duplicados, operação persistida no sessionStorage por usuário/separação, recuperação sem nova escrita e preservação do fornecedor digitado.
- public/operation-state.js: fila limitada e reconciliação de escritas duráveis.
- public/pdf-upload.js: extensão, tamanho, assinatura e hash no navegador; não extrai o pedido.
- public/pdf-import-view.js: fila de dois arquivos, progresso por nó de status, manutenção de arquivos validados, repetição apenas dos arquivos sem confirmação, recuperação de confirmação por lote e preservação de filtros/seleções/edições/página. Confirmação incerta bloqueia nova submissão; identificador sobrevive ao recarregamento na mesma sessão.
- public/api.js: espera limitada incluindo leitura do corpo, AbortController, limites de 20 s para GET, 45 s para requisições comuns, 120 s para envio PDF e 15 s para refresh; refresh compartilhado entre requisições simultâneas. Abort local não equivale a cancelar o servidor. Acrescentadas as RPCs de fornecedor.
- public/index.html: fixa a versão de entrada; imports de API e revisão PDF também são versionados para evitar mistura com arquivos antigos em cache.
- public/app.js: integra o formulário de fornecedor à operação dedicada, sem reenviar items no ambiente real. Demonstração continua local.
- supabase/functions/import-pdf-order/index.ts: mantém parser e validações; consulta staging por hash verificado no servidor antes de reextrair, reutiliza arquivo já validado e registra métricas consolidadas por arquivo (sem tokens/conteúdo).
- supabase/migrations/20261202131318_performance_v31.sql: nova migração incremental gerada pelo CLI oficial. Nenhuma migração histórica alterada.
- test/performance-v31.test.mjs e test/pdf-stage-performance.test.mjs: novos testes de performance, segurança e recuperação. Os contextos VM de test/manager-list.test.mjs e test/migration.test.mjs receberam os temporizadores e AbortController usados pelo código real.
- scripts/performance-fixture.mjs, benchmark-v31.mjs, benchmark-supplier-pdf-v31.mjs, benchmark-pdf-reading-v31.mjs, concurrency-v31.mjs e supplier-performance-harness.mjs: testes/medições exclusivamente locais.

## Contratos novos
update_picking_supplier_batch(p_id uuid, p_operation uuid, p_revision bigint, p_ids jsonb, p_all boolean, p_name text, p_code text, p_mode text, p_overwrite boolean) retorna estado, operação, documento, revisão e quantidade alterada. p_mode aceita empty/replace. p_all exige IDs vazios; seleção específica exige IDs válidos e existentes, sem repetição. O backend confirma o alcance e a sobrescrita, bloqueia Leitor/inativo/outro proprietário/confirmado/PDF pendente e compara revisão. O retorno durável é armazenado atomicamente com a alteração e a auditoria.

get_picking_supplier_operation(p_id uuid,p_operation uuid) consulta o retorno persistido para o proprietário e ator autorizados. Ausência retorna unknown e não autoriza nova gravação automática.

lookup_staged_pdf_order(p_actor uuid,p_batch uuid,p_hash text) é exclusiva de service_role e valida ator e lote antes de consultar a extração canônica persistida. O hash é calculado pela Edge a partir dos bytes recebidos, sem confiar em hash ou dados documentais do navegador.

A tabela privada supplier_operations tem RLS ativa, sem grants de tabela ao frontend, anon ou service_role. As duas RPCs de fornecedor concedem EXECUTE somente a authenticated e verificam operação no servidor. Nenhuma política existente é relaxada.

## Integridade e auditoria
A rotina dedicada reconstrói items uma única vez e muda apenas supplier_name/supplier_code. O trigger só utiliza o caminho rápido quando encontra a operação privada da mesma transação, usuário, documento e revisão. Compara todos os demais campos do documento e de cada item, inclusive ordem e IDs. Um GUC informado pelo cliente, sozinho, não concede permissão. As validações documentais completas permanecem para os demais caminhos; o buffer interno do trigger passa a array, mantendo as mesmas verificações e resultados.

A auditoria consolidada registra operação, ator, data/hora, revisão, escopo/modo e valores anterior/novo por item afetado, sem copiar documentos inteiros. A confirmação PDF mantém alocações e auditoria individuais, ordem da seleção, saldos e idempotência. Busca os dados selecionados e totais comerciais em conjunto e grava um array consolidado por separação.

## Locks
Mapeadas no código: confirmação/cancelamento/revisão documental, salvamento geral e verificação de duplicidades compartilham a chave 20261123. Elas ainda disputam saldos ou identidade de itens entre documentos. Essa trava foi preservada nesses caminhos. A nova atualização de fornecedor não altera esses recursos: usa FOR UPDATE somente no documento, preservando revisão e auditoria. Não foram removidos locks documentais ou criados índices sem justificativa.

## Testes executados
Suíte completa final: **134 aprovados, zero falhas, zero ignorados**. Inclui regressão V3 de PDF, BMA/BPZ, RefFab, SAT, saldos, imutabilidade, notas, caixas, romaneios, e-mail, destinatários e perfis. Edge testada com mocks: extração canônica única, cache sem reextração/upload e bloqueio do Leitor. Timeout inclui corpo da resposta, não repete escrita e consulta retorno persistido. Foram validados revisão obsoleta, outro usuário, Leitor, IDs inválidos, sobrescrita sem aprovação, modo somente vazios, subset, resposta atrasada e tentativa de falsificar operação para alterar quantidade PDF.

PostgreSQL 17.11 nativo descartável com conexões simultâneas: fornecedor independente durante trava global de outro documento; importação concorrente a fornecedor; conflito de duas abas; importações distintas; importações sobre mesmas linhas; bipagem concorrente a fornecedor. Todos passaram. Estresse de 5.000 linhas passou, com oito separações e 5.000 itens. Medições e limitações no relatório de performance.

Navegador: 13 PDFs reais enviados somente ao servidor localhost e extraídos somente no lado servidor desse harness; prévia com 521 linhas e geração de oito separações. Fornecedor em 500 itens PDF com perda simulada da resposta recuperou o resultado sem reenvio. Resultado incerto preservou campo e bloqueou Aplicar, oferecendo consulta de estado. Console sem erros nos cenários. Evidências em tmp/v31-pdf-521.jpg, tmp/v31-pdf-confirmed.jpg, tmp/v31-supplier-recovered.jpg e tmp/v31-supplier-uncertain.jpg (artefatos locais ignorados no Git). Nenhum e-mail real foi enviado.

## Implantação oficial e preservação

O acesso oficial foi restabelecido durante a tarefa. As 11 definições críticas capturadas no catálogo coincidem com a base validada. O bundle antigo da Edge foi reconstruído a partir de origin/main e comparado exatamente com o código implantado antes da troca. Foi mantido o limite statement_timeout=8s de authenticated/authenticator.

O plano Free não oferece backup automático. Foi capturada uma cópia privada de aproximadamente 1,3 MB das 14 tabelas de aplicação, definições, ACLs, políticas, colunas, constraints, triggers, sequências e metadados de Storage. Não inclui senhas Auth, segredos de Edge/Vault nem cópia binária dos PDFs; esses recursos não foram modificados. As 14 tabelas foram restauradas em PGlite descartável, comparadas integralmente, e a aplicação da migração seguida da restauração das definições anteriores manteve todos os registros. Artefatos privados em tmp/v31-production-backup.json, tmp/v31-rollback-functions.sql e tmp/v31-backup-restore-verification.json; não publicar esses arquivos.

A migração incremental foi executada com sucesso no SQL Editor de qrcpprvxjgcnlxyushsg. As ACLs foram verificadas: anon não executa as RPCs novas; authenticated executa as RPCs de fornecedor; lookup de staging não é acessível a authenticated. A tabela privada supplier_operations mantém RLS e iniciou vazia. Grants padrão de service_role do projeto permanecem; o frontend não recebeu privilégios de tabela.

Todos os romaneios que já estavam confirmados no checkpoint permaneceram idênticos. Gestores (17), destinatários (6), membros (6), caixas (8), linhas/alocações PDF (9/9), arquivos/lotes (32/7) e cinco entregas históricas e respectivas tentativas foram preservados. Não houve desaparecimento de documentos ou itens.

A atividade oficial continuou durante a captura e a instalação. Quatro rascunhos mudaram por ações legítimas de uma operadora: início, NF e três confirmações, registradas em oito novos eventos de auditoria e três tentativas de e-mail operacionais. As únicas mudanças nos itens existentes foram números de NF. Esses registros não foram revertidos. Não afirmar que as três tabelas operacionais ativas tiveram hashes congelados durante o trabalho. A migração não executa UPDATE/DELETE de registros existentes; os e-mails operacionais observados não foram testes executados pelo Codex.

A Edge import-pdf-order foi publicada pelo painel, com mensagem de sucesso; a visão Overview passou a indicar publicação recente. Após recarregar, o código ativo foi copiado do editor e comparado exatamente com tmp/pdf-edge-bundle.js. Não foram alterados seus segredos ou regras de autenticação.

## Observação operacional pendente

Os 134 testes e os benchmarks locais estão aprovados. Permanecem para acompanhamento de uso real os tempos de rede, Storage, CPU/memória hospedados e percentis com amostra maior. Não criar massa de teste no projeto oficial para obter essas métricas. O ensaio de 5.000 linhas passou no PostgreSQL isolado com o limite oficial de 8 s; capacidade de produção depende da carga concorrente e deve ser acompanhada. Nenhuma configuração de timeout foi ampliada.

## Reversão
Antes de instalar, exportar pg_get_functiondef/ACLs das funções modificadas do ambiente real. Em caso de problema, interromper novas gravações pela UI atualizada, reverter frontend e Edge ao commit anterior e restaurar as definições capturadas por nova migração revisada. Manter supplier_operations e auditorias; não apagar resultados duráveis nem registros oficiais. A versão anterior de frontend/Edge continua compatível com as RPCs antigas, preservadas pela migração.

## Reprodução local
node --test --test-isolation=none
node scripts/benchmark-v31.mjs before
node scripts/benchmark-v31.mjs after
node scripts/benchmark-supplier-pdf-v31.mjs
node scripts/benchmark-pdf-reading-v31.mjs

Concorrência opcional requer dependências temporárias: criar tmp/v31-postgres e executar pnpm --dir tmp/v31-postgres add embedded-postgres@17.11.0-beta.19 pg@8.16.3; depois node scripts/concurrency-v31.mjs. O pacote executa somente em localhost e usa senha aleatória de teste, sem credenciais oficiais. Os dados descartáveis ficam em tmp. Nenhuma dependência de produção foi adicionada e o lockfile principal foi preservado.

## Publicação verificada

Frontend: commit `eb8f7a65a526d18ac2600ff527e480610e4d1247`. Workflow [Publicar GitHub Pages #26](https://github.com/almoxarifadomondragon/smart/actions/runs/46900440044): Success, 47 s. Os sete arquivos públicos modificados responderam HTTP 200 e corresponderam integralmente aos arquivos testados, normalizando somente CRLF/LF. A tela inicial oficial abriu sem erros de console e carregou `app.js?v=3.1.20261202`. Os 25 arquivos da entrega no repositório foram comparados com a cópia testada, sem divergências.

A verificação de produção foi de leitura: não iniciou separações, não importou PDFs, não enviou e-mails nem executou benchmarks de escrita no projeto oficial. A validação funcional com escrita e os cenários de concorrência ocorreram em bancos descartáveis. O acompanhamento de latência sob carga real permanece operacional, sem alegação de SLA baseada em medições locais.
