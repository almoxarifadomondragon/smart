# MONDRAGON — ALMOXARIFADO SMART
## ESPECIFICAÇÃO TÉCNICA DE IMPLEMENTAÇÃO
### V3.3 — Gestão Segura de Caixas Físicas e Poka-Yoke Operacional

**Repositório:** https://github.com/almoxarifadomondragon/smart

**Data:** 07/12/2026

**Arquitetura:** JavaScript / GitHub Pages / Supabase PostgreSQL / Edge Functions

**Versão-base:** última versão oficial publicada, a ser verificada antes da implementação.

**Prioridade:** Alta

**Diretriz:** Evoluir a gestão das caixas físicas, preservando integralmente a segurança, rastreabilidade, integridade documental, regras de negócio e desempenho das versões anteriores.

---

# 1. CONTEXTUALIZAÇÃO

Durante a utilização oficial do sistema, foram identificadas situações operacionais que demandam novos mecanismos preventivos e corretivos.

## 1.1. Romaneio confirmado sem vínculo físico

O almoxarife realizou a separação, registrou os materiais e confirmou o romaneio, mas esqueceu de vincular o volume à caixa física correspondente.

Como o sistema protege romaneios confirmados contra alterações, não existe um fluxo operacional convencional para corrigir essa ocorrência.

Caso real:

- Separação: 000095.
- Projeto: 26011.
- Estação: 31300.
- Responsável: Amarildo.
- Confirmação: 07/12/2026, às 11:47.
- Quantidade: 1 unidade.
- Status: Confirmado.
- Volume interno sem vínculo físico.

Foram identificadas duas caixas potencialmente compatíveis:

- CX-000013 — BP26011-31300.
- CX-000014 — BP26011-31300.

A caixa CX-000012, inicialmente indicada como destino, pertence à estação 31400, sendo incompatível com a separação 000095.

A regularização não poderá ser realizada nessa caixa.

## 1.2. Caixas físicas criadas e não utilizadas

Foram identificadas caixas físicas cadastradas sem materiais associados.

Exemplos:

- CX-000014.
- CX-000013.
- CX-000010.
- CX-000009.
- CX-000008.

As caixas CX-000013 e CX-000014 possuem o mesmo projeto, estação e identificação operacional, tendo sido criadas com três minutos de diferença.

O sistema deverá permitir cancelar caixas comprovadamente vazias, sem exclusão física dos registros.

## 1.3. Prevenção de recorrências

Além de permitir a regularização administrativa, implementar mecanismos Poka-Yoke para evitar:

- Confirmação inadvertida de romaneios sem vínculo físico.
- Criação desnecessária de caixas.
- Criação duplicada de caixas por cliques repetidos.
- Falhas entre o cadastro e a vinculação.
- Vínculos incompatíveis.
- Utilização de caixas canceladas.

---

# 2. REGRA DE NEGÓCIO FUNDAMENTAL E INVIOLÁVEL

## RN-001 — Exclusividade de projeto e estação

Cada caixa física deverá pertencer exclusivamente a uma combinação de:

- Projeto.
- Estação.

Todos os materiais, volumes e romaneios vinculados à caixa física deverão possuir exatamente a mesma combinação de projeto e estação, conforme as regras vigentes de normalização dos códigos.

É expressamente proibido:

- Misturar materiais de projetos diferentes.
- Misturar materiais de estações diferentes.
- Vincular romaneios incompatíveis.
- Transferir volumes para caixas incompatíveis.
- Alterar o destino de uma caixa utilizada para contornar a validação.
- Permitir exceções administrativas a essa regra.

A regra é válida para:

- Administradores.
- Operadores.
- Separações manuais.
- Separações por QR Code.
- Separações importadas por PDF.
- Materiais BMA.
- Materiais BPZ.
- ORDSAT.
- Regularizações administrativas.
- Cadastro e vinculação simultâneos.
- Transferências físicas.
- Fechamento de caixas.
- Operações concorrentes.

## RN-002 — Compartilhamento permitido

Uma caixa física poderá receber materiais provenientes de diferentes:

- Romaneios.
- Separações.
- Datas.
- Almoxarifes.
- Pedidos de compra.
- Fornecedores.
- Notas fiscais.
- Origens QR ou PDF.

Desde que todos pertençam ao mesmo projeto e estação.

## RN-003 — Validação obrigatória no servidor

Não confiar exclusivamente nas validações do frontend.

O PostgreSQL deverá impedir a persistência de vínculos incompatíveis, inclusive quando uma RPC for chamada diretamente.

Validar o destino do documento, da caixa e dos itens do volume.

Se forem encontradas inconsistências históricas, bloquear a operação e apresentar mensagem de regularização controlada.

Não corrigir automaticamente projetos ou estações.

## RN-004 — Imutabilidade do destino utilizado

Não permitir alterar projeto ou estação de uma caixa física utilizada como forma de contornar as regras de compatibilidade.

Caso uma caixa vazia tenha sido cadastrada com destino incorreto, utilizar o fluxo de cancelamento e novo cadastro autorizado.

---

# 3. DIAGNÓSTICO OBRIGATÓRIO DA ARQUITETURA

Antes de desenvolver:

