# MONDRAGON — ALMOXARIFADO SMART
## ESPECIFICAÇÃO TÉCNICA DE IMPLEMENTAÇÃO
### V3.2 — Cancelamento Seguro de Separações Abandonadas

**Repositório:** https://github.com/almoxarifadomondragon/smart

**Versão-base verificada:** commit `69bdc43cf48a84b970e97d0702c84b5163a89018`

**Data da análise:** 02/12/2026

**Arquitetura:** JavaScript / GitHub Pages / Supabase PostgreSQL / Edge Functions

**Tipo:** Evolução funcional com impacto em integridade documental.

**Prioridade:** Alta.

**Diretriz principal:** Implementar cancelamento individual, seguro e auditável, preservando integralmente o desempenho e as regras de negócio existentes.

---

# 1. OBJETIVO

Permitir que operadores e administradores cancelem separações iniciadas e posteriormente abandonadas, sem excluir registros e sem prejudicar a rastreabilidade de materiais.

O cancelamento deverá atender:

- Separações manuais.
- Separações realizadas por leitura QR Code.
- Separações importadas por PDF ainda pendentes de início.
- Separações importadas por PDF já iniciadas.
- Separações com itens e quantidades registradas.
- Importações PDF contendo múltiplas separações.

O cancelamento não poderá alterar romaneios confirmados nem caixas físicas entregues.

A nova funcionalidade deverá permitir que o usuário abandone legitimamente uma atividade sem deixar um rascunho ativo bloqueando outras operações.

**Proibido utilizar exclusão física como mecanismo normal de cancelamento.**

# 2. DIAGNÓSTICO DA ARQUITETURA ATUAL

Antes de desenvolver, atualizar a branch de trabalho e confirmar se ocorreram novos commits.

O código atual possui as seguintes estruturas principais.

## 2.1. Separações

Tabela:

`public.picking_documents`

Campos relevantes:

- `id`
- `number`
- `owner_id`
- `responsible`
- `project`
- `station`
- `status`
- `import_state`
- `items`
- `boxes`
- `revision`
- `created_at`
- `confirmed_at`
- `email_recipients`
- `recipient_snapshot`

O campo `status` diferencia `draft` e `confirmed`.

O campo `import_state` diferencia estados de importação PDF, incluindo `pending`, `active` e `cancelled`.

Não confundir cancelamento documental da separação com cancelamento do lote PDF.

## 2.2. Importação documental

Tabelas:

- `smart_private.pdf_import_batches`
- `smart_private.pdf_import_files`
- `smart_private.pdf_order_lines`
- `smart_private.pdf_order_allocations`

A tabela de alocações utiliza:

- `document_id`
- `item_id`
- `line_id`
- `quantity`
- `cancelled_at`

Existe índice por `document_id` e índice parcial para alocações ativas por linha.

A V3.1 passou a consolidar gravações de itens durante a confirmação de lotes.

Preservar integralmente essa otimização.

## 2.3. Caixas físicas

Tabelas:

- `smart_private.physical_boxes`
- `smart_private.physical_box_deliveries`
- `smart_private.physical_box_delivery_email_attempts`

Os vínculos entre volumes e caixas físicas são registrados no JSONB `boxes` de cada separação.

Uma mesma caixa física pode estar relacionada a diferentes romaneios.

Comprovantes de entrega possuem controles de imutabilidade.

## 2.4. Auditoria

Tabela:

`smart_private.audit_log`

O cancelamento deverá produzir evento próprio, incluindo ator, separação, motivo, operação, data/hora e consequências documentais.

## 2.5. Controle de performance

Preservar:

- RPC de fornecedor em massa.
- Operações duráveis e idempotentes.
- Controle de revisão.
- Cache de PDFs validados.
- Confirmação PDF consolidada.
- Fila limitada de uploads.
- Proteções contra duplicidade.
- Controles transacionais.

---

# 3. DECISÕES DE ARQUITETURA

## DA-01 — Cancelamento lógico

Adicionar `cancelled` ao ciclo de vida da separação.

Estados finais:

- `draft`: em andamento.
- `confirmed`: romaneio confirmado.
- `cancelled`: separação cancelada.

O estado `cancelled` será terminal.

Não permitir retorno a `draft` por edição convencional.

## DA-02 — Preservação documental

Ao cancelar:

- Preservar ID.
- Preservar número.
- Preservar proprietário original.
- Preservar código do projeto.
- Preservar estação.
- Preservar itens.
- Preservar caixas e volumes históricos.
- Preservar fornecedor.
- Preservar dados de origem.
- Preservar histórico e auditoria.

Não apagar nem reconstruir o JSONB dos itens como parte normal do cancelamento.

## DA-03 — Operação única

Criar uma RPC específica para cancelamento.

Não utilizar `save_picking_versioned()` para essa finalidade.

Não reutilizar `cancel_pdf_import()` como operação individual.

## DA-04 — Proteção física conservadora

Na implementação inicial, qualquer vínculo efetivo com uma caixa física deverá bloquear o cancelamento.

O usuário será orientado a regularizar primeiro o vínculo por um fluxo autorizado.

A nova RPC não poderá:

- Desvincular caixas automaticamente.
- Reabrir caixas.
- Liberar caixas físicas.
- Apagar materiais físicos.
- Alterar comprovantes.
- Modificar outras separações.

