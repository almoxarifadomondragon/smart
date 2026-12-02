# V3.2 — Cancelamento seguro de separações abandonadas

Estado: V3.2 instalada no Supabase oficial e publicada no GitHub Pages, com verificação concluída. Data: 02/12/2026. Base: 69bdc43cf48a84b970e97d0702c84b5163a89018. Destinos exclusivos: almoxarifadomondragon/smart e Supabase qrcpprvxjgcnlxyushsg.

## Inventário e riscos confirmados

Fetch confirmou a base sem novos commits no início. As 72 definições efetivas de funções públicas/privadas foram exportadas e comparadas com banco descartável: zero diferenças. Constraint de status real: draft/confirmed. Trigger único de UPDATE: smart_private.guard_pdf_document. Foram registrados 33 índices e limites authenticated/authenticator de 8 s; nada disso será aumentado. Não foi criado índice único restringindo rascunhos ativos. O inventário inicial não encontrou múltiplos rascunhos ativos por proprietário; a regra de negócios continua permitindo os históricos legítimos, com aviso no frontend.

Riscos tratados: reativar cancelada por APIs antigas; alterar romaneio confirmado; liberar alocação de outra separação; cancelar material vinculado fisicamente; repetição após perda de resposta; inversão de locks; contar cancelados como operacionais; módulos de API com sessões diferentes. A identificação de API permanece única entre login e administração, verificada em regressão.

## Contrato transacional

`cancel_picking(p_id uuid, p_expected_revision bigint, p_reason text, p_operation_id uuid, p_materials_returned boolean default false) returns jsonb`.

Retorna state=completed, operation_id, document_id, number, status=cancelled, revision, cancelled_at e allocations_released. Para recuperar sem nova escrita: `get_picking_cancellation(p_id uuid,p_operation_id uuid)`, com resultado persistido ou state=unknown. A RPC não confirma romaneio, não gera documento, não envia e-mail e não chama save_picking_impl.

Operador ativo cancela somente documento próprio. Administrador ativo pode cancelar documento de terceiros, preservando owner_id e responsible originais. Leitor, anônimo e inativo são bloqueados. EXECUTE das novas funções é exclusivo de authenticated; PUBLIC, anon e service_role foram revogados. A autorização de negócio permanece dentro da RPC. Nenhuma tabela privada recebeu acesso direto.

Revisão é validada após FOR UPDATE da chave primária. Manual sem origem documental não toma advisory lock global. PDF toma primeiro a trava 20261123, depois o documento, na mesma ordem da importação e salvamento. Confirmado, cancelado por outra intenção, envio sending/uncertain/sent e vínculo físico bloqueiam a operação. Motivo: 10–500 caracteres; documento vazio e próprio admite motivo padronizado do servidor. Com itens, declaração física explícita é obrigatória e auditada.

Uma linha privada por documento em cancellation_operations guarda somente intenção, ator e resultado, sem copiar itens. A chave primária é a identidade da operação; UNIQUE(document_id) impede conclusões ambíguas. A repetição com o mesmo ator/documento/parâmetros retorna o resultado anterior sem novo UPDATE ou auditoria; parâmetros diferentes são recusados. O registro privado inacabado e o contexto transacional validado pelo servidor constituem a evidência do caminho rápido do trigger. Um GUC forjado isoladamente não autoriza a transição.

Colunas novas: cancelled_at, cancelled_by (FK Auth), cancelled_by_name (nome congelado para leitura), cancellation_reason e cancellation_operation_id. Constraint exige metadados consistentes no estado terminal. Todo UPDATE posterior em cancelada é recusado, incluindo retorno a draft/confirmed. O evento picking.cancel inclui identidade, número, proprietário/responsável original, ator real, data, motivo, origem, itens/unidades, revisão anterior/posterior, operação, declaração e quantidade de alocações liberadas. Não replica itens completos.

## PDF e físico

Itens, volumes, IDs, números, fornecedores, RefFab, pedidos, quantidades e import_state permanecem intactos. A verificação documental é feita por conjuntos de UUIDs contra reservas e linhas originais. Origem/quantidade/destino/alocação incompatíveis ou saldo acima do original bloqueiam e exigem conferência administrativa. Somente reservas ativas com document_id=p_id recebem cancelled_at. Linhas, arquivos, resultado original do lote e reservas de documentos irmãos não são alterados. O saldo liberado admite nova importação, respeitando os mesmos limites e identidade original.

cancel_pdf_import continua distinto: somente revisão ou documentos remanescentes elegíveis permitem cancelar o lote; irmãos confirmados/iniciados continuam bloqueadores. Documentos já individualmente cancelados e reservas já canceladas não são regravados. pdf_import_details retorna estados atuais em uma consulta conjunta, sem substituir o resultado original do lote.