1. Atualizar a branch de trabalho.
2. Identificar a versão oficial publicada.
3. Verificar o estado da implantação da V3.2.
4. Inventariar as migrations vigentes.
5. Inspecionar as definições reais das funções SQL.
6. Mapear triggers, constraints, grants e políticas RLS.
7. Mapear todas as Edge Functions relacionadas.
8. Mapear todas as consultas que utilizam vínculos físicos.
9. Identificar dependências dos comprovantes e e-mails.
10. Verificar os mecanismos de concorrência e idempotência existentes.
11. Identificar todos os caminhos de alteração do JSONB de volumes.
12. Registrar a linha de base de performance.

Estruturas conhecidas, sujeitas à confirmação no código vigente:

- public.picking_documents.
- smart_private.physical_boxes.
- smart_private.physical_box_deliveries.
- smart_private.physical_box_delivery_email_attempts.
- smart_private.audit_log.
- smart_private.pdf_order_allocations.

O vínculo entre o volume interno e a caixa física é representado pelo campo physical_box_id no JSONB boxes.

Os itens permanecem associados ao identificador do volume interno.

Não presumir que a relação entre uma caixa física e uma separação seja de um para um.

Uma caixa física pode consolidar materiais de vários romaneios compatíveis.

---

# 4. ESCOPO CONSOLIDADO

A V3.3 deverá contemplar:

1. Cancelamento seguro de caixas físicas vazias.
2. Regularização administrativa de vínculo após confirmação do romaneio.
3. Transferência controlada entre caixas físicas abertas e compatíveis.
4. Histórico de regularizações.
5. Comprovante complementar de regularização.
6. Poka-Yoke na confirmação de romaneios.
7. Prevenção de cadastros semelhantes ou duplicados.
8. Cadastro e vinculação em uma operação transacional.
9. Filtros e consultas de caixas canceladas.
10. Proteção das regras de projeto e estação.
11. Auditoria.
12. Segurança e permissões.
13. Concorrência e idempotência.
14. Testes de regressão.
15. Preservação de performance.

---

# ETAPA 1 — CANCELAMENTO SEGURO DE CAIXAS FÍSICAS

# 5. CICLO DE VIDA

Preservar os estados existentes e adicionar o estado terminal cancelled.

Estados esperados, a confirmar no catálogo vigente:

- available: Disponível.
- in_use: Em utilização.
- closed: Fechada.
- cancelled: Cancelada.

O cancelamento deverá ser lógico.

Não excluir registros.

Não reutilizar a numeração das caixas canceladas.

Não permitir reativação convencional.

Não cancelar automaticamente por tempo de inatividade.

## 5.1. Elegibilidade

Permitir cancelamento somente quando:

- Caixa estiver em estado elegível.
- Não possuir materiais associados.
- Não possuir vínculos efetivos com volumes.
- Não possuir vínculos com rascunhos vazios.
- Não possuir comprovantes de entrega.
- Não possuir fechamento registrado.
- Não possuir dependências históricas incompatíveis.
- Não estiver envolvida em operação concorrente incompatível.
- Usuário possuir autorização.
- Conferência física estiver explicitamente confirmada.

A exibição de zero unidades na interface não constitui prova suficiente de elegibilidade.

Na primeira implantação, adotar abordagem conservadora para caixas que já possuíram materiais ou vínculos históricos.

Esses casos deverão ser bloqueados até que exista regra de negócio específica homologada.

## 5.2. Permissões

Administrador:

- Cancelar caixas elegíveis próprias ou de terceiros.
- Consultar histórico.
- Não ignorar bloqueios de integridade.

Operador:

- Cancelar caixas elegíveis criadas por ele mesmo.
- Consultar caixas canceladas conforme permissões existentes.
- Não cancelar caixas de terceiros.

Leitor:

- Somente consulta e exportação autorizadas.
- Não cancelar.

Caso o banco não possua informação confiável sobre o criador das caixas antigas, restringir o cancelamento dessas caixas ao Administrador.

---

# 6. ALTERAÇÕES SQL — CANCELAMENTO

Adicionar metadados compatíveis com a estrutura vigente.

Campos sugeridos:

- cancelled_at: timestamptz.
- cancelled_by: uuid.
- cancellation_reason: text.
- cancellation_notes: text.
- cancellation_operation_id: uuid.
- physical_confirmation: boolean, ou registro equivalente de auditoria.

Revisar a constraint de status.

Criar constraints de consistência para os metadados de cancelamento.

Não alterar registros históricos indiscriminadamente.

## 6.1. Nova RPC

Contrato conceitual:

```sql
public.cancel_physical_box(
    p_id uuid,
    p_reason text,
    p_notes text,
    p_physical_confirmation boolean,
    p_operation_id uuid
)
RETURNS jsonb
```

A assinatura definitiva deverá respeitar os padrões existentes.

Executar atomicamente:

1. Validar autenticação.
2. Validar usuário ativo.
3. Validar perfil.
4. Validar autoria, quando aplicável.
5. Bloquear a caixa para atualização.
6. Conferir estado atual.
7. Verificar vínculos originais e vigentes.
8. Verificar materiais.
9. Verificar dependências históricas.
10. Verificar comprovantes.
11. Validar confirmação física.
12. Atualizar estado.
13. Registrar auditoria.
14. Retornar resultado persistido.