Essa decisão reduz o risco da implantação e elimina a necessidade de modificar os cálculos de disponibilidade física durante a transação de cancelamento.

## DA-05 — Cancelamento individual de PDF

O cancelamento de uma separação PDF deverá afetar apenas suas alocações.

O lote original permanecerá registrado e os demais documentos do lote não serão modificados.

## DA-06 — Nenhum cancelamento automático

Não cancelar separações por tempo de inatividade.

Separações antigas poderão ser sinalizadas na interface, mas somente um usuário autorizado poderá executar o cancelamento.

---

# 4. MATRIZ COMPLETA DE REGRAS

| Situação | Resultado |
|---|---|
| Rascunho manual vazio | Permitir |
| Rascunho manual com itens | Permitir com justificativa |
| Rascunho QR com itens | Permitir com justificativa |
| PDF pendente de início | Permitir cancelamento individual controlado |
| PDF iniciado | Permitir após validações |
| PDF com materiais associados a caixa física | Bloquear até regularização |
| Manual com caixa física vinculada | Bloquear até regularização |
| Caixa física fechada | Bloquear |
| Entrega confirmada | Bloquear |
| Romaneio confirmado | Bloquear |
| Envio de romaneio em andamento | Bloquear cancelamento comum |
| Separação de outro operador | Somente administrador |
| Usuário Leitor | Proibir |
| Usuário inativo | Proibir |
| Separação já cancelada | Retornar resultado persistido sem novos efeitos |
| Operação concorrente com revisão diferente | Rejeitar por conflito |
| Mesmo cancelamento enviado duas vezes | Não duplicar efeitos |
| PDF com outras separações confirmadas no lote | Preservar as demais |
| PDF com saldo parcialmente alocado | Liberar somente as alocações da separação cancelada |

O administrador não poderá ignorar os bloqueios físicos e documentais.

---

# ETAPA 1 — CANCELAMENTO MANUAL E QR CODE

# 5. ALTERAÇÕES NO BANCO

## RF-01 — Adicionar o novo estado

Criar migração incremental compatível com a estrutura existente.

Modificar a constraint de `picking_documents.status` para permitir:

- `draft`
- `confirmed`
- `cancelled`

Não eliminar valores históricos.

Antes de modificar a constraint, consultar sua definição real com `pg_get_constraintdef()`.

Não pressupor nomes de constraints sem verificar o catálogo.

## RF-02 — Metadados do cancelamento

Adicionar, conforme a estrutura vigente:

```sql
-- Esboço de alteração; não executar isoladamente.
ALTER TABLE public.picking_documents
  ADD COLUMN cancelled_at timestamptz,
  ADD COLUMN cancelled_by uuid,
  ADD COLUMN cancellation_reason text,
  ADD COLUMN cancellation_operation_id uuid;
```

Criar a relação de `cancelled_by` com Auth, quando adequada ao modelo atual.

Avaliar constraint de consistência para exigir os metadados quando `status = 'cancelled'`.

Utilizar índice ou constraint `UNIQUE` para a identidade da operação, se necessário, evitando gravações idempotentes ambíguas.

Não aplicar `NOT NULL` indiscriminadamente aos registros históricos.

## RF-03 — Justificativa

Para separação com itens, exigir justificativa de 10 a 500 caracteres.

Para separação comprovadamente vazia e sem vínculos, permitir motivo padronizado, como:

"Separação iniciada por engano — sem materiais registrados."

Não usar somente o texto do frontend como validação.

## RF-04 — Auditoria

Registrar um evento:

`picking.cancel`

Informações mínimas:

- UUID da separação.
- Número.
- Responsável original.
- Usuário que cancelou.
- Data/hora.
- Motivo.
- Origem da separação.
- Quantidade de itens.
- Quantidade de unidades.
- Revisão anterior.
- Revisão posterior.
- Identificador da operação.
- Quantidade de alocações documentais canceladas.

Não duplicar o JSON completo dos itens na auditoria.

---

# 6. RPC DE CANCELAMENTO

## RF-05 — Nova função

Nome sugerido:

`public.cancel_picking`

Contrato sugerido:

```sql
-- Assinatura proposta.
public.cancel_picking(
  p_id uuid,
  p_expected_revision bigint,
  p_reason text,
  p_operation_id uuid
) RETURNS jsonb
```

O retorno deverá conter:

- Identificador da operação.
- Identificador da separação.
- Número.
- Estado final.
- Revisão.
- Data/hora do cancelamento.
- Quantidade de alocações liberadas.
- Resultado da operação.

## RF-06 — Segurança

A função deverá:

1. Exigir usuário autenticado e ativo.
2. Rejeitar Leitor.
3. Autorizar operador somente em separação própria.
4. Autorizar administrador em separação própria ou de terceiros.
5. Validar revisão.
6. Rejeitar documentos confirmados.
7. Rejeitar documentos com dependências incompatíveis.
8. Executar exclusivamente o escopo aprovado.

Utilizar `SECURITY DEFINER` somente se necessário para manipular tabelas privadas, mantendo `search_path` fixo e autorização explícita por `auth.uid()`.

Revogar EXECUTE de `PUBLIC` e `anon`.

