# ESPECIFICAÇÃO TÉCNICA PARA CODEX
## MONDRAGON — ALMOXARIFADO SMART V3
### Envio opcional de comprovantes de fechamento de caixas para Elétrica e responsáveis SAT

**Repositório:** https://github.com/almoxarifadomondragon/smart

**Módulo:** Caixas Físicas — Fechamento, Comprovantes e E-mails

**Tipo:** Evolução funcional

**Prioridade:** Alta

**Objetivo:** Permitir que o usuário escolha explicitamente destinatários adicionais ao fechar uma caixa física, sem modificar a distribuição obrigatória já existente.

---

# 1. CONTEXTO ATUAL

O Almoxarifado SMART possui dois processos distintos de comunicação por e-mail.

## 1.1. Confirmação do romaneio

Atualmente, o romaneio é enviado para:

- PCP.
- Almoxarifado.
- Gestor ativo do projeto, quando cadastrado.
- Destinatários adicionais informados na revisão.
- Elétrica, quando o checkbox Material Elétrico estiver marcado.
- Responsável SAT informado na revisão, quando aplicável.

Essas regras deverão permanecer inalteradas.

## 1.2. Fechamento da caixa física

Atualmente, ao fechar uma caixa, o comprovante é enviado para:

- PCP.
- Almoxarifado.
- Gestor ativo do projeto, quando cadastrado.

O sistema utiliza um snapshot dos destinatários aprovados, preservando as informações originais para auditoria e reenvio.

A nova necessidade é permitir o envio opcional de cópias para a Elétrica e para um responsável SAT.

**A inclusão desses destinatários deverá ocorrer exclusivamente mediante seleção explícita na revisão do fechamento da caixa.**

# 2. OBJETIVO DA IMPLEMENTAÇÃO

Na tela de revisão do fechamento de uma caixa física, acrescentar a seção:

**Destinatários adicionais do comprovante**

Opções:

- Checkbox: Enviar cópia para Elétrica.
- Checkbox: Enviar cópia para responsável SAT.

Os dois checkboxes deverão iniciar desmarcados.

O usuário poderá marcar:

- Nenhuma opção.
- Somente Elétrica.
- Somente responsável SAT.
- Ambas.

A seleção deverá afetar somente o comprovante de fechamento da caixa em questão.

Não modificar os destinatários dos romaneios já confirmados.

# 3. ANÁLISE OBRIGATÓRIA DA ARQUITETURA

Antes de alterar o código, analisar:

- `public/app.js`
- `public/warehouse.js`
- `public/api.js`
- `public/administration.js`
- Edge Function `send-box-delivery`
- Função `public.preview_box_delivery()`
- Função `public.close_physical_box()`
- Função `public.claim_box_delivery_email()`
- Função `public.finish_box_delivery_email()`
- Tabelas de caixas físicas.
- Tabelas de entregas confirmadas.
- Histórico de tentativas de envio.
- Cadastro de destinatários fixos.
- Cadastro de gestores por projeto/Ordem SAT.
- Regras de reenvio de comprovantes.
- Regras de autorização e RLS.

Verificar as assinaturas efetivamente vigentes no banco.

Não presumir que a versão inicial das funções nas migrações históricas seja a definição atualmente implantada.

**Não criar outro serviço SMTP. Utilizar exclusivamente o mecanismo existente.**

# 4. NOVA INTERFACE DE FECHAMENTO

## RF-01 — Seção de destinatários adicionais

Adicionar à revisão do fechamento da caixa:

**Destinatários do comprovante**

Apresentar inicialmente os destinatários obrigatórios:

- PCP.
- Almoxarifado.
- Gestor do projeto, quando cadastrado.

Depois, apresentar:

**Cópias opcionais**

☐ Enviar também para Elétrica

☐ Enviar também para responsável SAT

Texto auxiliar:

"Selecione os destinatários adicionais que deverão receber uma cópia do comprovante de entrega desta caixa."

## RF-02 — Estado inicial

Os checkboxes deverão iniciar desmarcados para cada novo fechamento.

Não selecionar automaticamente com base em:

- Código BMA/BPZ.
- Descrição dos materiais.
- Projeto.
- Estação.
- Histórico de fechamentos.
- Classificação Material Elétrico dos romaneios associados.

