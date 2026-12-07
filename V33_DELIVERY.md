# MONDRAGON SMART V3.3 — relatório de implementação

Data: 07/12/2026. Destinos exclusivos: `almoxarifadomondragon/smart` e Supabase `qrcpprvxjgcnlxyushsg`.

## Situação da entrega

Implementação em branch local `feat/v33-safe-physical-management`, baseada em `be139bc1b28db8f05cc182423e0ec4f8bfa648b2` (V3.2 oficial). Backend e interface publicados; declaração obrigatória ativa no servidor. A exceção de desempenho descrita em `V33_PERFORMANCE.md` foi aprovada explicitamente pelo usuário em 07/12/2026; implantação autorizada e concluída.

Nenhuma separação, caixa, entrega ou alocação oficial foi alterada pelo agente. O caso #000095 e as caixas CX-000013/CX-000014 não foram regularizados ou cancelados automaticamente. Nenhum e-mail real foi enviado.

## Diagnóstico e dependências

O catálogo oficial foi consultado em modo somente leitura: 74 funções, 71 constraints, três triggers preexistentes, quatro políticas SELECT e 16 tabelas de aplicação. RLS está ativo nessas tabelas. Os perfis são validados em `app_members`; metadados editáveis de Auth não autorizam operações.

O vínculo original está em `picking_documents.boxes[].physical_box_id`. Os itens referenciam o UUID do volume interno. Não existe relação um-para-um entre romaneio e caixa física. A confirmação e o envio do romaneio usam o documento original; os comprovantes de entrega usam snapshots imutáveis.

Mapeamento das dependências:

| Caminho | Tratamento V3.3 |
|---|---|
| `save_picking` / `save_picking_versioned` / `save_picking_impl` | Validação existente preservada; sincronização transacional do vínculo vigente; liberação considera vínculos vigentes |
| `check_physical_boxes` | Rejeita caixa fechada/cancelada e destino incompatível |
| `create_physical_box` | Mantém UUID idempotente; verifica nomes normalizados também no servidor |
| `get_physical_box` | Conteúdo pelo vínculo vigente; verifica destinos e anomalias de separação cancelada |
| `list_physical_boxes` | Somente caixas disponíveis/em utilização e destino exato |
| `search_physical_boxes` | Paginação de 20 preservada; soma e filtros documentais pelo vínculo vigente; canceladas somente por filtro explícito |
| `preview_box_delivery` / `box_delivery_review` | Consomem o conteúdo vigente e preservam regras de destinatários |
| Sobrecargas de `close_physical_box` | Protocolo de lock existente mantido; snapshots novos refletem o vínculo vigente |
| Sobrecargas de `finalize_picking` | Conferem estados físicos e aprovação explícita da revisão atual para volumes sem vínculo |
| `finalize_picking_v33` | Nova entrada transacional: revisão, declaração e confirmação no mesmo lock do documento |
| `guard_pdf_document` / `cancel_picking` | Mantidos; não há exceção para editar romaneio confirmado ou cancelar separação com vínculo físico |
| Dashboard / pesquisa V3 de romaneios | Contagens documentais permanecem documentais; sem consulta do histórico de ajustes |
| Pesquisa de materiais / duplicidades / saldos PDF | Itens e alocações não mudam com a regularização |
| Etiquetas | Romaneio confirmado resolve a caixa vigente antes de imprimir; caixa cancelada não emite etiqueta operacional |
| CSV/PDF do romaneio original | Preservados; comprovante complementar separado |
| Edge `send-manifest` | Mantida; envia o romaneio original, sem reenvio automático por regularização |
| Edge `send-box-delivery` | Mantida; usa o snapshot congelado na entrega |
| Edge `import-pdf-order` / `manage-users` | Mantidas; extrator, autenticação e permissões não modificados |

## Modelo de dados

Migração incremental gerada inicialmente pela CLI Supabase:
`supabase/migrations/20261207184202_safe_physical_management_v33.sql`.

A migração tem transação única, `lock_timeout=5s` e guardas das definições oficiais afetadas, normalizadas para LF/CRLF. Uma divergência de função ou constraint aborta toda a instalação.

Novas estruturas privadas, com RLS e sem acesso direto para `PUBLIC`, `anon`, `authenticated` ou `service_role`:

- `physical_box_operations`: intenção, ator, tipo, parâmetros imutáveis e resultado persistido.
- `physical_box_link_adjustments`: histórico complementar, motivo, conferência, revisão e snapshot para o comprovante.
- `physical_box_current_links`: uma linha por documento/volume, índice por caixa. Inclui vínculos originais e regularizados; `adjustment_id` nulo identifica o original.
- `physical_box_usage`: marca permanente de utilização, inclusive vínculo a rascunho vazio.
- `unbound_volume_approvals`: declaração vinculada ao ator e revisão do documento.
- `physical_management_settings`: ativação controlada da exigência de declaração durante a transição.