Conceder EXECUTE somente a `authenticated`.

Não conceder acesso direto às tabelas privadas.

## RF-07 — Idempotência

Utilizar `p_operation_id` como chave da intenção de cancelamento.

A função deverá distinguir:

- Primeira execução válida.
- Repetição da mesma operação concluída.
- Operação com parâmetros diferentes.
- Separação já cancelada por outra operação.
- Tentativa de cancelar documento confirmado.

Para a mesma operação já concluída, retornar o resultado sem repetir o UPDATE de alocações ou inserir auditoria novamente.

Para resultados incertos, permitir consultar a situação persistida pelo ID da operação.

Preferir o próprio documento como registro durável da conclusão, se o contrato e a recuperação forem suficientes.

Caso seja necessária tabela privada de operações, justificar sua criação e utilizar somente uma linha por cancelamento, sem gravar cópias de itens.

## RF-08 — Controle concorrente

Bloquear o documento por chave primária:

```sql
SELECT *
FROM public.picking_documents
WHERE id = p_id
FOR UPDATE;
```

Validar a revisão após adquirir o lock.

Nunca decidir o cancelamento com base exclusivamente em informações previamente carregadas na tela.

Não utilizar um lock global para cancelamentos manuais que não alterem saldos documentais.

## RF-09 — Atualização mínima

A alteração deverá modificar apenas:

- Estado.
- Data/hora.
- Usuário do cancelamento.
- Motivo.
- ID da operação.
- Revisão.

Não reenviar ou modificar `items`.

Não modificar quantidades.

Não atualizar `boxes`.

Não recalcular destinatários.

Não gerar e-mails.

---

# 7. TRIGGERS E FUNÇÕES LEGADAS

## RF-10 — Proteção da transição

O trigger `guard_pdf_document()` deverá reconhecer a transição autorizada:

`draft → cancelled`

Somente quando:

- A operação estiver autorizada.
- O documento ainda não tiver sido confirmado.
- Os itens permanecerem inalterados.
- As caixas permanecerem inalteradas.
- As alocações PDF tiverem sido tratadas corretamente.
- Não existirem dependências físicas bloqueadoras.

A transição deve utilizar caminho leve, sem percorrer todos os itens para normalização.

Não aceitar um simples sinalizador enviado pelo navegador como prova de autorização.

Se utilizar contexto de transação, vinculá-lo a evidência privada da operação e validação do servidor, como já ocorre na otimização de fornecedor em massa.

Preservar todas as demais validações do trigger.

## RF-11 — Proibir retorno a rascunho

O banco deverá impedir:

- `cancelled → draft`
- `cancelled → confirmed`
- `confirmed → cancelled` pelo cancelamento comum.

Não depender apenas da interface para essas proibições.

## RF-12 — Conferência dos caminhos existentes

Verificar e corrigir as funções que podem operar sobre documentos sem exigir `status = 'draft'`, especialmente:

- `finalize_picking()`.
- `preview_recipients()`.
- `create_physical_box()`.
- Funções de edição de separação.
- Funções de registro de itens.
- Funções de fornecedor em massa.
- Funções de início de separação PDF.

Atenção especial à confirmação de romaneio: após criar o estado cancelado, não será suficiente verificar somente `status = 'confirmed'`.

---

# ETAPA 2 — CANCELAMENTO INDIVIDUAL DE PDF

# 8. REGRAS DOCUMENTAIS

## RF-13 — Diferenciar lote e separação

Manter duas operações distintas:

**Cancelar lote PDF**

Função existente:

`cancel_pdf_import()`

Continua obedecendo às regras atuais, com ajustes de compatibilidade quando necessários.

**Cancelar separação individual**

Nova função:

`cancel_picking()`

Permite cancelar um documento do lote sem afetar os demais.

Não utilizar uma chamada à função de cancelamento do lote para cancelar apenas uma separação.

## RF-14 — Preservação do lote

Para uma separação individual cancelada:

- Não excluir o lote.
- Não excluir arquivos.
- Não excluir linhas originais.
- Não alterar o resultado original da importação.
- Não modificar separações irmãs.
- Não modificar alocações de outros documentos.
- Não alterar romaneios confirmados.

O lote poderá continuar com `state = 'confirmed'`, pois representa uma importação efetivamente realizada.

O estado individual das separações deverá ser recuperado a partir dos documentos associados.

## RF-15 — Liberação das alocações

Selecionar exclusivamente alocações com:

`document_id = p_id`

E:

`cancelled_at IS NULL`

Marcar `cancelled_at` somente dessas alocações, dentro da mesma transação do cancelamento da separação.

Não liberar saldos por projeto, estação ou lote inteiro.

Não excluir alocações.

Preservar os identificadores originais das linhas e dos materiais.

## RF-16 — Consistência do saldo

Antes e depois do cancelamento, verificar:

Quantidade original da linha documental.

Quantidade alocada ativa.

Quantidade cancelada.

Saldo disponível.

A soma das quantidades ativas nunca poderá ultrapassar a quantidade original.

O cancelamento deverá preservar o histórico das reservas que existiram anteriormente.

## RF-17 — Conflitos documentais

A função deverá rejeitar o cancelamento caso encontre:

- Alocação vinculada a outro documento.
- Material com origem PDF inconsistente.
- Alocação ativa sem correspondência documental esperada.
- Incompatibilidade entre itens e alocações que comprometa a segurança da liberação.
- Documento confirmado.
- Evidência física incompatível com cancelamento.

Não corrigir silenciosamente inconsistências históricas.

Retornar erro controlado para conferência administrativa.

## RF-18 — Lock documental

Preservar a serialização atualmente necessária para manipular alocações e saldos PDF.

A V3.1 utiliza a chave de bloqueio transacional documental `20261123`.

Na primeira implementação, manter essa proteção no caminho PDF, seguindo uma ordem de aquisição compatível com as funções de importação, salvamento e revisão existentes.

Não adquirir locks em ordem inversa à utilizada em operações concorrentes.

Não remover esse bloqueio simplesmente para melhorar um benchmark.

Otimizar o tempo dentro da transação.

## RF-19 — Reimportação

Após cancelamento documental válido, a quantidade correspondente poderá voltar a ser importável em outro lote autorizado.

A nova importação deverá continuar respeitando:

- Identidade original.
- Unicidade das linhas.
- Quantidade originalmente solicitada.
- Quantidade ainda alocada.
- Controle de duplicidades.
- Justificativas de revisão documental.

Não permitir que o cancelamento crie duas reservas ativas para o mesmo saldo.

## RF-20 — PDF pendente

Permitir cancelar uma separação com `import_state = 'pending'` somente quando o usuário possuir autorização sobre ela.

Essa operação não poderá iniciar a separação nem alterar o proprietário.

A pendência de início será encerrada pelo estado geral `cancelled`.

Preservar o significado histórico do `import_state`, evitando sobrescrever informações desnecessariamente.

## RF-21 — PDF iniciado

Permitir cancelar documento com `import_state = 'active'` e `status = 'draft'`, depois de concluir as validações documentais e físicas.

Não bloquear o cancelamento apenas porque o documento foi iniciado.

Bloquear se estiver confirmado ou fisicamente incompatível.

## RF-22 — Compatibilidade com cancelamento de lote

Revisar `cancel_pdf_import()` para distinguir:

- Lote em revisão.
- Lote confirmado.
- Lote inteiramente pendente.
- Lote com separações iniciadas.
- Lote com separações individualmente canceladas.
- Lote com romaneios confirmados.

Não permitir duplo cancelamento das mesmas alocações.

Se a operação de lote não for elegível, retornar motivo explícito, preservando o comportamento de segurança atual.

Não cancelar automaticamente as demais separações apenas porque uma delas foi cancelada individualmente.

---

# 9. CAIXAS FÍSICAS E MATERIAIS

## RF-23 — Inspeção dos vínculos

Antes do cancelamento, verificar se existe algum volume da separação com `physical_box_id`.

Essa verificação deverá ocorrer no documento bloqueado, sem pesquisar indiscriminadamente todas as caixas do sistema.

Se houver vínculo:

**Bloquear o cancelamento.**

Mensagem sugerida:

"Esta separação possui materiais vinculados a uma caixa física. Regularize ou desvincule o volume pelo procedimento autorizado antes de cancelar."

## RF-24 — Regularização

Utilizar o procedimento existente de desvinculação quando permitido.

Antes de permitir a desvinculação, verificar:

- Caixa aberta.
- Destino compatível.
- Usuário autorizado.
- Ausência de entrega confirmada.
- Preservação dos materiais de outros romaneios.

A regularização não poderá simplesmente alterar o status físico da caixa sem verificar os vínculos restantes.

Se necessário, desenvolver uma pequena correção específica para atualizar o status da caixa após o último desvínculo válido, com bloqueio e auditoria.

Não misturar essa atualização com a RPC principal de cancelamento.

## RF-25 — Caixas compartilhadas

Uma caixa física relacionada a diferentes romaneios não poderá ser liberada pelo cancelamento de apenas um deles.

Preservar:

- Outros vínculos ativos.
- Outros materiais.
- Estado físico válido.
- Histórico.
- Comprovantes.
- Entregas.

## RF-26 — Caixas fechadas

Impedir qualquer cancelamento que altere ou torne inconsistente uma caixa entregue.

Não modificar:

- `physical_box_deliveries`.
- Snapshots de entrega.
- Data de fechamento.
- Responsável pelo fechamento.
- Tentativas de e-mail.
- Destinatários congelados.

## RF-27 — Material físico

Para cancelamento de separações com itens, apresentar confirmação operacional:

"Confirmo que os materiais desta separação não foram entregues à Produção e foram conferidos para retorno ao almoxarifado."

Essa declaração não substitui as verificações do servidor.

Registrar a confirmação e o responsável na auditoria.

O Codex deverá avaliar se existe necessidade de incluir a confirmação física como parâmetro explícito da RPC, garantindo que o servidor não confie em estado visual implícito.

---

# ETAPA 3 — UX, CONSULTAS E DESEMPENHO

# 10. INTERFACE DO OPERADOR

## RF-28 — Botão Cancelar separação

Adicionar botão na tela da separação quando:

- Documento estiver em rascunho.
- Usuário tiver permissão.
- Documento não estiver confirmado ou cancelado.