A escolha deverá ser feita pelo usuário durante a revisão.

## RF-03 — Prévia dos destinatários

Apresentar a relação efetiva de endereços que receberão o comprovante.

Exemplo:

**Destinatários obrigatórios**

PCP: destinatários cadastrados.

Almoxarifado: destinatários cadastrados.

Gestor: gestor cadastrado para o projeto.

**Destinatários opcionais**

Elétrica: destinatários cadastrados, quando selecionado.

SAT: e-mail do responsável, quando selecionado.

Não mostrar como destinatário ativo um endereço que não participará do envio.

# 5. ENVIO OPCIONAL PARA ELÉTRICA

## RF-04 — Checkbox Elétrica

Quando selecionado:

1. Consultar os destinatários cadastrados na área Elétrica.
2. Validar os endereços.
3. Adicionar esses destinatários ao comprovante.
4. Eliminar duplicidades.
5. Exibir a lista na prévia.
6. Registrar a escolha na confirmação.
7. Enviar o comprovante utilizando o serviço existente.

Quando desmarcado, não acrescentar os destinatários da Elétrica.

## RF-05 — Elétrica sem cadastro

Se o usuário marcar a opção e não existir nenhum e-mail válido cadastrado em Elétrica, apresentar:

"Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque esta opção para continuar."

Bloquear a confirmação enquanto a opção estiver marcada e a inconsistência permanecer.

Não exigir cadastro de Elétrica quando a opção estiver desmarcada.

## RF-06 — Múltiplos destinatários

Utilizar todos os e-mails válidos cadastrados na área Elétrica, respeitando o limite existente de 30 endereços.

Não criar um segundo cadastro específico para o fechamento das caixas.

# 6. ENVIO OPCIONAL PARA RESPONSÁVEL SAT

## RF-07 — Checkbox SAT

Quando selecionado:

1. Identificar o destino da caixa.
2. Consultar o cadastro de gestores por projeto/Ordem SAT.
3. Recuperar o responsável correspondente, quando existir.
4. Apresentar o endereço na prévia.
5. Permitir informar um destinatário SAT adicional quando necessário.
6. Validar os endereços.
7. Adicionar os destinatários ao comprovante.
8. Registrar a escolha no histórico.

## RF-08 — Caixas de Ordem SAT

Para caixas com destino como:

`ORDSAT26024 / Estação 0`

O sistema deverá consultar o responsável cadastrado para `ORDSAT26024`.

Se houver responsável ativo, ele já poderá estar incluído na distribuição obrigatória como gestor do destino.

Nesse caso, não enviar duas cópias ao mesmo endereço.

O checkbox SAT deverá permitir incluir um responsável adicional explicitamente selecionado, sem duplicar o gestor já presente.

## RF-09 — Caixas de projetos normais

Se a caixa pertencer a um projeto normal, o checkbox SAT não deverá buscar arbitrariamente um responsável de outra Ordem SAT.

Caso seja necessário enviar uma cópia para uma equipe SAT, permitir informar explicitamente:

- Identificador da Ordem SAT, quando aplicável.
- E-mail do responsável.

O sistema deverá validar o endereço.

Não associar automaticamente uma caixa de projeto normal a uma Ordem SAT sem informação fornecida pelo usuário.

## RF-10 — Responsável não cadastrado

Quando o checkbox SAT estiver selecionado e não houver destinatário definido, apresentar:

"Informe o e-mail do responsável SAT que deverá receber o comprovante ou desmarque esta opção."

Permitir preencher o e-mail na própria revisão, conforme as permissões existentes.

Não exigir que o usuário cadastre permanentemente um gestor apenas para enviar uma cópia pontual.

O e-mail informado deverá ser armazenado no snapshot da entrega, não necessariamente no cadastro permanente.

# 7. REGRAS DE DISTRIBUIÇÃO

## RF-11 — Destinatários obrigatórios

Preservar integralmente:

- PCP.
- Almoxarifado.
- Gestor ativo do projeto.

As seleções opcionais nunca poderão substituir esses destinatários.

## RF-12 — Combinações

