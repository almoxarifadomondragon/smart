# ESPECIFICAÇÃO TÉCNICA COMPLETA — CODEX
## MONDRAGON — ALMOXARIFADO SMART
### V3.1 — Otimização de Performance, Estabilidade e Confiabilidade Operacional

**Repositório:** https://github.com/almoxarifadomondragon/smart

**Ambiente:** GitHub Pages + Supabase PostgreSQL + Edge Functions

**Versão de referência:** V3 — commit `d313e5517ed69fb8358414a75abb3ed6a4d06cea`, observado em 02/12/2026. Antes de trabalhar, atualizar a branch e verificar novos commits.

**Tipo:** Correção de desempenho e estabilidade.

**Prioridade:** Crítica para continuidade operacional.

**Objetivo:** Reduzir significativamente os tempos de processamento, eliminar carregamentos indefinidos e melhorar a confiabilidade das operações em grandes volumes.

---

# 1. CONTEXTO

Durante a utilização do Almoxarifado SMART Mondragon, operadores relataram dois problemas principais.

## Problema A — Importação PDF

Ao importar vários pedidos PDF e confirmar a geração de separações por projeto e estação, o sistema apresenta lentidão.

O problema é especialmente perceptível em pedidos contendo centenas de linhas e múltiplos destinos.

## Problema B — Fornecedor em massa

Ao utilizar a função **Preencher fornecedor em lote** em uma separação originada de PDF, principalmente quando há muitos itens, o sistema demora excessivamente e pode permanecer aparentemente carregando por tempo indefinido.

O usuário não consegue identificar se a operação:

- Está em processamento.
- Está aguardando o banco.
- Foi concluída.
- Falhou.
- Pode ser repetida com segurança.

A V3.1 deverá corrigir esses comportamentos sem comprometer a integridade das informações.

**Não implementar novas funcionalidades de negócio nesta versão. O foco exclusivo é desempenho, estabilidade e confiabilidade.**

# 2. PRINCÍPIOS OBRIGATÓRIOS

Toda otimização deverá respeitar:

1. Integridade transacional.
2. Segurança por usuário.
3. Proteção RLS.
4. Controle de concorrência.
5. Idempotência.
6. Rastreabilidade.
7. Auditoria.
8. Imutabilidade dos documentos confirmados.
9. Controle de saldos documentais.
10. Compatibilidade com os módulos existentes.

Não considerar uma operação otimizada se houver redução de tempo acompanhada de perda de validações ou proteções.

**Performance não poderá ser obtida sacrificando a integridade dos dados.**

# 3. DIAGNÓSTICO INICIAL OBRIGATÓRIO

Antes de modificar o código, executar uma auditoria de desempenho.

Analisar especialmente:

### Frontend

- `public/app.js`
- `public/api.js`
- `public/pdf-import-view.js`
- `public/pdf-orders.js`
- `public/pdf-order-v3.js`
- `public/pdf-review.js`
- `public/item-metadata.js`

### Backend

- Edge Function `import-pdf-order`
- RPC `begin_pdf_import`
- RPC `preview_pdf_import`
- RPC `confirm_pdf_import`
- RPC `save_picking_versioned`
- Função `smart_private.save_picking_impl`
- Trigger `smart_private.guard_pdf_document`
- Funções de controle de alocações PDF.
- Funções de auditoria.
- Funções de consulta de separações.

### Infraestrutura

- Supabase PostgreSQL.
- Storage.
- Edge Functions.
- Logs de execução.
- Métricas disponíveis.
- GitHub Pages.
- Testes automatizados.

Confirmar quais funções e migrações estão efetivamente implantadas em produção.

Não presumir que o conteúdo da última migração histórica corresponde necessariamente à definição atual do banco.

# 4. MEDIÇÕES ANTES DE ALTERAR

Criar um relatório de linha de base.

Medir separadamente:

## 4.1. Importação PDF