O botão deverá ficar visualmente separado de ações como Confirmar romaneio.

## RF-29 — Modal de cancelamento

Apresentar:

- Número da separação.
- Projeto.
- Estação.
- Responsável.
- Data de abertura.
- Quantidade de itens.
- Quantidade total de unidades.
- Quantidade de volumes.
- Origem manual, QR ou PDF.
- Motivo do cancelamento.
- Campo de justificativa.
- Confirmação de retorno físico dos materiais, quando aplicável.

Não permitir confirmar sem atender às validações.

## RF-30 — Mensagem final

Após cancelamento confirmado:

"Separação #000150 cancelada com sucesso. O histórico foi preservado."

Para PDF:

"Separação cancelada. As alocações documentais desta separação foram liberadas conforme as validações."

Não afirmar que os materiais físicos retornaram ao almoxarifado sem a confirmação operacional correspondente.

## RF-31 — Falha de comunicação

Se o navegador perder a resposta:

- Preservar o ID da operação.
- Consultar o estado persistido.
- Não enviar outro cancelamento automaticamente.
- Informar se foi concluído ou permanece incerto.
- Permitir reconciliação segura.

Utilizar o padrão de operações duráveis já implementado na V3.1.

## RF-32 — Cliques duplicados

Desabilitar o botão durante a operação.

Não permitir múltiplas submissões simultâneas.

## RF-33 — Separação já cancelada

Ao consultar documento cancelado:

- Exibir status Cancelada.
- Apresentar motivo.
- Apresentar data e responsável.
- Permitir somente consulta e exportação autorizadas.
- Não exibir controles de edição.
- Não permitir novo envio de romaneio.
- Não permitir criação de caixa.
- Não permitir bipagem.
- Não permitir fornecedor em massa.

---

# 11. NOVA SEPARAÇÃO E RASCUNHOS ABANDONADOS

## RF-34 — Detecção de rascunho anterior

Ao clicar em Nova separação, verificar se o usuário possui separação ativa.

Se encontrar, apresentar:

"Você já possui uma separação em andamento."

Opções:

- Continuar separação.
- Cancelar separação anterior.
- Voltar.

Não criar outra separação automaticamente a partir desse diálogo.

## RF-35 — Preservação das regras existentes

Atualmente, a criação manual e o início de PDF possuem regras diferentes de concorrência de rascunhos.

Antes de impor uma restrição única no PostgreSQL, mapear eventuais múltiplos rascunhos legítimos já existentes e verificar se a operação precisa mantê-los.

Nesta V3.2, introduzir primeiro o aviso e o fluxo de retomada/cancelamento.

Não adicionar um índice único proibindo múltiplas separações ativas sem homologação específica dessa mudança de negócio.

Preservar a regra atual que impede iniciar uma separação PDF enquanto o operador possui outra separação ativa incompatível.

## RF-36 — Separações antigas

Permitir indicar visualmente separações abertas há muitos dias.

Não executar cancelamento automático.

Não criar rotina periódica que percorra o banco continuamente.

---

# 12. HISTÓRICO E RELATÓRIOS

## RF-37 — Dashboard

Atualizar `get_picking_dashboard()` para:

- Considerar `draft` em andamento.
- Considerar `confirmed` concluído.
- Não incluir `cancelled` nos rascunhos ativos.
- Não somar itens cancelados nos indicadores operacionais ativos.
- Não reclassificar cancelados como confirmados.

Evitar percorrer os itens JSONB de documentos cancelados para calcular indicadores operacionais.

## RF-38 — Pesquisa de separações

Atualizar:

`search_picking_documents_v3()`

Permitir consultar canceladas de maneira explícita.

Preservar a paginação atual.

Não alterar silenciosamente o significado de "Romaneios", que deverá continuar priorizando documentos confirmados.

Na visão geral, permitir distinguir:

- Em andamento.
- Confirmadas.
- Canceladas.

Quando necessário, adicionar filtro de status.

Não carregar todas as canceladas no dashboard inicial.

## RF-39 — Histórico PDF

A lista de lotes poderá continuar mostrando o estado documental do lote.

Mas os detalhes deverão mostrar o estado atual das separações vinculadas.

Exemplo:

Lote confirmado — oito separações:

- Cinco confirmadas.
- Duas pendentes.
- Uma cancelada.

Não recalcular ou sobrescrever o resultado original persistido do lote.

Utilizar consulta pontual dos documentos relacionados à página atual, sem fazer uma consulta individual para cada linha quando for possível consultar os IDs em conjunto.

## RF-40 — Origem, duplicidade e fornecedores

Revisar obrigatoriamente:

- `smart_private.item_duplicate_review()`
- `public.preview_item_duplicates()`
- `public.lookup_item_metadata()`
- `public.supplier_suggestions()`
- Funções de busca por BMA/BPZ.

Materiais de separações canceladas deverão ser preservados para auditoria, mas não poderão ser tratados como registros operacionais ativos em verificações de duplicidade ou na definição de saldo disponível.

Não ocultar separações canceladas de consultas históricas administrativas quando forem relevantes à rastreabilidade.

Não permitir que fornecedores antigos de cancelamentos contaminem sugestões operacionais caso não existam outros registros válidos que sustentem essas sugestões.