| Elétrica | SAT | Distribuição |
|---|---|---|
| Desmarcado | Desmarcado | Destinatários atuais |
| Marcado | Desmarcado | Atuais + Elétrica |
| Desmarcado | Marcado | Atuais + SAT |
| Marcado | Marcado | Atuais + Elétrica + SAT |

## RF-13 — Eliminação de duplicidades

Normalizar os endereços:

- Remover espaços.
- Converter para minúsculas na comparação.
- Eliminar duplicatas.

Se o mesmo e-mail estiver cadastrado em PCP, Elétrica e SAT, enviar somente uma mensagem para esse endereço.

Preservar os papéis de destinatário no snapshot, mesmo quando o endereço for deduplicado para envio.

# 8. CAIXAS COM VÁRIOS ROMANEIOS

## RF-14 — Não herdar destinatários automaticamente

Uma caixa física pode conter itens e documentos de diferentes romaneios.

A classificação Material Elétrico de um romaneio não deverá marcar automaticamente a opção Elétrica no fechamento da caixa.

Da mesma forma, destinatários adicionais de romaneios anteriores não serão herdados automaticamente.

## RF-15 — Decisão única por caixa

Os destinatários adicionais serão definidos uma única vez para cada fechamento de caixa.

Não criar um envio separado por romaneio vinculado.

O comprovante deverá continuar consolidando os documentos e materiais da caixa, conforme o funcionamento atual.

## RF-16 — Informação de apoio

Quando houver romaneios associados classificados como Material Elétrico, permitir apresentar um aviso informativo:

"Esta caixa possui romaneio(s) classificados como Material Elétrico. Avalie se deseja enviar uma cópia do comprovante à Elétrica."

Esse aviso não poderá marcar automaticamente o checkbox.

Não bloquear o fechamento se o usuário optar por não enviar à Elétrica.

# 9. PERSISTÊNCIA E SNAPSHOT

## RF-17 — Registrar a escolha

Armazenar no snapshot do fechamento:

- `send_to_electrical`: booleano.
- `send_to_sat`: booleano.
- E-mails adicionais SAT informados.
- Papéis dos destinatários.
- Lista efetiva de endereços.
- Usuário responsável.
- Data/hora do fechamento.

Os nomes dos campos são sugestões. Adaptar à estrutura atual para evitar redundância.

## RF-18 — Congelamento

Os destinatários deverão ser calculados e aprovados antes da confirmação.

No momento da confirmação, o backend deverá recalcular a prévia e verificar se ela continua válida.

Se algum cadastro tiver sido alterado entre a conferência e a confirmação, apresentar uma mensagem solicitando nova revisão.

Manter o fingerprint de aprovação utilizado atualmente no SMART.

Não confiar exclusivamente nos destinatários enviados pelo navegador.

## RF-19 — Histórico imutável

Após o fechamento:

- Preservar as escolhas originais.
- Preservar os destinatários efetivos.
- Preservar a data/hora.
- Preservar o responsável.
- Preservar as observações.

Não atualizar retroativamente o snapshot quando o cadastro de Elétrica ou de gestores SAT for modificado.

# 10. ENVIO DO COMPROVANTE

## RF-20 — Reutilizar Edge Function

Atualizar a função existente:

`send-box-delivery`

Utilizar o snapshot congelado da entrega.

Não buscar novamente os destinatários atuais durante o envio.

Não aceitar uma lista arbitrária de destinatários enviada diretamente pelo frontend após o fechamento.

## RF-21 — Conteúdo do e-mail

Manter o conteúdo atual:

- Identificação da caixa.
- Projeto.
- Estação.
- Responsável pelo fechamento.
- Data/hora.
- Romaneios vinculados.
- Materiais.
- Fornecedores.
- Referências de fabricação.
- Quantidades.
- Notas fiscais.
- Observações.
- Link para consulta da caixa.

A mudança deverá afetar somente a distribuição do comprovante, sem alterar seu conteúdo operacional.

## RF-22 — Resultado do envio

Preservar os controles existentes:

- Envio pendente.
- Enviando.
- Enviado.
- Falha.
- Resultado incerto.

Uma falha SMTP não poderá provocar fechamento duplicado.

Não informar sucesso antes de o Gmail aceitar o envio.

Distinguir aceitação pelo SMTP de entrega final ao destinatário.