- Tempo de leitura de cada arquivo.
- Tempo de cálculo do hash.
- Tempo de upload.
- Tempo de extração no servidor.
- Tempo de validação.
- Tempo de staging.
- Tempo de consulta da prévia.
- Tempo de confirmação.
- Tempo de geração das separações.
- Tempo total percebido pelo operador.

## 4.2. Fornecedor em massa

- Quantidade de itens.
- Quantidade de itens alterados.
- Tamanho do JSON transmitido.
- Tempo de rede.
- Tempo de execução da RPC.
- Tempo aguardando locks.
- Tempo de atualização do JSONB.
- Tempo gasto em triggers.
- Tempo de auditoria.
- Tempo de atualização visual.
- Tempo total da operação.

## 4.3. Indicadores técnicos

Quando disponíveis, registrar:

- `pg_stat_statements`.
- Consultas mais lentas.
- Planos `EXPLAIN (ANALYZE, BUFFERS)` em ambiente seguro.
- Esperas por bloqueios.
- Consumo de CPU.
- Memória.
- Duração das Edge Functions.
- Quantidade de requisições HTTP.
- Tamanho das respostas.
- Erros HTTP e PostgreSQL.

Não utilizar `EXPLAIN ANALYZE` sobre operações destrutivas em produção.

Não executar testes pesados diretamente contra dados oficiais.

Não ativar logs excessivamente detalhados em produção sem avaliar seu impacto.

# 5. PROBLEMA A — DUPLA EXTRAÇÃO DO PDF

## Diagnóstico identificado

O arquivo `public/pdf-import-view.js` executa a leitura local:

```javascript
const parsed = await readOrderPdf(file.file, ...);
```

Posteriormente, envia o mesmo arquivo:

```javascript
const stored = await api.stagePdfOrder(
  state.batch,
  file.file
);
```

A Edge Function executa novamente a extração:

```javascript
const parsed = await readOrderPdf(file);
```

Consequentemente, o documento é interpretado integralmente no navegador e depois no servidor.

## RF-01 — Eliminar processamento duplicado

Reestruturar o fluxo para que a extração canônica ocorra somente no servidor.

O navegador deverá:

- Validar extensão e assinatura PDF.
- Verificar tamanho permitido.
- Calcular hash quando necessário.
- Apresentar progresso.
- Enviar o documento.
- Receber os resultados validados.

O backend deverá continuar responsável por:

- Extrair os dados.
- Validar BMA/BPZ.
- Reconhecer fornecedor.
- Interpretar RefFab/BP.
- Identificar projetos e Ordens SAT.
- Validar quantidades.
- Registrar staging.
- Armazenar o arquivo privado.

Não confiar em informações documentais fornecidas exclusivamente pelo navegador.

## RF-02 — Preservar o parser

Não substituir desnecessariamente o extrator atual.

Reutilizar:

- `readOrderPdf`.
- `extractDistributions`.
- Validações documentais existentes.
- Processamento das etiquetas.

Preservar o reconhecimento dos layouts atuais.

## RF-03 — Tratamento de arquivos duplicados

Utilizar hash e identidade documental para identificar arquivos repetidos.

Manter os controles existentes de duplicidade e saldo.

Não permitir que uma otimização provoque dupla importação do mesmo pedido.

# 6. PROCESSAMENTO CONCORRENTE DOS PDFs

## RF-04 — Fila de processamento

Substituir o processamento estritamente sequencial por uma fila controlada.

Configuração inicial sugerida:

**Dois arquivos simultâneos.**

Não executar todos os PDFs ao mesmo tempo.

A quantidade de operações concorrentes deverá ser configurável internamente e validada por benchmark.

## RF-05 — Limites

Preservar os limites atuais:

- Até 25 arquivos por lote.
- Até 20 MB por arquivo.
- Até 200 páginas por arquivo.
- Até 5.000 linhas por lote, conforme as validações atuais aplicáveis.

Não aumentar limites sem necessidade.

## RF-06 — Falha individual

Se um PDF apresentar erro:

- Identificar o arquivo.
- Exibir a mensagem.
- Preservar os arquivos processados corretamente.
- Permitir nova tentativa do arquivo com falha.
- Evitar reprocessar arquivos já validados.