## RF-41 — Caixas físicas

Revisar:

- `get_physical_box()`
- `search_physical_boxes()`
- `create_physical_box()`
- `preview_box_delivery()`
- `close_physical_box()`
- Funções de busca por materiais e romaneios relacionados.

Como o cancelamento exige desvinculação prévia, documentos novos cancelados não deverão manter vínculos físicos ativos.

Mesmo assim, adicionar testes que detectem referências históricas anômalas e impeçam que documentos cancelados sejam considerados materiais para entrega.

Não alterar o conteúdo de comprovantes históricos.

---

# 13. PROTEÇÃO DE PERMISSÕES

## RF-42 — Administrador

Permitir cancelar separação própria ou de outro usuário, quando ainda estiver elegível.

Exigir justificativa.

Registrar o ator real do cancelamento.

Não modificar `owner_id` para assumir a autoria original.

## RF-43 — Operador

Permitir cancelamento de separação própria.

Bloquear terceiros.

## RF-44 — Leitor

Permitir consulta conforme as permissões atuais.

Bloquear cancelamento no frontend e no backend.

## RF-45 — Segurança dos endpoints

Testar:

- Usuário anônimo.
- Usuário inativo.
- Leitor.
- Operador proprietário.
- Operador não proprietário.
- Administrador.

Verificar grants e RLS.

Não conceder acesso direto de escrita a `picking_documents`, `pdf_order_allocations` ou tabelas privadas.

---

# 14. ARQUITETURA DE PERFORMANCE

## RF-46 — Uma transação curta

Cancelamento deverá realizar apenas:

- Autorização.
- Leitura e bloqueio do documento.
- Validação de estado/revisão.
- Verificação de vínculo físico.
- Atualização de alocações PDF, quando aplicável.
- Atualização dos metadados do documento.
- Registro de auditoria.
- Retorno.

Não executar durante a transação:

- Extração PDF.
- Upload.
- Download.
- Geração de romaneio.
- Envio de e-mails.
- Consulta de dashboards.
- Consulta do histórico completo.

## RF-47 — Utilizar índices existentes

Priorizar:

- Chave primária do documento.
- Índice `pdf_allocations_document`.
- Índice de alocações ativas por linha.

Não criar índice novo sem medições demonstrando necessidade.

## RF-48 — Evitar reconstrução JSONB

Não chamar `save_picking_impl()`.

Não revalidar integralmente todos os itens se nenhum item tiver sido alterado.

Não executar normalização completa de `items` apenas para atualizar `status`.

## RF-49 — Preservar locks V3.1

Cancelamentos manuais devem utilizar somente os bloqueios estritamente necessários.

Cancelamentos PDF devem respeitar a serialização documental e a ordem de locks existentes.

Não substituir a trava global documental por outra estratégia sem testes de concorrência robustos.

## RF-50 — Nenhuma consulta pesada permanente

Não adicionar polling contínuo ao frontend.

Não criar gatilho que varra todas as separações a cada gravação.

Não acrescentar consultas pesadas ao login ou ao dashboard.

Preferir atualização pontual após o cancelamento.

---

# 15. TESTES DE REGRESSÃO OBRIGATÓRIOS

## 15.1. Cancelamento manual

Testar:

1. Separação vazia.
2. Separação com um item.
3. Separação com 100 itens.
4. Separação com 500 itens.
5. Separação com 1.000 itens.
6. Separação QR.
7. Motivo ausente.
8. Justificativa inválida.
9. Usuário não autorizado.
10. Cancelamento repetido.

## 15.2. Cancelamento PDF

Testar:

1. PDF pendente.
2. PDF iniciado.
3. Lote com uma separação.
4. Lote com oito separações.
5. Cancelar uma entre oito.
6. Cancelar duas separações diferentes.
7. Lote contendo romaneios confirmados.
8. Lote parcialmente cancelado.
9. Reimportar saldo liberado.
10. Tentar exceder quantidade original.
11. Confirmar que nenhuma outra alocação foi alterada.
12. Repetir cancelamento após perda de resposta.

## 15.3. Concorrência

Testar:

1. Duas abas cancelando a mesma separação.
2. Cancelamento versus confirmação.
3. Cancelamento versus fornecedor em massa.
4. Cancelamento versus alteração de NF.
5. Cancelamento versus leitura QR.
6. Cancelamento PDF versus confirmação de outro lote.
7. Dois cancelamentos PDF simultâneos.
8. Cancelamento versus criação/vínculo de caixa física.
9. Cancelamento versus fechamento de caixa.
10. Repetição da mesma operação com parâmetros diferentes.

Não permitir deadlocks não tratados, perda de dados ou efeitos parciais.

## 15.4. Caixas físicas

Testar:

- Volume interno sem caixa física.
- Caixa física vinculada.
- Caixa compartilhada.
- Caixa `available`.
- Caixa `in_use`.
- Caixa `closed`.
- Entrega confirmada.
- Desvinculação autorizada.
- Preservação de comprovante.
- Preservação de e-mails históricos.

## 15.5. Segurança e integridade

Testar:

- Operador cancelando documento próprio.
- Operador tentando cancelar documento de terceiro.
- Administrador cancelando documento de terceiro.
- Leitor tentando cancelar.
- Usuário inativo.
- Requisição anônima.
- Modificação direta indevida.
- Tentativa de editar documento cancelado.
- Tentativa de confirmar documento cancelado.
- Tentativa de iniciar documento cancelado.
- Tentativa de enviar e-mail de documento cancelado.

## 15.6. Regressão geral V3.1

Executar a suíte completa e preservar:

- Importações PDF.
- 13 PDFs de referência.
- 521 linhas.
- 1.888 peças.
- Oito separações esperadas.
- BMA/BPZ.
- RefFab/BP.
- ORDSAT.
- Saldos.
- Auditoria.
- Fornecedor em massa.
- Nota Fiscal em massa.
- Caixas físicas.
- Romaneios.
- E-mails.
- Destinatários.
- Elétrica.
- SAT.
- Gestão de usuários.
- Pesquisa de gestores.
- Perfil Leitor.
- Histórico.
- Indicadores.

---

# 16. TESTES DE PERFORMANCE

## RF-51 — Linha de base

Antes de modificar as funções, executar benchmarks locais representativos:

| Cenário | Medição |
|---|---|
| Cancelamento manual vazio | Latência da RPC |
| Cancelamento manual com 500 itens | Latência e custo de trigger |
| Cancelamento PDF com 100 alocações | Tempo e integridade |
| Cancelamento PDF com 500 alocações | Tempo, locks e integridade |
| Confirmação PDF de 521 linhas | Comparar com V3.1 |
| Fornecedor em massa de 500 itens | Comparar com V3.1 |
| Dashboard com canceladas | Comparar consultas |
| Pesquisa com canceladas | Comparar latência e payload |

Os benchmarks de cancelamento devem ocorrer somente em ambientes isolados.

## RF-52 — Medições antes/depois

Registrar:

- Duração mediana.
- p95, quando houver amostragem adequada.
- Quantidade de consultas.
- Tempo de lock.
- Atualizações JSONB.
- Tamanho de payload.
- Eventos de auditoria.
- Erros.
- Deadlocks.
- Tempo percebido pela interface.

Executar cenários repetíveis e documentar hardware, versão PostgreSQL e condições.

## RF-53 — Metas iniciais

Objetivos indicativos de latência no banco isolado:

- Cancelamento vazio: p95 inferior a 300 ms.
- Cancelamento manual com 500 itens: p95 inferior a 500 ms.
- Cancelamento PDF com 500 alocações: buscar p95 inferior a 1.000 ms, conforme medição.
- Sem regressão relevante na confirmação PDF.
- Sem regressão relevante no fornecedor em massa.
- Sem aumento injustificado da latência do dashboard.

Não declarar essas metas como SLAs de produção.

## RF-54 — Preservar V3.1

Comparar com `V31_PERFORMANCE.md`.

A otimização recente registrou mediana aproximada de:

- Confirmação PDF de 521 linhas: 373,7 ms.
- Fornecedor PDF em 500 itens: 50,2 ms.

Esses números são referências de benchmark local, não tempos de ponta a ponta.

Se a V3.2 apresentar regressão significativa nos mesmos cenários controlados, investigar e corrigir antes de publicar.

---

# 17. MIGRAÇÕES E IMPLANTAÇÃO

## RF-55 — Migração incremental

Criar nova migração pelo Supabase CLI.

Não editar migrações históricas.

Não executar `DROP ... CASCADE` indiscriminadamente.

Verificar as assinaturas reais das funções antes de alterá-las.

Inspecionar sobrecargas existentes para evitar deixar rotas antigas inseguras.

## RF-56 — Compatibilidade retroativa

Preservar:

- Documentos antigos.
- Romaneios confirmados.
- Lotes antigos.
- Caixas físicas.
- Entregas.
- Numeração.
- Snapshots.
- E-mails.
- Auditorias.
- Operações duráveis de fornecedor.

Não alterar registros históricos durante a migração.

## RF-57 — Backup

Antes da implantação:

1. Registrar schema vigente.
2. Exportar definições das funções afetadas.
3. Preservar ACLs, grants e políticas.
4. Verificar backup.
5. Confirmar possibilidade de restauração.
6. Comparar contagens e hashes dos registros protegidos.

Não assumir que o Supabase Free possui backup automático.

## RF-58 — Homologação

Utilizar dados sintéticos e, quando disponíveis, cópias sanitizadas.

Não criar separações de teste no ambiente oficial para benchmark.

Não enviar e-mails reais de teste.

## RF-59 — Implantação por etapas

Ordem:

**Entrega 1:** Estrutura, RPC manual/QR, auditoria e testes.

**Entrega 2:** Cancelamento individual PDF, saldos e concorrência.

**Entrega 3:** Interface, histórico, indicadores e medições.

Cada entrega deverá ser testada isoladamente.

Não expor ao usuário um botão cuja RPC ainda não tenha sido homologada.

## RF-60 — Rollback

Preparar procedimento de reversão.

Caso seja necessário reverter:

- Não apagar cancelamentos legítimos já registrados.
- Não restaurar alocações canceladas automaticamente.
- Não reabrir documentos cancelados.
- Preservar operações e auditorias existentes.
- Manter compatibilidade entre frontend e backend.

Se a versão anterior não reconhecer `cancelled`, impedir sua publicação sem uma camada de compatibilidade validada.