Qualquer physical_box_id bloqueia cancel_picking, inclusive em volume vazio. A regularização permanece no salvamento autorizado: trava referências antigas e novas por UUID, verifica destino e existência e impede desvínculo de caixa fechada ou com entrega. Uma caixa aberta in_use só volta a available após desaparecer o último vínculo de todos os documentos; o evento physical_box.release registra isso separadamente. O cancelamento nunca altera caixa ou entrega. Referência histórica anômala de cancelada bloqueia consulta operacional/fechamento para conferência e é excluída das somas materiais da pesquisa. Snapshots e e-mails históricos não são modificados.

## Interface e consultas

Botão separado Cancelar separação em rascunhos autorizados, incluindo PDF pending/active e documentos de terceiros para administrador. Modal apresenta número, destino, proprietário original, abertura, origem, itens/unidades/volumes, motivo e declaração. Botão fica bloqueado durante a operação. Intenção em sessionStorage é segregada por usuário e documento. Falha incerta consulta o resultado; nenhuma nova intenção é enviada automaticamente. Reabrir o modal preserva o identificador e oferece Consultar resultado. Unknown permanece bloqueado para conferência, sem alegar que houve rollback ou liberar reenvio cegamente.

Cancelada abre somente consulta, com motivo, data e autor do cancelamento, CSV/PDF/impressão autorizados; não oferece bipagem, fornecedor, criação de caixa, confirmação ou envio. O PDF exportado identifica CANCELADA. Nova separação detecta rascunho próprio e oferece continuar, cancelar anterior ou voltar; não cria outro automaticamente a partir do diálogo.

Dashboard exclui canceladas antes de percorrer JSONB. Pesquisa V3 mantém paginação de 20 e adiciona escopos draft/cancelled, com filtro explícito na Visão geral; all continua com ativas/confirmadas, sem carregar canceladas automaticamente. Romaneios continua confirmado. Períodos de canceladas usam cancelled_at, de rascunhos usam created_at. Duplicidades e sugestões de fornecedor excluem canceladas; busca de metadados exige alocação ativa e documento não cancelado. Consulta histórica autorizada continua disponível.

## Validação

Testes automatizados cobrem manual/QR 0/1/100/500/1000 itens; motivo e declaração; replay e alteração de parâmetros; conflito de revisão; autorização por papéis; RLS/escrita direta; GUC forjado; estado terminal e endpoints antigos; PDF pending/active; uma entre oito; reimportação e excesso; irmãos confirmados; inconsistência; lote parcialmente cancelado; vínculo físico compartilhado, último desvínculo e caixa fechada. A suíte completa de liberação e os resultados finais constam no bloco de implantação abaixo.

PostgreSQL nativo descartável testa duas abas/mesma intenção, intenções diferentes, independência manual da trava PDF, cancelamento versus fornecedor, QR, NF, confirmação, vínculo, cadastro e fechamento físico, dois PDFs e cancelamento versus importação. Transações são atômicas, sem deadlock aceito como resultado válido.

Homologação visual usou a aplicação completa com API apontada exclusivamente ao localhost e banco descartável. Confirmou aviso de rascunho, modal, cancelamento QR e PDF pendente, consulta preservada, indicadores e filtro de canceladas. A perda de resposta foi simulada; houve recuperação por operação. Transporte pode repetir uma conexão interrompida antes de receber headers: a identidade estável também impede efeitos duplicados nesse caso. Nenhum teste autenticado de escrita foi executado em produção e nenhum e-mail real foi enviado.

Regressão dos 13 PDFs: 521 linhas, 1.888 peças e oito destinos, mantendo hashes individuais e metadados. Testes de SMTP/entregas usam simulações e banco isolado. Avisos do PDF.js relativos a canvas em Node não afetam a extração textual validada.

## Performance e manutenção

Ver V32_PERFORMANCE.md e V32_BENCHMARKS.json. Amostras são locais; não são SLA de produção. Não há baseline de cancel_picking anterior, pois a RPC não existia. O cancelamento de lote tem semântica diferente e não foi apresentado como substituto.

A guarda compara colunas protegidas por igualdade nativa de registros, evitando serializar items inteiro para conferir metadados do fornecedor. A projeção é gerada do catálogo durante a migração e inclui todas as colunas vigentes. Migrações futuras que adicionem colunas devem regenerar essa projeção para manter cobertura integral. As verificações imutáveis de itens e permissões V3.1 foram mantidas. O comparativo pareado usa os mesmos documentos e 20 amostras por cenário, após dois aquecimentos.

## Backup e implantação

Supabase Free não foi tratado como tendo backup automático. Captura privada de 15 tabelas, definições, ACLs, RLS/políticas, constraints, colunas, triggers, sequências e índices. Os registros foram restaurados em memória e a migração aplicada: todas as linhas originais permaneceram iguais, descontando apenas as novas colunas nulas em picking_documents. Backup não contém senhas Auth, Vault ou arquivos binários Storage; nenhum desses recursos é modificado nesta entrega. Dados privados ficam em tmp ignorado pelo Git e não são publicados.