Preservar o identificador do lote.

Não gerar separações duplicadas.

# 7. OTIMIZAÇÃO DA INTERFACE DE IMPORTAÇÃO

## RF-07 — Evitar reconstrução completa

Atualmente, a atualização de progresso chama repetidamente `paint()`.

Essa função recria grande parte da interface.

Modificar para que as atualizações de progresso alterem apenas os componentes necessários.

Exemplos:

- Nome do arquivo.
- Página atual.
- Quantidade de arquivos concluídos.
- Estado do processamento.
- Mensagem de erro.

## RF-08 — Preservar a conferência

Não modificar as regras de:

- Seleção.
- Exclusão da prévia.
- Quantidade a importar.
- Edição de projeto.
- Edição de estação.
- Justificativa.
- Resumo por projeto/estação.
- Confirmação final.

## RF-09 — Renderização eficiente

Para centenas de linhas:

- Evitar cálculos redundantes.
- Evitar reconstruções desnecessárias.
- Preservar estado dos filtros.
- Preservar seleção entre páginas.
- Preservar valores editados.

A tabela deverá continuar utilizando paginação.

# 8. OTIMIZAÇÃO DA CRIAÇÃO DAS SEPARAÇÕES

## Diagnóstico identificado

A função `public.confirm_pdf_import()` percorre individualmente as linhas selecionadas.

Durante o processamento, executa repetidamente:

```sql
UPDATE public.picking_documents
SET items = items || jsonb_build_array(entry)
WHERE id = d.id;
```

Esse procedimento provoca sucessivas atualizações de documentos JSONB progressivamente maiores.

## RF-10 — Processamento consolidado

Reestruturar a confirmação em etapas:

1. Validar integralmente a seleção.
2. Validar os documentos originais.
3. Validar saldos.
4. Validar duplicidades.
5. Agrupar por projeto e estação.
6. Criar os documentos de separação.
7. Registrar as alocações individuais.
8. Construir os itens de cada separação.
9. Gravar o conjunto consolidado de itens.
10. Registrar auditoria.
11. Confirmar o lote.

Preferir processamento baseado em conjuntos SQL quando tecnicamente seguro.

## RF-11 — Reduzir atualizações JSONB

Realizar preferencialmente uma gravação consolidada do campo `items` por separação criada.

Exemplo de referência:

521 linhas distribuídas entre oito separações.

Fluxo anterior:

Até 521 atualizações sucessivas de `items`.

Fluxo otimizado:

Aproximadamente oito gravações consolidadas, uma por separação.

Os números são ilustrativos da redução esperada de atualizações, não uma previsão garantida do número total de comandos SQL.

## RF-12 — Preservar a atomicidade

A confirmação completa deverá continuar transacional.

Se uma linha apresentar erro, nenhuma separação parcial deverá permanecer confirmada indevidamente.

Não deixar:

- Separações órfãs.
- Alocações incompletas.
- Saldos inconsistentes.
- Lotes falsamente confirmados.

## RF-13 — Idempotência

Se o navegador perder a resposta após a confirmação, consultar o resultado persistido pelo identificador do lote.

Não criar novas separações quando o mesmo lote já tiver sido confirmado.

Preservar a proteção existente contra seleção diferente em lote anteriormente confirmado.

## RF-14 — Controle documental

Manter:

- Pedido.
- Linha comercial.
- Referência L.
- Código BMA/BPZ.
- RefFab/BP.
- Quantidade.
- Projeto.
- Estação.
- ORDSAT.
- Fornecedor.
- Alocação PDF.
- Saldo disponível.

Não alterar a identidade das linhas.

# 9. PROBLEMA B — FORNECEDOR EM MASSA

## Diagnóstico identificado

O sistema utiliza `supplierBatchModal()` e `applySupplier()` para alterar os itens.

O salvamento ocorre por:

```javascript
await saveDraftChange(doc, {
  items: plan.items
});
```

Essa operação chama `save_picking_versioned`, enviando novamente a separação inteira.