Utilizar o mesmo protocolo de bloqueios das operações concorrentes de vinculação, fechamento e regularização.

Um lock isolado na caixa não será suficiente se os demais caminhos de vinculação não respeitarem esse lock.

## 6.2. Idempotência

O identificador da operação deverá impedir:

- Cancelamentos duplicados.
- Eventos de auditoria duplicados.
- Efeitos parciais.
- Reutilização de identificadores com parâmetros incompatíveis.

Permitir recuperação segura após perda de resposta.

## 6.3. Auditoria

Evento sugerido:

physical_box.cancel

Registrar:

- UUID da caixa.
- Código CX.
- Nome operacional.
- Projeto.
- Estação.
- Estado anterior.
- Estado posterior.
- Criador original.
- Usuário responsável pelo cancelamento.
- Motivo.
- Observações.
- Confirmação física.
- Data/hora.
- Identificador da operação.

---

# 7. INTERFACE — CANCELAMENTO

Na consulta da caixa física, apresentar ação:

**Cancelar caixa física**

Somente para usuários autorizados e caixas aparentemente elegíveis.

O servidor realizará a validação definitiva.

Modal contendo:

- Código da caixa.
- Nome.
- Projeto.
- Estação.
- Data de criação.
- Criador.
- Quantidade de romaneios.
- Quantidade de registros.
- Quantidade de unidades.
- Motivo do cancelamento.
- Observações.
- Confirmação física.

Motivos sugeridos:

- Cadastro em duplicidade.
- Caixa criada por engano.
- Projeto ou estação incorretos.
- Caixa não será utilizada.
- Outro motivo.

Exigir justificativa complementar quando selecionado Outro motivo.

Apresentar declaração:

"Confirmo que esta caixa não possui materiais físicos associados e não será utilizada com esta identificação."

Após sucesso:

"Caixa física cancelada com sucesso. Seu histórico foi preservado."

Bloquear cliques repetidos.

Não manter carregamento indefinido.

Não cancelar outras caixas automaticamente.

Orientar o usuário a retirar ou inutilizar a etiqueta física anteriormente emitida para a identificação cancelada.

---

# ETAPA 2 — REGULARIZAÇÃO ADMINISTRATIVA DE VÍNCULOS

# 8. OBJETIVO

Permitir corrigir a associação física de volumes pertencentes a romaneios confirmados, sem modificar o documento original.

A funcionalidade deverá atender:

- Volume confirmado sem caixa física.
- Volume confirmado vinculado à caixa física errada.
- Transferência entre caixas abertas e compatíveis.

Não permitir alteração convencional de romaneios confirmados.

Não retornar romaneios confirmados ao estado draft.

Não modificar os materiais registrados.

Não alterar quantidades.

Não alterar projeto ou estação.

Não alterar autoria.

Não alterar data de confirmação.

Não alterar alocações PDF.

Não alterar snapshots originais.

## 8.1. Permissões

Somente Administradores poderão realizar regularizações após confirmação do romaneio.

Operadores poderão consultar a situação e solicitar a regularização por meio do processo interno da empresa.

Leitores permanecerão exclusivamente com acesso de consulta.

---

# 9. ARQUITETURA DA REGULARIZAÇÃO

Adotar preferencialmente um registro complementar de regularização, preservando integralmente o romaneio original.

Distinguir:

- Vínculo físico original.
- Vínculo físico vigente.
- Histórico de regularizações.

Não sobrescrever silenciosamente o JSONB original de documentos confirmados.

## 9.1. Estrutura sugerida

Tabela:

smart_private.physical_box_link_adjustments

Campos conceituais:

- id.
- document_id.
- volume_id.
- previous_physical_box_id.
- new_physical_box_id.
- reason.
- notes.
- created_by.
- created_at.
- operation_id.
- physical_confirmation.
- link_revision.

Preservar histórico das regularizações.

Avaliar estrutura eficiente para consulta do vínculo vigente, evitando reconstruir todo o histórico a cada pesquisa.

Poderá ser utilizada tabela complementar de vínculos vigentes ou resolução indexada do último ajuste válido, conforme benchmark.

A escolha deverá ser documentada pelo Codex.

Garantir que um volume possua somente um vínculo físico vigente.

Não criar duas associações efetivas simultâneas para o mesmo volume.

---

# 10. REGRAS DE REGULARIZAÇÃO

| Cenário | Resultado |
|---|---|
| Romaneio confirmado sem vínculo | Permitir se elegível |
| Origem e destino compatíveis | Permitir |
| Caixa de destino disponível | Permitir |
| Caixa de destino em utilização | Permitir se compatível |
| Caixa de destino fechada | Bloquear |
| Caixa de destino cancelada | Bloquear |
| Caixa de origem fechada | Bloquear |
| Caixa com entrega registrada | Bloquear alteração incompatível |
| Projeto diferente | Bloquear |
| Estação diferente | Bloquear |
| Romaneio cancelado | Bloquear |
| Romaneio de origem PDF | Permitir sem alterar alocações |
| Usuário Operador | Bloquear |
| Usuário Leitor | Bloquear |
| Justificativa ausente | Bloquear |
| Conferência física ausente | Bloquear |
| Mesmo vínculo já existente | Retorno idempotente ou operação sem efeito |
| Operação concorrente incompatível | Rejeitar por conflito |