Os vínculos originais existentes são copiados para a nova projeção indexada; nenhuma linha histórica de `picking_documents` é reescrita. Um trigger sincroniza essa projeção durante salvamentos de rascunhos. Regularizações atualizam apenas a projeção e o histórico complementar. O histórico de ajustes possui trigger de imutabilidade.

`physical_boxes` recebe estado terminal `cancelled` e metadados de motivo, observações, responsável, data, operação e conferência física. Constraints exigem consistência. Um trigger impede exclusão, reativação e mudança do destino/identidade.

## Matriz de autorização e integridade

| Operação | Administrador ativo | Operador ativo | Leitor |
|---|---|---|---|
| Consulta e comprovantes | Sim | Sim | Sim |
| Cancelar caixa vazia elegível | Própria ou de terceiros | Apenas própria | Não |
| Regularizar romaneio confirmado | Sim | Não | Não |
| Cadastrar/vincular em rascunho | Apenas rascunho próprio | Apenas rascunho próprio | Não |
| Ignorar projeto/estação | Nunca | Nunca | Nunca |

Cancelar exige caixa disponível, conferência física e ausência de vínculos, uso anterior, entrega, fechamento e dependências históricas. Ter zero unidades na tela não comprova elegibilidade. Uma caixa sem evento confiável de criação também é bloqueada conservadoramente.

Regularização exige volume completo com materiais, documento confirmado, motivo e conferência física. Origem e destino devem estar abertos, sem entrega e com o mesmo projeto/estação do documento e seus itens. Não altera itens, quantidades, proprietário, confirmação, JSONB original, alocações, destinatários ou comprovantes anteriores.

Os novos RPCs têm `EXECUTE` apenas para `authenticated`, autorização explícita e `search_path=''`. Helpers permanecem privados. Grants e políticas anteriores não são ampliados.

## Locks, atomicidade e idempotência

1. Lock consultivo por UUID da intenção (namespace próprio, não global).
2. Quando o fluxo usa o salvamento documental existente, preserva primeiro o lock documental `20261123` já exigido pela V3.2.
3. Lock da linha do documento.
4. Locks das caixas envolvidas em ordem crescente de UUID.
5. Atualização de projeção, estado, resultado e auditoria na mesma transação.

Cancelamento de caixa e fechamento travam apenas a caixa, sem esperar por linhas de documentos. Regularizações distintas não recebem novo lock global. Nomes semelhantes usam lock consultivo específico de destino/nome normalizado.

Uma intenção repetida com os mesmos parâmetros/ator recupera o resultado persistido. Reutilização com outro ator/tipo/parâmetros é rejeitada. O frontend preserva a intenção em `sessionStorage`, impede duplo clique e consulta o resultado após resposta perdida. Resultado incerto não provoca reenvio automático.

## Interface

Mantém a identidade Mondragon. Acrescenta cancelamento com declaração física, aviso para inutilizar etiqueta, filtros de canceladas/ativas/sem materiais, consulta de vínculo original/vigente, histórico sob demanda e regularização exclusiva do administrador.

O cadastro permite escolher caixa semelhante existente, justificar outra caixa ou cadastrar antecipadamente uma caixa vazia. O caminho padrão cadastra e vincula em transação única, mantendo revisão e guardas PDF.

Na revisão do romaneio, volumes com materiais sem caixa física são destacados com nomes, registros e unidades. É possível vincular ou declarar explicitamente a operação sem vínculo. Alterar a revisão invalida a aprovação. O backend impede que o frontend antigo contorne a declaração após a ativação.

O comprovante complementar é consultável, imprimível e baixável em PDF, com identidade única, materiais, quantidades, origem/destino, motivo, administrador e conferência física. Seu PDF foi renderizado e inspecionado localmente. O envio opcional desse novo comprovante por e-mail não foi implementado nesta entrega; consulta, impressão e download em PDF estão disponíveis, e os envios de romaneios/entregas existentes permanecem intactos.

## Validação e evidências

- Base V3.2: 148 testes aprovados antes das alterações.
- Regressão final: 163 testes aprovados, zero falhas/skip, 42.249 ms; `tmp/v33-release-tests.log`. Inclui confirmação transacional por revisão e transferência isolada em romaneio com vários volumes.
- Concorrência: `scripts/concurrency-v33.mjs`, PostgreSQL nativo local, 15 corridas e espera de lock observada; evidência em `tmp/v33-concurrency.json`.
- Testes novos de banco: cancelamento, uso histórico, replay, destino BMA/BPZ/ORDSAT, normalização, permissões, SQL direto, regularização sucessiva, caixa compartilhada, PDF e comprovante congelado.
- Testes novos de interface: duplo clique, resposta perdida, reabertura da intenção incerta, escaping e geração de PDF.
- Regressão preserva os 13 PDFs reais: 521 linhas, 1.888 peças, oito destinos e hashes individuais.
- Homologação visual usa `scripts/physical-management-ui-harness.mjs` em localhost e banco descartável. Nenhum endpoint oficial é usado pelos testes de escrita.
- Evidências visuais finais: `tmp/v33-poka-yoke-ui.png`, `tmp/v33-cancelled-box-ui.png`, `tmp/v33-adjustment-history-ui.png`; console final sem erros em `tmp/v33-ui-console.json`.
- Backup privado atualizado em `2026-12-07T19:36:20.106253Z`, 16 tabelas (101 separações, 18 caixas, 444 alocações); `scripts/verify-v33-backup.mjs` restaurou e aplicou a migração preservando integralmente todas as linhas originais. As três sequências foram restauradas preservando lacunas; 35 índices foram inventariados e nenhum vínculo original órfão foi encontrado. Não é um backup de credenciais Auth, Vault ou binários Storage, que não são modificados pela V3.3.