O PostgreSQL reprocessa os itens, mesmo quando somente o fornecedor foi alterado.

## RF-15 — Criar uma operação específica

Implementar uma RPC dedicada à atualização de fornecedores em massa.

Nome sugerido:

`public.update_picking_supplier_batch`

A função deverá receber:

- UUID da separação.
- Identificador da operação.
- Revisão esperada.
- IDs dos itens selecionados ou escopo explícito de todos os itens.
- Nome do fornecedor.
- Código do fornecedor, quando aplicável.
- Modo de aplicação.
- Confirmação explícita de sobrescrita quando necessária.

O contrato final deverá ser definido após inspecionar a estrutura atual.

## RF-16 — Modos de aplicação

Preservar:

**Somente itens sem fornecedor**

**Substituir fornecedor dos selecionados**

**Aplicar a todos os itens**

O backend deverá validar o alcance real da alteração.

Não confiar exclusivamente na seleção realizada no navegador.

## RF-17 — Atualização mínima

A RPC deverá atualizar somente os campos autorizados de fornecedor.

Não reenviar todos os itens a partir do frontend.

A implementação poderá reconstruir o JSONB uma única vez no servidor, caso a estrutura atual exija isso.

Não é necessário migrar todos os itens para uma nova tabela relacional nesta versão.

## RF-18 — Validação de segurança

Verificar:

- Usuário autenticado.
- Permissão de operação.
- Proprietário da separação.
- Separação em estado editável.
- Revisão correta.
- IDs existentes.
- Fornecedor válido.
- Limites de quantidade de itens.
- Permissão de alteração.

Não permitir modificações em romaneios confirmados.

Não permitir alterações em documentos pendentes de início.

## RF-19 — Preservação documental

Alterar fornecedor não poderá modificar:

- Código BMA/BPZ.
- RefFab.
- Código BP.
- Quantidade.
- Projeto.
- Estação.
- Pedido.
- Referência L.
- Alocação PDF.
- Nota Fiscal.
- Caixa.
- Origem.
- Operador.
- Data/hora original da leitura.

## RF-20 — Auditoria em lote

Registrar:

- ID da operação.
- Usuário.
- Data/hora.
- Separação.
- Fornecedor anterior.
- Fornecedor novo.
- IDs afetados.
- Quantidade de itens alterados.
- Modo de aplicação.

Evitar gravar cópias integrais desnecessárias dos documentos em cada evento de auditoria.

Manter rastreabilidade individual dos itens afetados, mesmo que a auditoria seja consolidada por operação.

# 10. EVITAR CARREGAMENTO INFINITO

## RF-21 — Estado controlado da operação

Implementar estados explícitos:

- Preparando.
- Validando.
- Salvando.
- Confirmando resultado.
- Concluído.
- Falhou.
- Resultado incerto.

Não deixar uma operação com estado visual indefinido.

## RF-22 — Timeouts

Revisar `public/api.js`.

Atualmente, o wrapper de requisições não implementa um timeout explícito por tipo de operação.

Adicionar mecanismos de limite de espera e cancelamento local apropriados ao tipo de requisição.

**Atenção: cancelar a espera no navegador não significa cancelar uma transação PostgreSQL já iniciada.**

Após timeout de uma operação de escrita, consultar seu resultado persistido.

Não liberar repetição automática enquanto o resultado anterior permanecer incerto.

## RF-23 — Recuperação

Se a conexão falhar durante atualização de fornecedor:

1. Preservar o identificador da operação.
2. Consultar o estado atualizado da separação.
3. Verificar revisão e alterações realizadas.
4. Determinar se o salvamento foi concluído.
5. Atualizar a interface.
6. Informar o resultado.

Não repetir cegamente a operação.

## RF-24 — Prevenção de cliques duplicados

Enquanto uma operação estiver em andamento:

- Desabilitar o botão Aplicar.
- Indicar o processamento.
- Impedir novos envios idênticos.
- Permitir recuperação segura após falha.

## RF-25 — Tratamento de conflito

Se outra aba ou usuário tiver alterado a separação:

- Não sobrescrever alterações silenciosamente.
- Informar conflito de revisão.
- Recuperar os dados atuais.
- Permitir nova conferência.

Preservar o controle de revisão existente.

# 11. OTIMIZAÇÃO DOS BLOQUEIOS POSTGRESQL

## Diagnóstico

Foram identificadas chamadas a:

```sql
PERFORM pg_advisory_xact_lock(20261123);
```

em operações distintas.

Esse bloqueio utiliza uma chave fixa, criando potencial de espera entre transações independentes.

## RF-26 — Mapear dependências

Antes de modificar qualquer lock:

1. Identificar todas as funções que utilizam a chave.
2. Mapear as tabelas protegidas.
3. Identificar invariantes transacionais.
4. Verificar quais operações realmente precisam de serialização global.
5. Medir tempo de espera.
6. Criar testes de concorrência.

## RF-27 — Reduzir o escopo

Sempre que seguro, utilizar bloqueios específicos de:

- Documento.
- Linha documental.
- Alocação.
- Recurso compartilhado.

Utilizar `SELECT ... FOR UPDATE` e mecanismos transacionais adequados.

Não substituir um lock global por locks individuais sem verificar condições de corrida.

## RF-28 — Ordem determinística

Quando uma operação precisar bloquear vários registros, adotar ordem consistente para reduzir deadlocks.

Garantir que duas importações simultâneas não ultrapassem o saldo disponível da mesma linha.

## RF-29 — Concorrência de usuários

Testar operações simultâneas de:

- Importação PDF.
- Fornecedor em massa.
- Bipagem.
- Edição de itens.
- Confirmação de romaneios.

Operações independentes devem ter interferência mínima.

Operações concorrentes sobre os mesmos recursos deverão continuar protegidas.

# 12. OTIMIZAÇÃO DAS FUNÇÕES POSTGRESQL

## RF-30 — Reduzir laços redundantes

Revisar consultas repetidas dentro de loops PL/pgSQL.

Avaliar:

- Validação por conjuntos.
- Agregações prévias.
- Índices necessários.
- Uso eficiente de JSONB.
- Consultas de alocações.
- Comparações de itens anteriores.
- Auditoria.

Não criar índices indiscriminadamente.

Justificar novos índices com consultas reais e planos de execução.

## RF-31 — Evitar custo quadrático

Identificar operações que percorrem repetidamente todos os itens para localizar um único item.

Priorizar estruturas e consultas que reduzam o crescimento não linear do tempo.

Testar especialmente com 100, 500 e 1.000 itens em ambientes controlados.

## RF-32 — Compatibilidade

As melhorias deverão continuar atendendo:

- Separações manuais.
- Separações QR.
- Separações PDF.
- Itens BMA.
- Itens BPZ.
- Ordens SAT.
- Caixas físicas.
- Notas fiscais.
- Romaneios.

# 13. MONITORAMENTO E OBSERVABILIDADE

## RF-33 — Identificador de operação

Cada operação pesada deverá possuir identificador único.

Exemplos:

- Importação PDF.
- Confirmação de lote.
- Atualização de fornecedor.

Utilizar esse identificador nos registros técnicos para correlacionar o navegador, a Edge Function e o PostgreSQL.

## RF-34 — Métricas estruturadas

Registrar quando tecnicamente apropriado:

- Tipo da operação.
- ID.
- Quantidade de arquivos.
- Quantidade de páginas.
- Quantidade de linhas.
- Quantidade de separações.
- Duração.
- Resultado.
- Código de erro.
- Tentativa.

Não registrar tokens, senhas ou dados sensíveis em logs.

## RF-35 — Limitar volume de logs

Evitar logs por item quando não forem necessários.

Preferir eventos consolidados.

Não gerar milhares de entradas de log apenas para atualizar uma centena de fornecedores.

Preservar a auditoria funcional necessária, distinguindo-a de logs técnicos de diagnóstico.

# 14. MELHORIA DA EXPERIÊNCIA DO OPERADOR

## RF-36 — Importação PDF