Sequência: homologar manual/QR; homologar PDF/saldos/concorrência; homologar interface/consultas/desempenho; preservar backup e testar restauração; instalar backend transacional; verificar dados/ACLs; publicar frontend completo em um commit; confirmar workflow Pages e identidade dos arquivos servidos. Nenhum botão é publicado antes da instalação da RPC.

## Reversão segura

Não publicar o frontend V3.1 antigo após existirem canceladas. Publicar uma versão compatível com status cancelled e sem o botão de novas operações, e revogar EXECUTE somente de cancel_picking para authenticated. Manter get_picking_cancellation, guarda terminal, colunas, linhas de operações/auditoria e consultas compatíveis. Nunca restaurar reservas, apagar cancelamentos ou reabrir documentos automaticamente. Definições anteriores servem para perícia/restauração isolada, não para rollback cego do banco operacional.

## Arquivos

- supabase/migrations/20261202180635_safe_picking_cancellation_v32.sql: estrutura, RPCs, trigger, compatibilidade de consultas e desvínculo físico.
- public/cancellation.js: formulário e operação durável; public/app.js: ações/consulta/aviso; public/api.js: contrato; public/administration.js e public/index.html: identidade de módulo/cache.
- public/history.js: filtros/indicadores; public/warehouse.js: anomalias físicas em demonstração; public/manifest-pdf.js: estado cancelado no PDF.
- test/cancellation-v32.test.mjs e test/cancellation-ui-v32.test.mjs: regressões novas; test/multiuser.test.mjs, test/migration.test.mjs e test/recipient-session.test.mjs: integração real da aplicação atualizada.
- scripts/performance-fixture.mjs: opção de corte de migrações para baseline; scripts/concurrency-v32.mjs: PostgreSQL nativo; scripts/cancellation-ui-harness.mjs: aplicação local completa.
- scripts/benchmark-v32.mjs, benchmark-paired-v32.mjs, benchmark-cancellation-v32.mjs, benchmark-cancelled-queries-v32.mjs e verify-v32-backup.mjs: reprodução das evidências.
- V32_SPEC.md: especificação original; V32_DELIVERY.md: este relatório; V32_PERFORMANCE.md e V32_BENCHMARKS.json: medições.

## Situação da liberação

Backend instalado pelo editor SQL, em transação. Primeira tentativa interrompida pela guarda de definições por CRLF/LF: foi confirmada ausência de colunas/tabela novas e igualdade das 72 funções anteriores. A comparação foi corrigida para normalizar ambos os lados e ganhou teste automatizado CRLF. A segunda tentativa concluiu integralmente.

Suíte final: 148 testes aprovados, zero falhas/ignorados. Concorrência nativa: 12 cenários aprovados. Restauração e migração do backup: 15 tabelas verificadas. Após instalação, as 74 funções correspondem às definições locais testadas. Nenhuma política, ACL de tabela ou ACL das 72 funções existentes foi alterada. As novas RPCs têm EXECUTE somente para authenticated; tabela privada tem RLS e nenhum acesso direto do frontend. Não houve aumento de timeout ou alteração de Edge Functions.

Preservação: todas as linhas originais das 15 tabelas continuam iguais, descontando somente as colunas novas nulas; zero IDs históricos ausentes. Os 45 documentos confirmados do backup permaneceram integralmente intactos, assim como as cinco entregas e suas tentativas de e-mail. Durante o trabalho, operadores adicionaram quatro documentos, duas caixas e novas importações, com 35 eventos operacionais próprios; essas inclusões legítimas foram preservadas. Nenhuma operação real foi cancelada pelo agente: a tabela de operações e a contagem de canceladas estavam ambas em zero na verificação anterior à publicação.

Publicação concluída: frontend no commit 181a0e71c9fc7a74c43bbc7363a1c8ba019e6712. [Publicar GitHub Pages #28](https://github.com/almoxarifadomondragon/smart/actions/runs/46947230733), acionado manualmente na branch main, terminou com Success em 28 s. Os oito arquivos públicos responderam HTTP 200 e corresponderam integralmente aos arquivos testados, normalizando somente CRLF/LF. A tela inicial carregou app.js?v=3.2.20261202 sem erros de console. Os 26 arquivos publicados foram comparados com a implementação local, sem divergências.

Nenhuma pendência de implementação/publicação identificada nesta entrega. Permanecem limites operacionais explícitos: métricas locais não são SLA de produção; resultado unknown exige conferência e não libera reenvio automático; qualquer vínculo físico exige regularização autorizada antes do cancelamento. A captura de backup é privada e não foi enviada ao repositório. Nenhuma separação real foi cancelada e nenhum e-mail real foi enviado pelo agente.