## 10.1. Transferência de volume

A transferência deverá ocorrer sobre o volume interno completo.

Não permitir transferências parciais de itens de um volume confirmado nesta versão.

Caso seja necessário futuramente movimentar apenas parte dos materiais, desenvolver especificação própria.

Não mover materiais de outros volumes ou romaneios vinculados à mesma caixa.

Ao transferir o último volume de uma caixa aberta, recalcular seu estado conforme as regras vigentes e os vínculos remanescentes.

Não cancelar automaticamente a caixa de origem.

---

# 11. FUNÇÕES RPC — REGULARIZAÇÃO

Funções sugeridas:

- preview_physical_box_adjustment.
- adjust_confirmed_physical_box_link.
- get_physical_box_adjustment_history.
- get_physical_box_adjustment_operation.

Contrato conceitual da operação principal:

```sql
public.adjust_confirmed_physical_box_link(
    p_document_id uuid,
    p_volume_id uuid,
    p_target_box_id uuid,
    p_expected_fingerprint text,
    p_reason text,
    p_physical_confirmation boolean,
    p_operation_id uuid
)
RETURNS jsonb
```

A prévia deverá permitir visualizar:

- Romaneio.
- Volume.
- Projeto.
- Estação.
- Quantidade de itens.
- Quantidade de unidades.
- Vínculo original.
- Vínculo vigente.
- Caixa de destino.
- Estado da caixa.
- Compatibilidade.
- Bloqueios existentes.

A confirmação deverá revalidar integralmente os dados dentro da transação.

Não confiar na prévia obtida anteriormente pelo navegador.

## 11.1. Controle concorrente

Garantir bloqueios compatíveis entre:

- Documento.
- Volume ou vínculo vigente.
- Caixa de origem.
- Caixa de destino.
- Fechamento de caixa.
- Cancelamento de caixa.
- Cancelamento de separação.
- Vinculação de rascunhos.

Documentar a ordem de aquisição de locks.

Quando houver duas caixas envolvidas, utilizar ordem determinística, compatível com os demais caminhos do sistema.

Evitar deadlocks.

Não utilizar bloqueio global para operações que não necessitem dele.

## 11.2. Atomicidade

Registrar o ajuste, atualizar os vínculos vigentes, recalcular os estados físicos necessários e registrar auditoria em uma única transação.

Não permitir:

- Ajuste sem auditoria.
- Auditoria de ajuste não efetivado.
- Material simultaneamente em duas caixas.
- Material removido da origem sem inclusão no destino.
- Ajustes parciais após erro.

---

# 12. IMPACTO NAS FUNÇÕES EXISTENTES

Mapear e revisar obrigatoriamente:

- list_physical_boxes().
- search_physical_boxes().
- get_physical_box().
- create_physical_box().
- save_picking_versioned().
- finalize_picking().
- preview_box_delivery().
- close_physical_box().
- get_picking_dashboard().
- search_picking_documents_v3().
- cancel_picking().
- guard_pdf_document().
- Funções de desvinculação.
- Funções de pesquisa de materiais.
- Funções de etiquetas.
- Funções de exportação de romaneios.
- Edge Functions de e-mail.
- Funções de auditoria.

Inspecionar também sobrecargas e funções auxiliares.

Todas as consultas operacionais deverão considerar o vínculo físico vigente.

Os documentos e comprovantes históricos deverão preservar o conteúdo congelado na data de sua emissão.

Não permitir dupla contabilização decorrente do vínculo original e do vínculo regularizado.

Não alterar o cálculo de saldo documental PDF por causa de uma transferência física.

---

# 13. COMPROVANTE DE REGULARIZAÇÃO

Gerar documento complementar contendo:

- Identificador único.
- Número do romaneio original.
- Projeto.
- Estação.
- Volume.
- Materiais associados.
- Quantidades.
- Caixa anterior.
- Caixa de destino.
- Motivo.
- Administrador responsável.
- Data/hora.
- Confirmação física.

Incluir declaração:

"Este comprovante complementa o romaneio original e registra exclusivamente a regularização do vínculo físico, sem alteração dos materiais, quantidades ou destino documental."

Permitir:

- Consulta.
- Impressão.
- Download em PDF.
- Envio opcional por e-mail, mediante confirmação.

Não reenviar automaticamente o romaneio original como se tivesse sido modificado.

Preservar os destinatários e snapshots originais.

Caso seja implementado envio do comprovante, utilizar mecanismo idempotente, com histórico de tentativas e reconciliação de resultados incertos.

---

# ETAPA 3 — POKA-YOKE E MELHORIAS OPERACIONAIS

# 14. CONFERÊNCIA ANTES DE CONFIRMAR ROMANEIO

Quando existirem volumes com materiais sem vínculo físico, apresentar alerta destacado:

"Atenção: existem materiais nesta separação que não estão vinculados a uma caixa física permanente."

Apresentar:

- Quantidade de volumes não vinculados.
- Quantidade de registros.
- Quantidade de unidades.
- Identificação dos volumes.

Disponibilizar duas possibilidades:

1. Vincular a uma caixa física.
2. Confirmar deliberadamente sem vínculo físico.

Não tornar obrigatório o vínculo em todos os romaneios, preservando operações legítimas sem caixa física permanente.

Caso o usuário opte por continuar sem vínculo, exigir declaração explícita:

"Confirmo que conferi os volumes e que esta separação será realizada sem vínculo com caixa física permanente."

A confirmação deverá estar vinculada à versão atual do documento.

Qualquer alteração nos volumes deverá invalidar a aprovação anterior.

Validar a declaração também no servidor.

Não permitir que versões antigas do frontend contornem a nova validação após sua ativação.

## 14.1. Caixa física incompatível

Nunca apresentar caixas de projeto ou estação incompatíveis como opções selecionáveis.

Se uma caixa incompatível for informada por QR Code, chamada direta ou operação concorrente, rejeitar no servidor.

Mensagem sugerida:

"Esta caixa física pertence a outro projeto ou estação. Não é possível realizar o vínculo."

---

# 15. PREVENÇÃO DE CADASTROS DUPLICADOS

Antes de cadastrar uma caixa física, consultar registros ativos com:

- Mesmo projeto.
- Mesma estação.
- Nome normalizado equivalente.

Apresentar alerta quando forem encontradas caixas semelhantes.

Exibir:

- Código CX.
- Nome.
- Estado.
- Quantidade de materiais.
- Data de criação.
- Criador, quando disponível.

Oferecer:

- Utilizar caixa existente.
- Cadastrar outra caixa mediante confirmação.

Não impor unicidade absoluta do nome sem homologação, pois caixas físicas distintas podem possuir a mesma identificação operacional.

Diferenciar:

- Duplicidade por clique repetido ou reenvio.
- Cadastro deliberado de outra caixa com identificação semelhante.

Reenvios da mesma intenção de cadastro deverão ser idempotentes.

A criação deliberada de outra caixa poderá exigir justificativa.

Realizar verificação de registros semelhantes também no servidor, considerando criações concorrentes.

Não incluir caixas canceladas como alternativas de utilização.

---

# 16. CADASTRAR E VINCULAR EM UMA ÚNICA OPERAÇÃO

Adicionar ação:

**Cadastrar e vincular caixa física**

Essa operação deverá:

1. Validar o usuário.
2. Validar o rascunho.
3. Validar a revisão.
4. Validar o volume.
5. Validar projeto e estação.
6. Verificar possíveis cadastros semelhantes.
7. Cadastrar a caixa.
8. Vincular o volume.
9. Atualizar o estado físico.
10. Registrar auditoria.
11. Retornar o resultado completo.

Executar em uma única transação.

Se qualquer etapa falhar, a criação e o vínculo deverão ser revertidos conjuntamente.

Não consumir uma segunda numeração CX por simples repetição da mesma operação.

Não exigir que a caixa receba materiais imediatamente.

Preservar a possibilidade de cadastrar antecipadamente uma caixa vazia, mediante ação claramente identificada.

O fluxo transacional não poderá substituir indevidamente os mecanismos atuais de controle de revisão e integridade PDF.

---

# 17. MELHORIAS NA INTERFACE

Manter a identidade visual Mondragon.

Priorizar interface moderna, clara, rápida e responsiva.

## 17.1. Consulta de caixas físicas

Filtros:

- Todas.
- Ativas.
- Disponíveis.
- Em utilização.
- Fechadas.
- Canceladas.
- Sem materiais.
- Projeto.
- Estação.
- Código CX.
- Identificação.
- Período de criação.

Por padrão, excluir caixas canceladas das listas operacionais.

Preservar o acesso ao histórico de caixas fechadas.

Manter a paginação existente.

## 17.2. Caixa cancelada

Exibir:

- Status Cancelada.
- Motivo.
- Responsável.
- Data/hora.
- Histórico.

Não permitir:

- Vinculação.
- Fechamento.
- Regularização para essa caixa.
- Emissão de nova etiqueta operacional válida.

Se um QR Code antigo for lido, apresentar claramente que a identificação foi cancelada.

## 17.3. Consulta de romaneio confirmado

Apresentar:

- Vínculo físico original.
- Vínculo físico vigente.
- Indicador de regularização.
- Histórico sob demanda.
- Comprovante complementar.

Para Administradores, disponibilizar ação:

**Regularizar vínculo físico**

Não exibir controles de edição convencional do romaneio.

## 17.4. Mensagens e recuperação

Apresentar mensagens amigáveis em português.

Preservar informações técnicas para diagnóstico.

Não permitir carregamento infinito.

Desabilitar botões durante operações.

Recuperar operações com resultado incerto utilizando o identificador persistente da operação.

---

# 18. SEGURANÇA

Preservar integralmente as políticas e permissões existentes.

Validar:

- Usuário autenticado.
- Usuário ativo.
- Perfil autorizado.
- Autoria, quando necessária.
- Compatibilidade de destino.
- Estado dos documentos.
- Estado das caixas.
- Revisão ou fingerprint.
- Integridade das operações.