Apresentar etapas claras:

1. Enviando arquivos.
2. Extraindo pedidos.
3. Validando dados.
4. Conferindo itens.
5. Gerando separações.
6. Importação concluída.

Quando houver progresso real, mostrar:

- Arquivos concluídos.
- Arquivo atual.
- Total processado.
- Quantidade de linhas identificadas.
- Separações previstas.

Não mostrar percentuais fictícios.

## RF-37 — Fornecedor em massa

Exibir:

**Atualizando fornecedor de X itens.**

Depois:

**Fornecedor atualizado em X itens com sucesso.**

Se houver falha:

Apresentar mensagem objetiva, com opção de consultar o estado atual.

## RF-38 — Evitar perda de trabalho

Preservar:

- Seleções.
- Filtros.
- Fornecedor digitado.
- Página atual.
- Alterações ainda não confirmadas.

Não limpar o formulário diante de uma falha recuperável.

# 15. TESTES DE DESEMPENHO

Executar os mesmos testes antes e depois das otimizações.

## 15.1. Importação

| Cenário | Documentos | Linhas |
|---|---:|---:|
| Pequeno | 1 PDF | Aproximadamente 20 |
| Médio | 6 PDFs novos | 142 |
| Grande | 13 PDFs de referência | 521 |
| Limite funcional | Lote sintético | Até 5.000 |

O lote sintético deverá ser utilizado exclusivamente em homologação.

## 15.2. Fornecedor

Testar aplicação em:

- 10 itens.
- 20 itens.
- 50 itens.
- 100 itens.
- 250 itens.
- 500 itens.
- 1.000 itens, em ambiente controlado.

Avaliar:

- Tempo total.
- Tempo de banco.
- Espera por bloqueio.
- Quantidade de requisições.
- Tamanho do payload.
- Integridade após a operação.
- Atualização visual.

## 15.3. Concorrência

Executar:

- Dois usuários alterando separações diferentes.
- Importação simultânea a fornecedor em massa.
- Duas importações distintas.
- Duas importações com linhas documentais coincidentes.
- Duas tentativas de alteração na mesma separação.

Verificar bloqueios, revisão, saldos e integridade.

# 16. REGRESSÃO DOS 13 PDFs

Utilizar os 13 PDFs originais Mondragon como base de regressão.

Resultados de referência:

| Indicador | Resultado |
|---|---:|
| PDFs | 13 |
| Pedidos | 13 |
| Linhas | 521 |
| Peças | 1.888 |
| Projetos | 2 |
| Separações previstas | 8 |

Além dos totais, comparar linha por linha:

- Pedido.
- Código BMA/BPZ.
- Referência L.
- Quantidade.
- Projeto.
- Estação.
- Descrição.
- Fornecedor.
- RefFab, quando disponível.
- Identidade documental.

A otimização não poderá alterar o resultado funcional da extração.

Se os arquivos originais não estiverem acessíveis ao ambiente do Codex, registrar a limitação e utilizar o fixture de referência existente, sem declarar falsamente que os 13 PDFs reais foram reprocessados.

# 17. REGRESSÃO V3

Executar a suíte completa de testes existente.

Validar principalmente:

- BMA/BPZ.
- Importação PDF.
- Importação parcial.
- Saldos.
- Duplicidades.
- Fornecedores.
- RefFab/BP.
- Ordens SAT.
- Caixas físicas.
- Romaneios.
- E-mails.
- Destinatários Elétrica.
- Responsáveis SAT.
- Comprovantes.
- Histórico.
- Auditoria.
- Permissões.
- Perfil Leitor.

Adicionar testes específicos para as novas rotinas de performance.

# 18. PROTEÇÃO DOS DADOS OFICIAIS

## RF-39 — Ambiente de homologação

Utilizar preferencialmente um ambiente isolado, com estrutura equivalente à produção e dados sintéticos ou sanitizados.

Não criar centenas de separações de teste no banco oficial.

## RF-40 — Migrações

Criar migrações incrementais.

Não modificar migrações já aplicadas.

