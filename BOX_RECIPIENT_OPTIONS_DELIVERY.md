# Entrega — Cópias opcionais dos comprovantes de caixas

Data: 30/11/2026. Repositório oficial: almoxarifadomondragon/smart. Supabase: qrcpprvxjgcnlxyushsg.

## Diagnóstico
A distribuição era calculada por smart_private.box_delivery_review e congelada por close_physical_box. A revisão verificava materiais, romaneios, destino, destinatários obrigatórios e exceção administrativa para destino sem gestor. A reserva claim_box_delivery_email entregava o snapshot imutável ao SMTP; finish_box_delivery_email mantinha os estados e a proteção de resultados incertos. O reenvio já usava o snapshot original. As assinaturas vigentes foram consultadas no catálogo pg_proc do banco oficial antes da implementação.

## Implementação
Ambos os checkboxes começam desmarcados por novo fechamento. Elétrica consulta o cadastro existente, aceita até 30 contatos e bloqueia a opção sem cadastro válido. SAT permite Ordem SAT explícita e até 30 endereços pontuais separados por vírgula, ponto e vírgula ou nova linha. Destino ORDSAT consulta seu próprio gestor; projeto normal só procura SAT com identificador informado. Nenhum cadastro permanente é modificado. A exigência existente de gestor do destino ou exceção administrativa permanece.

A prévia mostra obrigatórios, opcionais e lista efetiva única. Alterar qualquer escolha invalida a aprovação e desabilita o fechamento. Respostas antigas não aprovam escolhas novas. O servidor recalcula tudo na confirmação, verifica fingerprint e mantém a trava por caixa e a idempotência. Alteração de materiais durante a revisão exige reabrir e conferir. As escolhas e observações ficam temporariamente em memória por usuário e caixa; cada nova caixa inicia sem opções. Fechamento concluído remove esse estado temporário.

O recipient_snapshot recebe choices (send_to_electrical, send_to_sat, sat_code, sat_emails, sat_manager_id), electrical e sat, mantendo roles, emails e campos obrigatórios existentes. Os papéis são preservados mesmo quando um endereço se repete; emails contém cada endereço uma única vez. Autor e data/hora continuam nos campos imutáveis de entrega; auditoria registra escolhas e papéis. Nenhuma escolha ou classificação é herdada dos romaneios.

## Arquivos
- public/box-delivery-recipients.js: controles, prévia, normalização e aprovação resistente a respostas fora de ordem; simulação local.
- public/app.js: integração à revisão de fechamento, estado temporário e confirmação com o payload aprovado.
- public/api.js: parâmetro p_options nas novas assinaturas; mantém compatibilidade de chamadas sem opções.
- public/style.css: estilos limitados à seção de destinatários.
- supabase/migrations/20261130182941_box_delivery_optional_recipients.sql: migração incremental gerada pelo CLI oficial, transacional e sem alteração de dados.
- test/box-recipient-options.test.mjs: testes de escolhas, concorrência de prévia e banco PostgreSQL isolado.
- scripts/box-recipient-harness.mjs: homologação visual com dados sintéticos e sem SMTP.
- BOX_RECIPIENT_OPTIONS_SPEC.md: especificação recebida.

## Banco e segurança
Novas assinaturas: preview_box_delivery(uuid,text,jsonb) e close_physical_box(uuid,text,text,text,jsonb). As assinaturas antigas permanecem inalteradas. Nenhuma migração histórica editada. As novas funções revogam EXECUTE de PUBLIC/anon e concedem a authenticated, com require_operator, search_path vazio e verificações de negócio existentes. Nenhuma tabela, RLS, conteúdo operacional do comprovante, caixa existente ou vínculo documental foi alterado. A migração não atualiza snapshots históricos.

## Edge Function
send-box-delivery foi inspecionada no projeto oficial. Seu código implantado foi comparado com o arquivo local e é igual. Não foi necessário alterá-la ou reimplantá-la: ela já usa exclusivamente recipient_snapshot.emails proveniente da reserva no banco, rejeita destinatários arbitrários no corpo da requisição e mantém Gmail SMTP, autenticação, reserva, reenvio, falha e resultado incerto. Não consulta novamente os cadastros no envio. Nenhum segundo serviço foi criado.

## Testes e evidências
Suíte completa: 126 testes aprovados, zero falhas e zero ignorados (node --test --test-isolation=none). Banco PGlite descartável: quatro combinações, múltiplos contatos Elétrica, ausência de cadastro, e-mail SAT inválido/ausente, duplicidade entre áreas e gestor/SAT, SAT cadastrado e não cadastrado com exceção administrativa, contato manual, projeto normal e ORDSAT com estação 0, dois romaneios consolidados, fingerprint obsoleto, fechamento idempotente, preservação de observações e materiais, snapshot imutável, reenvio original após mudança de cadastro, Leitor, operador inativo e anon. Regressão inclui romaneios, Material Elétrico, PDF, BMA/BPZ, gestores, caixas, NF e permissões.

Navegador: controles inicialmente desmarcados; confirmação desabilitada; prévia básica; alteração invalida; SAT sem e-mail bloqueia; Ordem SAT e e-mails adicionais produzem prévia com papéis e deduplicação. Larguras reais 390 e 768 sem transbordamento horizontal; console sem erros. Imagens locais: tmp/box-options-desktop.jpg e tmp/box-options-mobile.jpg (ignoradas no Git). Não houve fechamento nem envio real de e-mail na homologação.

Supabase oficial após instalação: hashes das cinco entregas históricas idênticos antes/depois; sete caixas e cinco tentativas de envio preservadas. RLS continua ativa em physical_boxes, physical_box_deliveries e physical_box_delivery_email_attempts. Privilégios conferidos no catálogo: anon sem EXECUTE; authenticated com EXECUTE nas novas assinaturas. Evidência técnica privada em tmp/box-options-history-before.json e tmp/box-options-history-after.json, sem publicar esses artefatos.

## Implantação e limites
A migração foi executada com sucesso pelo SQL Editor no projeto oficial, antes da publicação do frontend. O ambiente não possui tabela supabase_migrations.schema_migrations; não foi criado um histórico paralelo. Não reaplicar a migração já instalada. Novas instalações devem aplicar a sequência de migrações do repositório. Para outros ambientes, aplicar esta migração antes de atualizar os quatro arquivos de frontend, incluindo o novo módulo.

Reenvios existentes mantêm rigorosamente os destinatários originais; não existe edição de destinatários no reenvio. A seleção opcional não altera os romaneios. A comprovação de SMTP é automatizada com simulação; aceitação SMTP não comprova entrega final. Nenhum segredo foi incluído nos arquivos. Uma validação com entrega real e recebimento em caixas de correio não foi feita, para preservar os dados operacionais.