Inventário, backup, logs, identificadores operacionais e evidências privadas estão em `tmp/`, ignorado pelo Git. Não publicar esses arquivos. Os benchmarks versionados usam somente dados sintéticos.

## Publicação e homologação operacional

1. Aprovação específica recebida para o custo adicional de 0,3–1,1 ms em cinco fluxos, documentado em `V33_PERFORMANCE.md`.
2. Backend instalado, interface V3.3 publicada e declaração ativada após conferir o Pages. Commit da interface: `83dab3f96ab0f68e98d6ad0c731d770a24420b47`. [Workflow #30](https://github.com/almoxarifadomondragon/smart/actions/runs/47903596391): Success, 32 segundos, execução manual na main.
3. Homologação operacional do caso #000095 pelo responsável, após conferência física. CX-000012 permanece incompatível (estação 31400); CX-000013 e CX-000014 pertencem a 26011/31300. Não escolher ou cancelar caixas automaticamente.

Os passos de instalação, ativação e rollback estão em `V33_OPERATIONS.md`. Verificação pós-migração: 92 definições instaladas coincidem com o código testado; todas as linhas das 16 tabelas originais permanecem idênticas, incluindo 94 romaneios confirmados. Estado inicial: zero cancelamentos de caixas e zero regularizações. Estado final verificado por consulta independente: `enforce_unbound=true`; confirmação autenticada permitida e anônima negada. Zero cancelamentos de caixas e zero regularizações foram executados pelo agente.

## Arquivos da entrega

- `public/app.js`, `public/api.js`, `public/administration.js`, `public/warehouse.js`, `public/box-search.js`, `public/index.html` e novo `public/physical-management.js`.
- `.github/workflows/pages.yml`: valida compatibilidade antes do upload do artifact.
- `scripts/verify-v33-release.mjs`, `scripts/build-v33-migration.mjs`, `scripts/benchmark-v33.mjs`, `scripts/concurrency-v33.mjs`, `scripts/verify-v33-backup.mjs`, `scripts/physical-management-ui-harness.mjs`.
- `supabase/v33-physical-management.sql`, `supabase/v33-base-functions.json` e migração incremental indicada acima.
- `test/physical-management-v33.test.mjs`, `test/physical-management-ui-v33.test.mjs`; fixture de `test/electrical-database.test.mjs` passa a usar nomes distintos para preservar seu escopo diante da prevenção de duplicidades.
- `V33_SPEC.md`, `V33_DELIVERY.md`, `V33_OPERATIONS.md`, `V33_PERFORMANCE.md`, `V33_BENCHMARKS.json`, `V33_PAYLOADS.json`.

Documentação técnica consultada: [funções de banco](https://supabase.com/docs/guides/database/functions), [RLS](https://supabase.com/docs/guides/database/postgres/row-level-security) e [changelog Supabase](https://supabase.com/changelog). Nenhuma atualização de SDK ou mudança de autenticação foi necessária.

## Verificação da versão servida

[Pages oficial](https://almoxarifadomondragon.github.io/smart/): inventário ao vivo confirmou `app.js`, `api.js`, `administration.js` e `warehouse.js` com `v=3.3.20261207`, e a demonstração exibiu o rodapé V3.3 sem erros de console. A verificação foi realizada no navegador, pois o resolvedor DNS da linha de comando não conseguiu resolver o domínio; não se afirma comparação byte a byte dos arquivos HTTP servidos. Os 26 arquivos do repositório remoto foram comparados ao conteúdo local, com igualdade após normalizar CRLF/LF. O workflow executou a validação de compatibilidade antes de publicar.

A consulta final confirmou #000095 ainda `confirmed`, 26011/31300, um item/uma unidade e zero vínculos físicos vigentes. A escolha de CX-000013 ou CX-000014 exige conferência física; CX-000012 segue incompatível.

Pendência opcional: envio por e-mail do comprovante complementar. Pendência operacional: homologar o caso real e decidir eventual cancelamento da caixa excedente. Não houve envio de e-mail real durante os testes.
