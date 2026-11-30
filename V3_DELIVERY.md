# MONDRAGON SMART — entrega V3

Data: 30/11/2026. Repositório oficial: https://github.com/almoxarifadomondragon/smart. Supabase: qrcpprvxjgcnlxyushsg. Painel: https://almoxarifadomondragon.github.io/smart/.

## Implementação

- Pedidos com quaisquer duas letras e até 20 dígitos, identificados pelo conteúdo do PDF. Identificador completo preservado além do sequencial legado.
- Fornecedor/código, comprador, RefFab e BP extraídos dos documentos. Referência comercial BMA não é convertida em desenho BP. Destino operacional nunca é derivado da referência do desenho.
- Cada distribuição L mantém quantidade e destino próprios, inclusive entre páginas. Soma comercial validada no parser e PostgreSQL.
- ORDSAT com estação 0 na importação, QR e digitação. Responsável cadastrado por código exato ou adicional explicitamente conferido antes da confirmação. Destinatários congelados pelo mecanismo existente; cópia Elétrica preservada.
- Fornecedor opcional por item e em lote, com seleção, prévia, apenas vazios e confirmação de substituição. Nota Fiscal independente; alterações auditadas.
- Fornecedores/referências na separação, revisão, romaneio, caixas físicas e e-mails. Filtros de histórico por fornecedor, referência e pedido completo.
- Consulta explícita de metadados documentais somente com identidade completa e resultado único; não converte QR/Manual em origem PDF.
- PDF multipágina compartilhado entre download e anexo Gmail, usando pdf-lib 1.17.1 local com licença. Reserva, TLS, reconciliação de envio incerto e destinatários congelados preservados.

## Banco e preservação

Migração nova: `supabase/migrations/20261130123817_suppliers_sat_distributions_v3.sql`. Funções com search_path vazio; RPCs exigem membro/operador ativo conforme o caso. Cadastro de responsável exige administrador. Busca utiliza RLS existente. Helpers privados sem execução pública. Nenhuma migração histórica alterada, nenhum dado histórico preenchido artificialmente ou excluído.

Instalada no projeto oficial. Comparação antes/depois:

| Evidência | Antes e depois |
|---|---|
| Documentos | 20 |
| Hash dos documentos | c30e33c7360e23603242d795cb8960ea |
| Alocações | 0 |
| Hash das alocações | d751713988987e9331980363e24189ce |
| Hash das políticas RLS | b9f699a57388d8c1b27f4c59770c931e |

O banco não possui tabela de histórico de migrações; a versão prévia foi conferida por definições efetivas das funções. Diferenças legítimas em get_physical_box e search_picking_documents foram preservadas, incluindo source_order/source_line, import_state e filtro BPZ. A própria migração verifica hashes documentais dentro da transação e reverte se houver alteração.

## Validação

108 testes aprovados, sem falhas ou testes ignorados. Incluem PostgreSQL descartável com todas as migrações, permissões, imutabilidade, saldos, idempotência, metadados PDF, fornecedor/NF, destinatários SAT/Elétrica, reserva de envio, falha do PDF e anexo PDF real.

| PDF/conteúdo | Linhas | Unidades |
|---|---:|---:|
| YD22037 MECTROL | 23 | 64 |
| EZ22102 MECTROL | 2 | 70 |
| EZ22109 FESTO | 34 | 142 |
| VH21347 MAK original | 56 | 321 |
| VH21353 MAK original | 21 | 73 |
| VH21715 MAK original | 6 | 6 |

Os 13 PDFs BPZ anteriores mantiveram seus 14 campos originais por linha: 521 linhas, 1.888 unidades. Metadados V3 são aditivos. Os três arquivos MAK com sufixo `(2)` mencionados na especificação não estavam disponíveis; foram testados os originais correspondentes, sem afirmar equivalência binária.

Divergências reais permanecem sinalizadas e exigem justificativa: EZ22109 L14 (RefFab 532646 versus referência na tabela) e VH21347 L56 (RefFab BP26005-31100-270 versus 86648 - DN40KF AL).

Homologação visual local com banco descartável: os três PDFs novos geraram prévia de 59 linhas/276 unidades/10 separações, com uma pendência documental. Conferidos detalhes de fornecedor/RefFab/BP, filtro SAT, fornecedor em lote preservando NF, confirmação SAT com responsável adicional e download PDF. Nenhum e-mail operacional foi enviado. Leitor físico/câmera e entrega real de e-mail não foram exercitados nesta homologação.

## Arquivos

Frontend: `public/pdf-order-v3.js`, `public/pdf-orders.js`, `public/item-metadata.js`, `public/manifest-pdf.js`, `public/app.js`, `public/domain.js`, `public/administration.js`, `public/api.js`, `public/history.js`, `public/pdf-import-view.js`, `public/pdf-review.js`, `public/warehouse.js`, `public/style.css`, `public/vendor/pdf-lib/pdf-lib.esm.min.js`, `public/vendor/pdf-lib/LICENSE.md`.

Backend: nova migração acima; `supabase/functions/send-manifest/index.ts`, `supabase/functions/send-box-delivery/index.ts`. O import-pdf-order utiliza o parser compartilhado V3 via bundle.

Build: `scripts/build-manifest-edge.mjs`, `package.json`, `pnpm-lock.yaml`. Extrator: `node scripts/build-pdf-edge.mjs`; envio: `node scripts/build-manifest-edge.mjs`. Implantar os bundles gerados em tmp; o fonte send-manifest importa módulos compartilhados fora da pasta da função.

Testes: `test/v3-operational.test.mjs`, `test/gmail.test.mjs`, `test/multiuser.test.mjs`, `test/pdf-import-database.test.mjs`, `test/universal-codes.test.mjs`, `test/universal-database.test.mjs`.

Especificação integral: `V3_SPEC.md`. Artefatos privados de homologação ficam em tmp ignorado; PDFs reais e extrações não devem ser publicados.

## Operação seguinte

Validar na rotina o primeiro pedido com revisão das divergências e destinatários reais. Conferir anexo/recebimento após o primeiro envio autorizado; em status incerto verificar Enviados e reconciliar antes de repetir. Não repetir a migração já instalada. Não importar os PDFs de homologação em produção apenas para testar.