# 11. REENVIO DE COMPROVANTES

## RF-23 — Preservar destinatários originais

O reenvio padrão deverá utilizar exatamente os destinatários congelados no fechamento original.

Exemplo:

Caixa fechada em 30/11/2026.

Checkbox Elétrica marcado.

O comprovante original foi direcionado ao PCP, Almoxarifado, gestor e Elétrica.

Se o cadastro da Elétrica for alterado posteriormente, o reenvio padrão deverá preservar os destinatários originais.

## RF-24 — Não alterar escolhas no reenvio

Não permitir que o reenvio padrão modifique silenciosamente:

- Classificação Elétrica.
- Seleção SAT.
- E-mails SAT.
- Destinatários originais.

Se futuramente for necessário adicionar destinatários em um reenvio, implementar uma funcionalidade separada e auditada.

Não ampliar esse escopo agora.

# 12. PERMISSÕES

## RF-25 — Usuários autorizados

Permitir selecionar destinatários opcionais somente aos usuários que já possuem permissão para confirmar o fechamento da caixa física.

Preservar os perfis:

- Administrador.
- Operador.
- Leitor.

Não permitir que o perfil Leitor altere destinatários ou feche caixas.

## RF-26 — Validação no servidor

As novas escolhas deverão ser validadas pelas funções PostgreSQL.

Não utilizar apenas a ocultação de botões como mecanismo de segurança.

# 13. ALTERAÇÕES NO BANCO

## RF-27 — Migração incremental

Criar uma nova migração PostgreSQL com timestamp atual.

Não editar migrações históricas já aplicadas.

Inspecionar a versão efetiva de:

- `public.preview_box_delivery()`
- `public.close_physical_box()`
- Funções de geração de snapshot.
- Funções de auditoria.

Preservar as assinaturas utilizadas por outros componentes ou criar novas assinaturas compatíveis, com tratamento adequado de permissões.

## RF-28 — Compatibilidade histórica

Entregas antigas sem os novos campos deverão continuar funcionando normalmente.

Considerar as opções adicionais desmarcadas para documentos históricos que não possuam essa classificação.

Não alterar os snapshots históricos.

Não recalcular os destinatários de entregas já confirmadas.

# 14. INTERFACE E RESPONSIVIDADE

## RF-29 — Organização visual

A seção de destinatários deverá aparecer próxima à confirmação do fechamento.

Separar visualmente:

**Destinatários obrigatórios**

**Cópias opcionais**

Utilizar checkboxes com textos explicativos.

Mostrar e-mails selecionados de maneira legível.

## RF-30 — Responsividade

Garantir funcionamento em computador, tablet e celular.

Não criar rolagem horizontal.

Não sobrepor checkboxes, campos de e-mail ou botões.

## RF-31 — Preservação do estado

Se o usuário retornar da revisão para editar a caixa, preservar temporariamente as escolhas realizadas, desde que ainda não tenha confirmado o fechamento.

Ao retornar à revisão, recalcular os destinatários e exigir nova aprovação se os dados relevantes tiverem mudado.

# 15. TESTES OBRIGATÓRIOS

## 15.1. Testes de distribuição

Testar:

1. Caixa sem destinatários opcionais.
2. Caixa somente com Elétrica.
3. Caixa somente com SAT.
4. Caixa com Elétrica e SAT.
5. Elétrica sem e-mails cadastrados.
6. Responsável SAT sem e-mail.
7. E-mail repetido entre PCP e Elétrica.
8. E-mail repetido entre gestor e SAT.
9. Múltiplos e-mails da Elétrica.
10. Caixa com vários romaneios.

## 15.2. Testes de Ordens SAT

Testar:

- ORDSAT com gestor cadastrado.
- ORDSAT sem gestor.
- Responsável SAT informado manualmente.
- Projeto normal com destinatário SAT informado.
- Estação 0.
- Preservação do destino original.
- Ausência de envio duplicado.

## 15.3. Testes do snapshot

Validar:

1. Prévia correta.
2. Fingerprint correto.
3. Alteração dos destinatários durante revisão.
4. Rejeição de aprovação desatualizada.
5. Persistência após fechamento.
6. Imutabilidade histórica.
7. Reenvio com destinatários originais.

## 15.4. Testes de regressão