Não utilizar service_role no frontend.

Não desabilitar RLS.

Não conceder acesso direto de escrita às tabelas privadas.

Não conceder EXECUTE indiscriminadamente.

Revogar acesso de PUBLIC e anon às funções protegidas.

Caso seja necessária função privilegiada, manter autorização explícita no servidor, search_path seguro e escopo mínimo.

Preferir funções privilegiadas internas em schema não exposto, conforme a arquitetura vigente.

Preservar o compartilhamento da sessão autenticada entre todos os módulos JavaScript.

Incluir teste de regressão para evitar reincidência do erro permission denied for function preview_recipients ocorrido na V3.1.

---

# 19. PERFORMANCE

A V3.3 não deverá comprometer os ganhos obtidos nas versões anteriores.

Diretrizes:

- Não adicionar polling contínuo.
- Não criar rotinas periódicas de varredura.
- Não carregar todo o histórico no dashboard.
- Não realizar consultas individuais para cada registro.
- Não reconstruir o JSONB dos itens confirmados.
- Não recalcular destinatários desnecessariamente.
- Não enviar e-mails dentro de transações de banco.
- Não realizar downloads ou geração de PDF dentro dos locks.
- Não executar consultas globais quando houver acesso indexado.
- Não adicionar dependências JavaScript pesadas sem necessidade.
- Não introduzir bloqueios globais desnecessários.

Avaliar índices para:

- Caixa física.
- Documento.
- Volume.
- Vínculo vigente.
- Histórico de regularizações.
- Identificador de operação.
- Projeto e estação.
- Estado da caixa.

Justificar novos índices mediante planos de execução.

## 19.1. Linha de base

Medir antes da implementação:

- Pesquisa de caixas.
- Consulta de caixa física.
- Vinculação.
- Cadastro de caixa.
- Confirmação de romaneio.
- Fechamento de caixa.
- Dashboard.
- Pesquisa de romaneios.
- Importação PDF.
- Fornecedor em massa.
- Nota fiscal em massa.

## 19.2. Metas indicativas

Em ambiente isolado e condições comparáveis:

- Cancelamento de caixa vazia: buscar p95 inferior a 300 ms.
- Regularização de vínculo simples: buscar p95 inferior a 500 ms.
- Cadastro e vinculação transacional: buscar p95 inferior a 500 ms.
- Consultas existentes: evitar regressão superior a 10% sem justificativa e aprovação.
- Zero deadlocks não tratados.
- Zero efeitos parciais.
- Zero duplicidades decorrentes de reenvio.

Essas metas não representam SLA de produção.

Registrar hardware, volume de dados, número de amostras, mediana, p95, payload, tempo de lock e plano de execução.

Comparar cenários equivalentes.

---

# 20. TESTES OBRIGATÓRIOS

## 20.1. Regra principal de projeto e estação

Executar testes para:

1. Mesmo projeto e mesma estação.
2. Mesmo projeto e estação diferente.
3. Projeto diferente e mesma estação.
4. Projeto diferente e estação diferente.
5. Mesmo código BMA em destinos distintos.
6. Mesmo código BPZ em destinos distintos.
7. ORDSAT com estação 0.
8. Estações com representação textual normalizada.
9. Documento com itens inconsistentes.
10. Administrador tentando contornar incompatibilidade.
11. Operador tentando contornar incompatibilidade.
12. Chamada direta de RPC.
13. Alteração maliciosa de parâmetros.
14. Vinculação concorrente.
15. Regularização concorrente.
16. Fechamento com vínculo incompatível.
17. Cadastro e vínculo simultâneos incompatíveis.
18. Transferência entre caixas de estações diferentes.

Critério obrigatório:

Nenhum material incompatível poderá ser persistido, contabilizado ou incluído em comprovante de entrega.

## 20.2. Cancelamento de caixas

Testar:

- Caixa disponível e sem vínculos.
- Caixa cadastrada em duplicidade.
- Caixa de projeto incorreto.
- Caixa vinculada a rascunho vazio.
- Caixa com materiais.
- Caixa com romaneios confirmados.
- Caixa compartilhada.
- Caixa com histórico de utilização.
- Caixa fechada.
- Caixa com comprovante.
- Caixa já cancelada.
- Repetição da operação.
- Perda de resposta.
- Leitura de QR antigo.
- Tentativa de utilização após cancelamento.

## 20.3. Regularização de vínculos

Testar:

- Romaneio confirmado sem vínculo.
- Destino disponível.
- Destino em utilização.
- Destino fechado.
- Destino cancelado.
- Origem fechada.
- Origem compartilhada.
- Transferência do último volume.
- Romaneio com vários volumes.
- Romaneio PDF.
- Romaneio QR.
- Romaneio manual.
- BMA e BPZ.
- ORDSAT.
- Repetição da regularização.
- Regularizações sucessivas.
- Perda de resposta.
- Preservação de materiais.
- Preservação de quantidades.
- Preservação das alocações.
- Preservação dos documentos originais.
- Preservação dos comprovantes históricos.

## 20.4. Concorrência

Testar:

1. Cancelamento de caixa versus vinculação.
2. Cancelamento versus cadastro e vínculo.
3. Cancelamento versus regularização.
4. Cancelamento versus fechamento.
5. Regularização versus fechamento da origem.
6. Regularização versus fechamento do destino.
7. Duas regularizações para o mesmo volume.
8. Regularizações cruzadas entre duas caixas.
9. Dois usuários cadastrando caixas semelhantes.
10. Duplo clique no cadastro.
11. Duplo clique no cancelamento.
12. Reenvio com identificador de operação repetido.
13. Reenvio com parâmetros divergentes.
14. Confirmação do romaneio após mudança de vínculo.
15. Cancelamento de separação V3.2 versus vínculo físico.

## 20.5. Poka-Yoke

Testar:

- Romaneio com todos os volumes vinculados.
- Romaneio sem nenhum vínculo.
- Romaneio parcialmente vinculado.
- Continuação deliberada sem caixa física.
- Mudança de volume após aprovação.
- Alteração de vínculo após aprovação.
- Cadastro semelhante.
- Escolha de caixa existente.
- Cadastro deliberado de nova caixa.
- Falha intermediária no cadastro e vinculação.
- Sessão expirada.
- Perda de conexão.

## 20.6. Permissões

Testar:

- Usuário anônimo.
- Usuário inativo.
- Administrador.
- Operador proprietário.
- Operador não proprietário.
- Leitor.
- Chamada direta de RPC.
- Tentativa de escrita direta.
- Tentativa de modificação de documento confirmado.
- Tentativa de alterar o destino de caixa utilizada.

## 20.7. Regressão das versões anteriores

Executar suíte completa e preservar:

- Importação dos 13 PDFs de referência.
- 521 linhas documentais.
- 1.888 peças.
- Oito separações esperadas.
- BMA/BPZ.
- RefFab/BP.
- ORDSAT.
- Fornecedor em massa.
- Nota fiscal em massa.
- Duplicidades.
- Saldos documentais.
- Controle de revisão.
- Cancelamento de separações.
- Auditoria.
- Histórico.
- Perfil Leitor.
- Gestores.
- PCP.
- Almoxarifado.
- Elétrica.
- SAT.
- Romaneios.
- Caixas físicas.
- Entregas.
- Comprovantes.
- E-mails.
- Etiquetas QR Code.
- Operações idempotentes.

Não utilizar dados oficiais para testes destrutivos.

Não enviar e-mails reais durante homologação.

---

# 21. IMPLANTAÇÃO

Implementar em etapas controladas.

## Entrega 1 — Cancelamento de caixas

- Estado cancelled.
- RPC segura.
- Auditoria.
- Permissões.
- Interface.
- Filtros.
- Bloqueios de utilização.
- Testes.

## Entrega 2 — Regularização administrativa

- Estruturas complementares.
- Resolução do vínculo vigente.
- RPCs.
- Histórico.
- Comprovantes.
- Integração com consultas e fechamento.
- Testes de integridade.

## Entrega 3 — Poka-Yoke

- Alerta de volumes não vinculados.
- Declaração explícita.
- Pesquisa de caixas semelhantes.
- Cadastro e vinculação transacional.
- Melhorias de UX.
- Testes.

## Entrega 4 — Homologação e publicação

- Suíte completa.
- Benchmarks.
- Testes de concorrência.
- Testes de segurança.
- Verificação de backup.
- Implantação controlada.
- Homologação operacional.

Não ativar funcionalidades parcialmente implementadas.

Utilizar mecanismos de compatibilidade durante a transição entre versões do frontend e backend.

---

# 22. PROTEÇÃO DOS DADOS OFICIAIS

Antes da publicação:

- Verificar backup recuperável.
- Exportar definições das funções afetadas.
- Preservar grants, policies e constraints.
- Registrar contagens dos registros protegidos.
- Registrar evidências de integridade.
- Preparar procedimento de rollback.
- Confirmar compatibilidade das migrations.
- Verificar a versão publicada no GitHub Pages.

Não executar exclusões.

Não limpar caixas vazias automaticamente.

Não alterar romaneios confirmados.

Não alterar comprovantes emitidos.

Não alterar dados históricos para facilitar a migration.

Em caso de rollback, preservar cancelamentos e regularizações legítimos já realizados.

Impedir a publicação de frontend antigo que não reconheça os novos estados ou vínculos vigentes.

---

# 23. HOMOLOGAÇÃO DO CASO REAL

Após publicação e aprovação operacional, disponibilizar procedimento para regularizar a separação 000095.

Passos:

1. Consultar o romaneio 000095.
2. Confirmar projeto 26011.
3. Confirmar estação 31300.
4. Consultar caixas CX-000013 e CX-000014.
5. Confirmar fisicamente qual caixa contém ou receberá o material.
6. Validar estado e compatibilidade.
7. Realizar regularização administrativa.
8. Conferir a consulta do romaneio.
9. Conferir o conteúdo da caixa.
10. Confirmar que foi contabilizada somente uma unidade adicional.
11. Emitir comprovante complementar.
12. Avaliar o cancelamento da caixa excedente, se comprovadamente elegível.

A caixa CX-000012 deverá permanecer incompatível, pois pertence à estação 31400.

Não executar automaticamente essas alterações durante a implantação.