Não excluir tabelas existentes.

Não alterar registros oficiais.

## RF-41 — Backup e validação

Antes de implantar alterações PostgreSQL:

1. Verificar backup e procedimento de restauração.
2. Registrar as funções existentes.
3. Registrar versão das migrações.
4. Comparar os contratos das RPCs.
5. Validar dados e vínculos protegidos.

## RF-42 — Não executar testes destrutivos em produção

Não utilizar operações oficiais para benchmarks de escrita.

Se houver necessidade de diagnóstico em produção, priorizar métricas e consultas de leitura controladas.

# 19. COMPARAÇÃO ANTES E DEPOIS

Gerar relatório obrigatório:

| Indicador | Antes | Depois | Variação |
|---|---|---|---|
| Leitura de 13 PDFs | Medir | Medir | Calcular |
| Confirmação de 521 linhas | Medir | Medir | Calcular |
| Criação de 8 separações | Medir | Medir | Calcular |
| Fornecedor em 100 itens | Medir | Medir | Calcular |
| Fornecedor em 500 itens | Medir | Medir | Calcular |
| Tamanho do payload | Medir | Medir | Calcular |
| Tempo aguardando lock | Medir | Medir | Calcular |
| Erros e timeouts | Medir | Medir | Comparar |
| Requisições HTTP | Medir | Medir | Calcular |

Executar pelo menos cinco repetições por cenário representativo, após aquecimento e em condições comparáveis, quando o ambiente permitir.

Apresentar mediana e p95 quando houver amostragem suficiente, identificando claramente a quantidade de execuções.

Não inventar medições.

Se não for possível medir, informar a limitação.

# 20. METAS DE PERFORMANCE

As metas deverão ser avaliadas após estabelecer a linha de base.

Objetivos sugeridos:

**Fornecedor em massa**

- Reduzir significativamente o tempo de salvamento.
- Eliminar reenvio desnecessário da separação completa.
- Eliminar estados indefinidos de carregamento.
- Garantir recuperação segura após falha.

**Importação PDF**

- Evitar dupla extração.
- Reduzir atualizações JSONB.
- Reduzir consultas redundantes.
- Melhorar paralelismo controlado.
- Preservar resultados e saldos.

**Concorrência**

- Evitar que alterações independentes aguardem desnecessariamente a mesma trava global.
- Preservar serialização onde existir disputa documental real.

Como objetivo inicial, buscar redução superior a 50% nas operações mais pesadas, quando tecnicamente viável e comprovada por testes comparáveis.

Não considerar a meta de tempo mais importante que a integridade.

# 21. CRITÉRIOS DE ACEITE

A V3.1 será considerada concluída quando:

1. Houver medições antes e depois.
2. A importação não realizar extração pesada duplicada sem justificativa.
3. A confirmação PDF reduzir gravações repetitivas.
4. O fornecedor em massa utilizar uma operação dedicada e segura.
5. Não houver carregamento visual indefinido sem possibilidade de diagnóstico ou recuperação.
6. Operações de escrita possuírem tratamento seguro de resultado incerto.
7. A concorrência tiver sido testada.
8. As alocações PDF permanecerem protegidas.
9. Os saldos documentais permanecerem corretos.
10. Os 13 PDFs de referência mantiverem seus resultados.
11. Os testes automatizados forem aprovados.
12. Os dados oficiais permanecerem intactos.
13. O relatório apresentar ganhos comprovados ou justificar eventuais resultados inferiores.
14. Não houver regressões funcionais.

# 22. RESTRIÇÕES ABSOLUTAS

**NÃO EXCLUIR DADOS OFICIAIS.**

**NÃO ALTERAR PEDIDOS CONFIRMADOS.**

**NÃO REMOVER TRIGGERS SEM PRESERVAR SUAS GARANTIAS.**

**NÃO DESABILITAR RLS.**

**NÃO REMOVER AUDITORIA.**

**NÃO ALTERAR SALDOS DOCUMENTAIS.**

**NÃO PERMITIR IMPORTAÇÕES DUPLICADAS.**