---

# 18. CRITÉRIOS DE ACEITE POR ETAPA

## Etapa 1 — Manual e QR

Concluir somente quando:

- Cancelamento individual funcionar.
- Permissões forem respeitadas.
- Auditoria for registrada.
- Itens forem preservados.
- Romaneios confirmados permanecerem protegidos.
- Operações repetidas forem idempotentes.
- Não houver reconstrução desnecessária dos itens.
- Testes de concorrência forem aprovados.

## Etapa 2 — PDF

Concluir somente quando:

- Separações PDF pendentes puderem ser canceladas individualmente.
- Separações PDF iniciadas puderem ser canceladas quando elegíveis.
- Alocações forem liberadas corretamente.
- Outras separações do lote permanecerem intactas.
- Saldos forem consistentes.
- Reimportação funcionar sem duplicidade.
- Caixas físicas bloquearem cancelamentos inseguros.
- Testes de concorrência e regressão forem aprovados.

## Etapa 3 — UX e performance

Concluir somente quando:

- Botão e confirmação estiverem disponíveis.
- Estados Cancelada / Em andamento / Confirmada estiverem corretos.
- Histórico permitir consultar cancelamentos.
- Dashboard não contar canceladas como ativas.
- Não existir carregamento indefinido.
- A interface recuperar operações incertas.
- Os benchmarks antes/depois estiverem documentados.
- A V3.1 não apresentar regressão relevante.

---

# 19. ENTREGÁVEIS

O Codex deverá entregar:

1. Mapeamento das funções e dependências atuais.
2. Lista de regras de negócio afetadas.
3. Diagnóstico de riscos.
4. Arquivos alterados.
5. Migrações SQL.
6. Contrato completo da RPC.
7. Alterações nos triggers.
8. Tratamento de alocações PDF.
9. Tratamento de vínculos físicos.
10. Atualizações de permissões.
11. Atualizações de frontend.
12. Ajustes nas consultas e indicadores.
13. Testes automatizados.
14. Testes de concorrência.
15. Testes de integridade.
16. Regressão dos 13 PDFs.
17. Comparativo de performance.
18. Evidência de preservação dos dados oficiais.
19. Plano de implantação.
20. Plano de rollback.
21. Relatório de pendências.

---

# 20. RESTRIÇÕES ABSOLUTAS

**NÃO EXCLUIR SEPARAÇÕES.**

**NÃO RENÚMERAR ROMANEIOS.**

**NÃO ALTERAR DOCUMENTOS CONFIRMADOS.**

**NÃO CANCELAR AUTOMATICAMENTE POR INATIVIDADE.**

**NÃO CANCELAR O LOTE INTEIRO AO CANCELAR UMA SEPARAÇÃO.**

**NÃO LIBERAR QUANTIDADES DE OUTROS DOCUMENTOS.**

**NÃO REABRIR CAIXAS FÍSICAS ENTREGUES.**

**NÃO ALTERAR COMPROVANTES HISTÓRICOS.**

**NÃO APAGAR ITENS JSONB.**

**NÃO CONTORNAR AS TRAVAS DOCUMENTAIS.**

**NÃO DESABILITAR RLS.**

**NÃO AMPLIAR PERMISSÕES DO LEITOR.**

**NÃO PERMITIR CONFIRMAR SEPARAÇÃO CANCELADA.**

**NÃO PERMITIR DUPLICIDADE POR REENVIO DA OPERAÇÃO.**

**NÃO REINTRODUZIR A LENTIDÃO CORRIGIDA NA V3.1.**

**NÃO PUBLICAR SEM TESTES.**

---

# 21. INSTRUÇÃO FINAL AO CODEX

Implementar a versão **MONDRAGON SMART V3.2 — Cancelamento Seguro de Separações Abandonadas**, preservando integralmente as regras de negócio, a rastreabilidade documental e o desempenho da V3.1.

Antes de qualquer alteração, atualizar a branch, inspecionar as funções efetivamente vigentes e confirmar o inventário de dependências.

Executar o trabalho em três etapas:

**1. Cancelamento manual e QR Code:** criar estado terminal, RPC segura e idempotente, controles de permissão, auditoria e testes.

**2. Cancelamento individual PDF:** permitir cancelar separações pendentes ou iniciadas sem afetar as demais separações do lote, tratando somente suas alocações e preservando saldos, arquivos, linhas documentais e concorrência.

**3. Interface, consultas e performance:** disponibilizar fluxo de cancelamento, histórico, filtros, recuperação de falhas, atualização eficiente dos indicadores e benchmarks antes/depois.

Adotar regra conservadora para caixas físicas: impedir cancelamento enquanto existir vínculo físico efetivo, exigindo regularização autorizada antes da operação.

Não modificar romaneios confirmados nem entregas realizadas.

Não utilizar exclusão física nem regravação completa dos itens.

Executar regressão completa, incluindo os 13 PDFs de referência e os benchmarks V3.1.

Entregar evidências quantitativas de desempenho e integridade.

**Resultado esperado: um sistema que permita ao almoxarife abandonar corretamente uma separação, sem deixar pendências, sem perder rastreabilidade e sem comprometer o desempenho operacional da Mondragon.**