A decisão deverá ser tomada pelo responsável autorizado após conferência física.

Não cancelar automaticamente as demais caixas vazias identificadas.

---

# 24. CRITÉRIOS DE ACEITE

A V3.3 será considerada concluída somente quando:

- Caixas vazias elegíveis puderem ser canceladas.
- Caixas canceladas não puderem receber materiais.
- Numeração e histórico forem preservados.
- Romaneios confirmados puderem ter vínculos físicos regularizados por Administradores.
- Romaneios originais permanecerem intactos.
- Comprovantes históricos permanecerem intactos.
- Alocações PDF permanecerem intactas.
- Materiais não forem contabilizados em duplicidade.
- Caixas compartilhadas permanecerem consistentes.
- Todos os caminhos respeitarem projeto e estação.
- Administradores não puderem ignorar incompatibilidades.
- O Poka-Yoke estiver operacional.
- O cadastro e vínculo transacional estiverem funcionando.
- Operações forem idempotentes.
- Auditoria estiver completa.
- Não houver carregamento indefinido.
- Os testes de concorrência forem aprovados.
- A suíte anterior permanecer aprovada.
- Os benchmarks não demonstrarem regressões relevantes.
- O backup e rollback estiverem verificados.
- A versão oficial publicada estiver confirmada.

---

# 25. ENTREGÁVEIS DO CODEX

Entregar:

1. Diagnóstico da arquitetura vigente.
2. Inventário das dependências.
3. Matriz de regras de negócio.
4. Diagnóstico de riscos.
5. Arquivos alterados.
6. Migrations SQL incrementais.
7. Estrutura de vínculos vigentes.
8. Contratos completos das RPCs.
9. Alterações nos triggers.
10. Atualizações de grants e RLS.
11. Protocolo de locks.
12. Implementação de idempotência.
13. Atualizações do frontend.
14. Telas e evidências de UX.
15. Histórico e auditoria.
16. Comprovantes complementares.
17. Testes automatizados.
18. Testes de concorrência.
19. Testes de segurança.
20. Regressão dos 13 PDFs.
21. Comparativo de performance.
22. Planos de execução das consultas críticas.
23. Evidências de preservação dos dados.
24. Plano de implantação.
25. Plano de rollback.
26. Relatório de pendências.
27. Identificação da versão e commit publicados.

---

# 26. RESTRIÇÕES ABSOLUTAS

**NÃO MISTURAR PROJETOS NA MESMA CAIXA FÍSICA.**

**NÃO MISTURAR ESTAÇÕES NA MESMA CAIXA FÍSICA.**

**NÃO PERMITIR EXCEÇÕES ADMINISTRATIVAS À COMPATIBILIDADE DE DESTINO.**

**NÃO ALTERAR PROJETO OU ESTAÇÃO PARA CONTORNAR VALIDAÇÕES.**

NÃO EXCLUIR CAIXAS FÍSICAS.

NÃO REUTILIZAR NUMERAÇÕES.

NÃO REABRIR ROMANEIOS CONFIRMADOS.

NÃO ALTERAR OS ITENS ORIGINAIS DE ROMANEIOS CONFIRMADOS.

NÃO ALTERAR QUANTIDADES.

NÃO MODIFICAR ALOCAÇÕES PDF DURANTE REGULARIZAÇÕES FÍSICAS.

NÃO ALTERAR COMPROVANTES HISTÓRICOS.

NÃO REABRIR CAIXAS FECHADAS POR MEIO DESSE FLUXO.

NÃO UTILIZAR CAIXAS CANCELADAS.

NÃO CANCELAR CAIXAS AUTOMATICAMENTE.

NÃO PERMITIR DUPLA CONTABILIZAÇÃO DE MATERIAIS.

NÃO DESABILITAR RLS.

NÃO AMPLIAR PERMISSÕES DO LEITOR.

NÃO CONTORNAR TRIGGERS.

NÃO REINTRODUZIR PROBLEMAS DE AUTENTICAÇÃO.

NÃO REINTRODUZIR LENTIDÃO.

NÃO PUBLICAR SEM TESTES E BACKUP VERIFICADO.

---

# 27. INSTRUÇÃO FINAL AO CODEX

Implementar a versão MONDRAGON SMART V3.3 — Gestão Segura de Caixas Físicas e Poka-Yoke Operacional.

Antes de qualquer alteração, analisar integralmente o sistema vigente.

Preservar todas as funcionalidades existentes e incorporar as melhorias de maneira incremental, segura, transacional e auditável.

A regra de exclusividade de projeto e estação constitui requisito fundamental e não poderá ser flexibilizada por nenhuma funcionalidade, perfil de usuário ou procedimento administrativo.

Priorizar a prevenção de erros operacionais, a simplicidade de utilização, a rastreabilidade documental, a segurança e a performance.

Não executar alterações em dados oficiais sem autorização operacional específica.

Somente considerar a entrega concluída após a aprovação dos critérios de aceite, testes de regressão, integridade, concorrência, segurança e performance.

**Resultado esperado:** permitir corrigir erros operacionais relacionados às caixas físicas sem comprometer a confiabilidade, rastreabilidade e agilidade do Almoxarifado SMART Mondragon.