Garantir que permaneçam funcionando:

- Fechamento normal de caixas.
- Comprovantes existentes.
- Romaneios.
- Envio de romaneios.
- Checkbox Material Elétrico dos romaneios.
- Cadastro de gestores.
- Cadastro de Ordens SAT.
- Destinatários fixos.
- PCP.
- Almoxarifado.
- Notas fiscais.
- Importação PDF.
- Separações BMA/BPZ.
- Auditoria.
- Reenvio de comprovantes.
- Permissões.

Não enviar e-mails reais durante testes automatizados.

Utilizar simulações ou destinatários controlados.

# 16. CRITÉRIOS DE ACEITE

A implementação estará concluída quando:

1. A revisão da caixa apresentar os dois checkboxes.
2. Ambos iniciarem desmarcados.
3. PCP e Almoxarifado continuarem recebendo normalmente.
4. O gestor do projeto continuar recebendo normalmente.
5. Elétrica receber somente quando selecionada.
6. SAT receber somente quando selecionado ou já fizer parte dos destinatários obrigatórios por ser gestor ativo.
7. A relação de destinatários aparecer antes da confirmação.
8. E-mails repetidos não gerarem mensagens duplicadas.
9. O snapshot registrar as escolhas corretamente.
10. O reenvio preservar os destinatários originais.
11. As regras de segurança permanecerem intactas.
12. Não ocorrerem regressões nos módulos existentes.

# 17. RESTRIÇÕES CRÍTICAS

**NÃO MODIFICAR A DISTRIBUIÇÃO DOS ROMANEIOS.**

**NÃO ENVIAR AUTOMATICAMENTE PARA ELÉTRICA.**

**NÃO HERDAR AUTOMATICAMENTE DESTINATÁRIOS DOS ROMANEIOS.**

**NÃO SUBSTITUIR PCP, ALMOXARIFADO OU GESTOR.**

**NÃO CRIAR UM SEGUNDO SERVIÇO DE E-MAIL.**

**NÃO ALTERAR SNAPSHOTS HISTÓRICOS.**

**NÃO ENVIAR DUAS VEZES AO MESMO ENDEREÇO.**

**NÃO ALTERAR O CONTEÚDO OPERACIONAL DO COMPROVANTE.**

**NÃO MODIFICAR AS REGRAS DE FECHAMENTO FÍSICO.**

**NÃO ALTERAR PERMISSÕES.**

**NÃO EXCLUIR DADOS.**

**NÃO PUBLICAR SEM TESTES.**

# 18. ENTREGÁVEIS DO CODEX

Ao concluir, apresentar:

1. Diagnóstico do fluxo atual.
2. Arquivos modificados.
3. Migração SQL criada.
4. Alterações na interface.
5. Alterações das funções PostgreSQL.
6. Alterações na Edge Function.
7. Testes de destinatários.
8. Testes de reenvio.
9. Testes de Ordens SAT.
10. Testes de regressão.
11. Evidências de preservação das entregas históricas.
12. Orientações de implantação.
13. Pendências identificadas.

---

# 19. INSTRUÇÃO FINAL AO CODEX

Implementar no Almoxarifado SMART Mondragon uma melhoria na revisão do fechamento das caixas físicas.

Permitir que o usuário escolha explicitamente se deseja enviar cópias do comprovante para a área Elétrica e/ou para um responsável SAT.

Preservar integralmente os destinatários obrigatórios: PCP, Almoxarifado e gestor ativo do projeto.

Utilizar os cadastros existentes, permitir informar um e-mail SAT quando necessário e eliminar duplicidades.

Não herdar automaticamente classificações ou destinatários de romaneios associados.

Registrar as escolhas e os destinatários efetivos no snapshot imutável da entrega.

Preservar o comportamento de reenvio, os mecanismos de proteção contra envios duplicados e as regras de auditoria.

Utilizar a Edge Function existente, sem criar outro serviço de envio.

Implementar as alterações por migração incremental, executar os testes automatizados e preservar todas as funcionalidades operacionais existentes.

**Objetivo final: oferecer flexibilidade na distribuição dos comprovantes de caixas físicas, mantendo a decisão sob controle do usuário e garantindo rastreabilidade e segurança.**