**NÃO REMOVER CONTROLE DE REVISÃO.**

**NÃO SUBSTITUIR FUNÇÕES CRÍTICAS SEM TESTES.**

**NÃO AUMENTAR TIMEOUTS APENAS PARA ESCONDER LENTIDÃO.**

**NÃO REPETIR GRAVAÇÕES DE RESULTADO INCERTO SEM RECONCILIAÇÃO.**

**NÃO MODIFICAR REGRAS DE DESTINATÁRIOS.**

**NÃO MODIFICAR O FLUXO DE ROMANEIOS E CAIXAS.**

**NÃO PUBLICAR SEM TESTES DE REGRESSÃO.**

# 23. ETAPAS DE IMPLEMENTAÇÃO

## Etapa 1 — Diagnóstico

Mapear o fluxo, medir desempenho e identificar gargalos.

## Etapa 2 — Correção do fornecedor em massa

Criar RPC dedicada, ajustar interface e preservar auditoria.

## Etapa 3 — Otimização dos bloqueios

Revisar locks e transações, com testes de concorrência.

## Etapa 4 — Otimização da confirmação PDF

Reestruturar criação de separações e gravação de JSONB.

## Etapa 5 — Otimização da leitura PDF

Eliminar processamento duplicado e adotar concorrência controlada.

## Etapa 6 — UX e recuperação

Implementar progresso real, tratamento de timeout e reconciliação de operações.

## Etapa 7 — Testes

Executar testes funcionais, concorrência, segurança e performance.

## Etapa 8 — Comparação

Apresentar relatório antes/depois.

## Etapa 9 — Homologação

Validar os dois fluxos com dados representativos e usuários autorizados.

## Etapa 10 — Publicação

Implantar de forma controlada, monitorar resultados e manter possibilidade de reversão.

# 24. ENTREGÁVEIS DO CODEX

Apresentar:

1. Diagnóstico inicial de performance.
2. Tempos medidos antes das alterações.
3. Gargalos identificados e evidências.
4. Arquivos alterados.
5. Migrações criadas.
6. Nova rotina de fornecedor em massa.
7. Otimização da importação PDF.
8. Otimização da criação de separações.
9. Revisão dos locks.
10. Tratamento de timeouts.
11. Testes de concorrência.
12. Testes de integridade.
13. Regressão dos 13 PDFs.
14. Resultados da suíte automatizada.
15. Comparativo antes/depois.
16. Evidências de preservação dos dados oficiais.
17. Relatório de implantação.
18. Pendências e limitações.

Não declarar testes, medições ou implantação realizados sem evidência.

---

# 25. INSTRUÇÃO FINAL AO CODEX

Implementar a versão **SMART Mondragon V3.1 — Performance, Estabilidade e Confiabilidade Operacional**.

O objetivo principal é eliminar a lentidão no processamento de múltiplos pedidos PDF e corrigir o carregamento excessivo ou indefinido ao aplicar fornecedores em massa.

Executar primeiro um diagnóstico mensurável da arquitetura atual.

Priorizar a criação de uma RPC específica para atualização de fornecedores, evitando regravar integralmente separações com centenas de itens.

Revisar os bloqueios transacionais PostgreSQL para minimizar esperas desnecessárias entre operações independentes, sem comprometer as proteções documentais.

Otimizar a função de confirmação PDF, substituindo atualizações repetitivas por operações consolidadas por projeto e estação, preservando atomicidade, alocações e controle de saldos.

Eliminar a dupla extração pesada dos documentos e melhorar a experiência de acompanhamento do processamento.

Implementar recuperação segura de operações com resultado incerto, prevenindo duplicidades e alterações indevidas.

Executar os testes automatizados e a regressão dos 13 PDFs originais.

Produzir um relatório quantitativo de desempenho antes e depois das alterações.

**Preservar integralmente os dados oficiais, os controles documentais, as permissões, a auditoria e todos os fluxos operacionais existentes no SMART Mondragon.**

Não publicar a otimização em produção sem validar a integridade dos registros e os resultados dos testes.
