# ESPECIFICAÇÃO TÉCNICA CONSOLIDADA — CODEX
## MONDRAGON — ALMOXARIFADO SMART
### Evolução V3 — Fornecedores, BMA/BPZ/BP, Ordens SAT e Importação Inteligente de Pedidos

**Repositório:** https://github.com/almoxarifadomondragon/smart  
**Prioridade:** Alta  
**Tipo:** Evolução funcional e correção de regras de negócio  
**Escopo:** Importação PDF, bipagem, separações, cadastros, romaneios, e-mails, banco de dados, rastreabilidade e testes.

---

# 1. OBJETIVO GERAL

Evoluir o Almoxarifado SMART Mondragon para atender integralmente às novas necessidades operacionais identificadas pelos usuários.

A implementação deverá contemplar:

1. Incluir o fornecedor nos romaneios PDF e nos e-mails.
2. Extrair automaticamente o fornecedor dos pedidos PDF.
3. Permitir informar fornecedores manualmente em separações por QR Code ou digitação.
4. Permitir preenchimento de fornecedor individualmente ou em lote, de forma semelhante à Nota Fiscal.
5. Preservar os códigos BMA e BPZ.
6. Extrair também o código BP presente em `RefFab` nas etiquetas de peças usinadas.
7. Preservar referências de fabricação de materiais BMA.
8. Reconhecer novos prefixos de pedidos, independentemente das iniciais do comprador.
9. Implementar suporte completo às Ordens SAT.
10. Permitir cadastrar responsáveis por Ordens SAT.
11. Validar os destinatários antes do envio de romaneios SAT.
12. Melhorar a reconciliação dos dados das etiquetas com os pedidos.
13. Preservar linhas comerciais divididas entre diversos destinos.
14. Garantir que os novos recursos funcionem tanto por importação PDF quanto por bipagem.
15. Preservar todos os recursos existentes.

**PRINCÍPIO FUNDAMENTAL: Não reconstruir o sistema. Evoluir a arquitetura atual reutilizando suas funções, componentes e regras de negócio.**

# 2. ANÁLISE PRÉVIA OBRIGATÓRIA

Antes de implementar, inspecionar a versão atual da branch principal e verificar as migrações efetivamente aplicadas no banco.

Analisar especialmente:

- `public/pdf-orders.js`
- `public/pdf-import-view.js`
- `public/domain.js`
- `public/app.js`
- `public/warehouse.js`
- `public/administration.js`
- `public/api.js`
- Edge Function `import-pdf-order`
- Funções de criação e atualização de separações.
- Funções de confirmação dos romaneios.
- Funções de envio por Gmail.
- Estrutura PostgreSQL e políticas RLS.
- Triggers de proteção documental.
- Estruturas `pdf_import_batches`, `pdf_import_files`, `pdf_order_lines` e `pdf_order_allocations`.
- Cadastro de gestores por projeto.
- Cadastro de destinatários fixos.
- Edição em lote de notas fiscais.
- Histórico e auditoria.

As referências acima são pontos conhecidos da arquitetura anterior. Confirmar sua existência e implementação atual antes de modificar.

Mapear quais informações já são persistidas e quais estão disponíveis apenas durante a leitura dos PDFs.

**Não criar campos ou tabelas redundantes sem necessidade.**

# 3. PEDIDOS PDF DE REFERÊNCIA

Utilizar os seis novos PDFs fornecidos:

1. `EZ22109 - BP26010 BP26011 ORDSAT26024 - FESTO.pdf`
2. `VH21347 - BP26005 - MAK(2).pdf`
3. `VH21353 - BP26005 - MAK(2).pdf`
4. `VH21715 - BP25024 - MAK(2).pdf`
5. `EZ22102 - BP26005 - MECTROL.pdf`
6. `YD22037 - ORDSAT26024 BP26010 - MECTROL.pdf`

Utilizar também os 13 pedidos BPZ anteriores como base de regressão.

## 3.1. Particularidades dos novos documentos

**EZ22109 — FESTO**

Contém materiais BMA, vários projetos/estações e destinos ORDSAT26024 e ORDSAT26030.

**VH21347 — MAK**

Contém peças BPZ e referências BP em `RefFab`.

**VH21353 — MAK**

Contém diferentes destinos, códigos BPZ e referências BP.

**VH21715 — MAK**

Comprova que o código BP pode indicar um desenho com estação diferente do destino operacional.

**EZ22102 — MECTROL**

Contém materiais BMA e referências comerciais de fabricante em `RefFab`.

**YD22037 — MECTROL**

Contém pedido iniciado por YD, materiais BMA, diversas estações e ORDSAT26024. Algumas linhas comerciais possuem quantidades divididas entre diferentes destinos.

Esses casos deverão ser tratados como cenários obrigatórios de homologação.

# 4. PADRÃO OFICIAL DOS NÚMEROS DE PEDIDO

Todos os pedidos da Mondragon seguem a estrutura:

**Duas letras iniciais do comprador + sequencial numérico do sistema.**

Exemplos:

- EZ22109
- EZ22102
- VH21347
- VH21353
- YD22037

A validação não poderá estar limitada aos prefixos VH e EZ.

## RF-01 — Reconhecimento do pedido

Utilizar como regra básica:

```regex
^[A-Z]{2}[0-9]+$
```

Definir limites máximos de tamanho compatíveis com o banco e as necessidades do sistema.

O número do pedido deverá ser extraído do conteúdo do PDF.

**Não utilizar o nome do arquivo como fonte obrigatória do número do pedido.**

O nome do arquivo poderá ser qualquer texto.

Exemplos válidos:

- Pedido EZ22109.pdf
- FESTO_Novembro.pdf
- Compra de materiais 2026.pdf
- Documento.pdf

Se o conteúdo possuir um pedido válido, o nome do arquivo não deverá impedir a leitura.

## RF-02 — Metadados do pedido

Preservar:

- Número completo do pedido.
- Prefixo do comprador.
- Sequencial numérico.
- Nome do comprador, quando disponível.
- Data do pedido.
- Fornecedor.
- Código do fornecedor.

Exemplo:

Pedido completo: EZ22109  
Prefixo: EZ  
Sequencial: 22109  
Comprador: ELZIMAR SALHEB OLIVEIRA

O nome do comprador deve ser extraído do cabeçalho, não inferido exclusivamente pelas iniciais.

## RF-03 — Compatibilidade frontend/backend

Aplicar a nova validação em:

- Extrator PDF.
- Validação de staging.
- Edge Function.
- Funções PostgreSQL de importação.
- Conferência.
- Confirmação.
- Controle de duplicidades.
- Histórico de pedidos.

Não corrigir somente o frontend.

Preservar o identificador completo do pedido em toda a rastreabilidade.

Não remover suas duas letras durante a persistência.

Quando a interface atual utilizar somente o número sequencial por convenção, manter a exibição antiga apenas onde necessário, preservando o identificador completo em campo próprio.

# 5. IDENTIFICAÇÃO UNIVERSAL DOS MATERIAIS

## RF-04 — Códigos BMA e BPZ

Continuar aceitando:

`BMA` + 7 números

`BPZ` + 7 números

Validação:

```regex
^(BMA|BPZ)[0-9]{7}$
```

Ambos deverão continuar funcionando por:

- QR Code.
- Scanner.
- Digitação manual.
- Importação PDF.

Nenhuma modalidade deverá ser bloqueada exclusivamente pelo prefixo do material.

## RF-05 — Diferença entre código do material e RefFab

O sistema deverá diferenciar:

**Código do material**

Identificação BMA ou BPZ.

**Referência de fabricação**

Conteúdo do campo `RefFab`.

**Código BP**

Referência de desenho BP quando identificada, geralmente em peças usinadas BPZ.

Exemplo real:

Pedido: VH21353

Art: BPZ0043229  
RefFab: BP26005-31100-007  
Dest: 26005-31100

O sistema deverá registrar:

Código: BPZ0043229  
Referência de fabricação: BP26005-31100-007  
Código BP: BP26005-31100-007

**Não substituir BPZ pelo código BP.**

## RF-06 — Materiais BMA

Para materiais BMA, o campo RefFab poderá conter um código de fabricante.

Exemplo:

Pedido: EZ22102

Código: BMA0000705  
RefFab: MGN12-CZ-FC  
Fabricante: HIWIN

Registrar:

Código: BMA0000705  
Referência de fabricação: MGN12-CZ-FC  
Código BP: vazio

Não classificar automaticamente qualquer referência de fabricação como desenho BP.

# 6. LEITURA DAS ETIQUETAS DOS PEDIDOS

Nas últimas páginas dos PDFs estão presentes etiquetas contendo QR Codes e informações estruturadas.

Campos identificados:

- `RefFab`
- `Ord`
- `Art` ou `Cod Art`
- `Dest`
- `QTY`

## RF-07 — Extrair os campos das etiquetas

Para cada etiqueta, identificar:

| Campo | Informação |
|---|---|
| RefFab | Referência de fabricação |
| Ord | Pedido e linha |
| Art / Cod Art | BMA ou BPZ |
| Dest | Projeto/estação ou Ordem SAT |
| QTY | Quantidade |

Preservar os valores originais.

Não limitar a captura de RefFab a códigos que começam com BP.

## RF-08 — Associar etiqueta à linha correta

Utilizar prioritariamente:

- Número do pedido.
- Referência L.
- Código BMA/BPZ.
- Destino.
- Quantidade.

A associação deverá considerar a posição das etiquetas nas páginas, pois existem várias etiquetas por folha.

Não misturar campos de etiquetas adjacentes.

O motor deverá trabalhar com os blocos individuais de cada etiqueta.

## RF-09 — Reconciliação

Comparar as informações extraídas da tabela do pedido com as etiquetas.

Verificar:

1. Pedido.
2. Referência L.
3. Código do material.
4. Destino.
5. Quantidade.
6. Referência de fabricação ou desenho.

Se houver divergência, apresentar pendência na tela de conferência.

Não escolher silenciosamente um valor contraditório.

O usuário autorizado poderá corrigir dados mediante as regras existentes e justificativa quando aplicável.

## RF-10 — Não duplicar itens

As etiquetas representam as mesmas linhas de distribuição presentes no pedido.

**Não criar uma segunda linha de material simplesmente porque foi encontrada uma etiqueta correspondente.**

Utilizar as etiquetas como enriquecimento e conferência dos registros.

# 7. ORDENS SAT — MONTAGEM EM CAMPO

## Contexto

Ordens SAT são utilizadas para materiais destinados a projetos já finalizados que se encontram em montagem em campo.

Nos pedidos analisados aparecem:

- ORDSAT26024
- ORDSAT26030

Essas ordens precisam ser tratadas como destinos válidos no SMART.

## RF-11 — Reconhecimento automático de SAT

Quando o campo Dest apresentar um identificador ORDSAT, o sistema deverá interpretar:

Exemplo:

`ORDSAT26024`

Projeto: ORDSAT26024  
Estação: 0  
Tipo de destino: SAT

Usar identificação normalizada em letras maiúsculas.

O sistema não poderá converter ORDSAT26024 em projeto 26024.

Também não poderá criar uma estação fictícia diferente de 0.

## RF-12 — Validação do destino

Destinos normais:

Projeto numérico.  
Estação numérica.

Destinos SAT:

Projeto com padrão `ORDSAT` seguido de números.  
Estação obrigatoriamente igual a `0`.

Exemplos:

| Projeto | Estação | Válido |
|---|---|---|
| 26005 | 31050 | Sim |
| 26010 | 31300 | Sim |
| ORDSAT26024 | 0 | Sim |
| ORDSAT26030 | 0 | Sim |
| ORDSAT26024 | 31300 | Não |
| ORDSAT26024 | vazio | Não |

Normalizar a estação SAT para `0` durante a leitura.

Não exigir que o documento original informe explicitamente o número 0.

## RF-13 — Agrupamento

Manter a regra:

**Uma separação por projeto + estação.**

Exemplos:

26010 / 31300 → uma separação.

26010 / 31400 → outra separação.

ORDSAT26024 / 0 → outra separação.

ORDSAT26030 / 0 → outra separação.

Não misturar duas Ordens SAT diferentes.

Não misturar materiais SAT com materiais de projeto normal.

## RF-14 — SAT na bipagem

A mesma regra deverá funcionar na leitura por QR Code e na digitação manual.

Se o QR Code informar:

`Dest: ORDSAT26024`

O sistema deverá interpretar:

Projeto = ORDSAT26024  
Estação = 0

Preservar todos os formatos existentes de QR Code.

Se necessário, criar adaptadores compatíveis para os novos formatos reais das etiquetas.

# 8. CADASTRO DE RESPONSÁVEIS POR ORDEM SAT

## RF-15 — Reutilizar Gestores por Projeto

Aproveitar o cadastro atual de gestores por projeto.

Permitir cadastrar:

Projeto: ORDSAT26024  
Responsável: nome do gestor  
E-mail: endereço cadastrado

A lista de gestores deverá continuar funcionando para projetos normais.

Não criar uma tabela paralela exclusivamente para SAT, salvo se houver incompatibilidade comprovada.

## RF-16 — ORDSAT sem responsável

Permitir criar e executar a separação mesmo que a Ordem SAT ainda não possua gestor cadastrado.

Antes do envio do romaneio, verificar se existe pelo menos um responsável de destino válido.

Quando não houver, permitir que o usuário autorizado informe um e-mail no processo de revisão.

Apresentar:

**Responsável pela Ordem SAT**

Campo de e-mail.

Opção de adicionar destinatários conforme as regras existentes.

Exibir também o código da ORDSAT.

## RF-17 — Validação antes do envio

Quando não houver responsável previamente cadastrado e nenhum destinatário SAT tiver sido informado, impedir o envio até que essa situação seja resolvida.

Mensagem sugerida:

"Esta Ordem SAT não possui responsável cadastrado. Informe o e-mail do destinatário antes de enviar o romaneio."

Preservar o fluxo atual de confirmação do romaneio, evitando deixar documentos parcialmente confirmados.

Se existir uma exceção administrativa já implementada, preservá-la mediante autorização explícita e auditoria.

## RF-18 — Histórico dos destinatários

Registrar os endereços utilizados no envio.

Alterações futuras no cadastro do gestor não deverão modificar retroativamente o histórico do romaneio.

Reenvios deverão respeitar as regras e os snapshots de destinatários já implementados.

# 9. IDENTIFICAÇÃO DO FORNECEDOR NOS PDFs

## RF-19 — Extração automática

Identificar no cabeçalho:

- Código do fornecedor.
- Razão social do fornecedor.

Exemplos reais:

| Pedido | Código | Fornecedor |
|---|---|---|
| EZ22109 | 80110 | FESTO BRASIL LTDA |
| EZ22102 | 80794 | MECTROL DO BRASIL COMERCIAL LTDA |
| YD22037 | 80794 | MECTROL DO BRASIL COMERCIAL LTDA |
| VH21347 | 26521 | MONDRAGON ASSEMBLY KUNSHAN CO., LTD |
| VH21353 | 26521 | MONDRAGON ASSEMBLY KUNSHAN CO., LTD |
| VH21715 | 26521 | MONDRAGON ASSEMBLY KUNSHAN CO., LTD |

Não utilizar o nome do arquivo para determinar o fornecedor.

Não confundir o comprador da Mondragon com o fornecedor.

## RF-20 — Extração confiável

Aprimorar a captura do cabeçalho.

Preservar corretamente nomes de fornecedores com mais de uma linha.

Evitar incluir no nome:

- Endereço.
- Telefone.
- CNPJ.
- Dados da Mondragon.
- Nome do comprador.
- Informações de pagamento.

Se a leitura não for confiável, indicar pendência ou permitir conferência.

## RF-21 — Persistência

O fornecedor deve ficar associado ao pedido e acessível por cada item importado.

Armazenar o código e a razão social, quando disponíveis.

Não depender exclusivamente de um campo de fornecedor no cabeçalho da separação.

A mesma separação poderá conter itens de fornecedores diferentes.

# 10. FORNECEDOR OPCIONAL NA BIPAGEM E DIGITAÇÃO MANUAL

## Contexto

Os QR Codes utilizados na operação não necessariamente possuem o nome do fornecedor.

Portanto, nas separações por bipagem ou digitação manual, o operador deverá conseguir informar o fornecedor.

## RF-22 — Campo Fornecedor

Adicionar aos itens de separação o campo:

**Fornecedor**

Preenchimento opcional.

Aceitar materiais BMA e BPZ.

Não bloquear o registro de itens caso o fornecedor esteja em branco.

## RF-23 — Preenchimento individual

Permitir editar o fornecedor de cada item, respeitando as permissões atuais.

Exemplo:

BMA0000705  
Fornecedor: MECTROL DO BRASIL COMERCIAL LTDA

BPZ0043229  
Fornecedor: MONDRAGON ASSEMBLY KUNSHAN CO., LTD

Caso não preenchido:

Fornecedor: Não informado

## RF-24 — Preenchimento em lote

Reutilizar o padrão operacional já existente para edição de Nota Fiscal.

Permitir:

1. Selecionar todos os itens.
2. Selecionar itens específicos.
3. Informar o fornecedor.
4. Aplicar aos selecionados.
5. Aplicar somente aos itens sem fornecedor.
6. Substituir fornecedores existentes, com confirmação.

Não sobrescrever dados silenciosamente.

Exibir quantos itens serão alterados.

Aplicar as mudanças exclusivamente aos itens selecionados.

## RF-25 — Sugestões inteligentes

Ao digitar fornecedor, sugerir nomes já utilizados.

Preferencialmente, utilizar cadastro ou lista padronizada com:

- Código do fornecedor.
- Razão social.
- Nome de exibição, quando necessário.

Permitir utilizar um novo fornecedor quando não existir na lista, conforme as permissões existentes.

Evitar criar duplicidades por pequenas diferenças de escrita.

Exemplo:

"Mectrol"

"MECTROL Brasil"

"MECTROL DO BRASIL COMERCIAL LTDA"

Quando for possível comprovar que se trata da mesma empresa, preferir o cadastro padronizado.

Não unir fornecedores diferentes apenas por semelhança textual.

## RF-26 — Independência da Nota Fiscal

O campo Fornecedor não poderá ser vinculado automaticamente ao preenchimento da Nota Fiscal.

Alterar a NF não deve modificar o fornecedor.

Alterar o fornecedor não deve modificar a NF.

Apenas reutilizar o padrão visual e funcional da edição em lote.

## RF-27 — Auditoria

Registrar alterações de fornecedor realizadas após a criação dos itens, conforme a infraestrutura de auditoria existente.

Preservar:

- Usuário.
- Data/hora.
- Item.
- Valor anterior.
- Valor novo.
- Origem da alteração.

# 11. FORNECEDOR NO ROMANEIO PDF

## RF-28 — Exibição obrigatória do campo

Incluir a identificação do fornecedor no romaneio PDF.

Para itens com fornecedor identificado, exibir sua razão social.

Para itens sem fornecedor:

**Não informado**

Não inventar fornecedores a partir de outros materiais.

## RF-29 — Vários fornecedores

Uma mesma separação pode conter materiais de diferentes fornecedores.

O romaneio deverá representar corretamente essa situação.

Opções aceitáveis:

- Agrupar visualmente os itens por fornecedor.
- Acrescentar coluna Fornecedor.
- Exibir fornecedor no detalhamento de cada item.

Preferir a solução que preserve melhor a legibilidade do layout existente.

Se houver somente um fornecedor, poderá ser apresentado no cabeçalho.

Se houver vários, indicar:

**Fornecedores: Diversos**

e detalhar a origem de cada material.

## RF-30 — Referência BP

Nos itens BPZ que possuírem código BP, apresentar essa informação de forma complementar.

Exemplo:

Código: BPZ0043229  
Ref. fabricação / BP: BP26005-31100-007

Não substituir o código BMA/BPZ usado atualmente no romaneio.

Manter descrição, quantidade, pedido, linha, nota fiscal e demais dados.

# 12. FORNECEDOR NO E-MAIL DO ROMANEIO

## RF-31 — Corpo do e-mail

Acrescentar o fornecedor no conteúdo do e-mail, preservando a estrutura atualmente utilizada.

Se houver apenas um fornecedor:

**Fornecedor: MECTROL DO BRASIL COMERCIAL LTDA**

Se houver vários:

**Fornecedores: Diversos**

Apresentar os nomes individualmente, preferencialmente agrupados por pedido ou material.

Não apresentar apenas um fornecedor quando houver vários.

## RF-32 — Anexo PDF

O romaneio PDF enviado por e-mail deverá conter as mesmas informações de fornecedores presentes na versão baixada pelo usuário.

Não gerar versões inconsistentes do mesmo documento.

## RF-33 — Preservar os destinatários

Não modificar a lógica existente de:

- PCP.
- Almoxarifado.
- Gestor do projeto.
- Elétrica.
- Destinatários adicionais.
- Responsável SAT.
- Reenvio de romaneios.

O checkbox Material Elétrico deverá continuar funcionando normalmente.

A nova informação de fornecedor não deverá alterar automaticamente os destinatários.

# 13. ESTRUTURA DE DADOS RECOMENDADA

O Codex deverá adaptar a estrutura ao banco atual.

Campos lógicos sugeridos:

| Campo | Finalidade |
|---|---|
| `code` | BMA/BPZ |
| `manufacturer_reference` | RefFab |
| `drawing_code` | Código BP, quando aplicável |
| `supplier_code` | Código do fornecedor |
| `supplier_name` | Razão social |
| `source_order` | Pedido completo |
| `source_line` | Referência L |
| `order_sequence` | Linha comercial |
| `project` | Projeto ou ORDSAT |
| `station` | Estação |
| `destination_type` | PROJECT/SAT |
| `description` | Descrição |
| `qty` | Quantidade |
| `source` | PDF/QR/Manual |

Manter os campos existentes, adicionando somente os metadados necessários.

## RF-34 — Histórico documental

Não sobrescrever informações extraídas originalmente dos PDFs.

Quando houver correções, preservar:

- Valor original.
- Valor corrigido.
- Usuário responsável.
- Justificativa, quando necessária.
- Data/hora.

## RF-35 — Identidade das linhas

A estrutura deverá diferenciar:

1. Pedido.
2. Linha comercial.
3. Referência L.
4. Código do material.
5. Destino.

Um pedido pode conter uma linha comercial com diversos destinos.

A identidade de controle das alocações deverá preservar essas distribuições individuais.

# 14. QUANTIDADES DIVIDIDAS ENTRE DESTINOS

## RF-36 — Não perder distribuições

Exemplo real:

Pedido YD22037.

Material BMA0000497.

Quantidade comercial total: 27 peças.

Distribuição:

- Projeto 26010 / Estação 31300: 4.
- Projeto 26010 / Estação 31100: 4.
- Projeto 26010 / Estação 31400: 16.
- ORDSAT26024 / Estação 0: 3.

Total: 27.

O sistema deverá reconhecer as quatro distribuições, preservando sua vinculação à mesma linha comercial.

## RF-37 — Continuação entre páginas

Algumas linhas comerciais começam em uma página e continuam na seguinte.

O extrator deverá manter o contexto do material e da linha comercial até encontrar o próximo item.

Não descartar distribuições que aparecem no início de uma página sem repetição do código BMA/BPZ.

## RF-38 — Conferência de quantidades

Validar:

**Soma das distribuições = quantidade total da linha comercial.**

Se houver divergência, apresentar pendência.

Não confirmar automaticamente uma importação incompleta.

Na importação parcial, controlar o saldo por distribuição documental, preservando o limite total da linha comercial.

# 15. IMPORTAÇÃO INTELIGENTE DE DOCUMENTOS

## RF-39 — Flexibilidade documental

O sistema deverá suportar:

- Diferentes nomes de arquivo.
- Diferentes iniciais de compradores.
- Diferentes fornecedores.
- Pedidos com um projeto.
- Pedidos com vários projetos.
- Pedidos com estações diferentes.
- Pedidos com Ordens SAT.
- Pedidos BMA.
- Pedidos BPZ.
- Pedidos com BMA e BPZ, quando o layout permitir.
- Referências de fabricantes.
- Referências técnicas BP.

Não restringir documentos pelo nome do arquivo.

## RF-40 — Adaptadores de layout

Utilizar um parser comum para os campos conceituais e adaptadores para variações efetivamente identificadas nos documentos.

Evitar criar uma expressão regular única e excessivamente permissiva.

A leitura deverá ser flexível, porém validada.

Preservar a extração existente dos 13 PDFs anteriores.

## RF-41 — Extração local e servidor

Aplicar as novas regras consistentemente no frontend e no processamento de backend.

Não permitir que o navegador aceite um documento que será rejeitado pelo PostgreSQL devido a regras antigas.

Atualizar validações e testes de forma coordenada.

# 16. CONFERÊNCIA ANTES DA IMPORTAÇÃO

## RF-42 — Exibir campos adicionais

Na tela de conferência, acrescentar acesso às seguintes informações:

- Fornecedor.
- Código BMA/BPZ.
- RefFab.
- Código BP.
- Projeto.
- Estação.
- Tipo SAT/Projeto.
- Pedido.
- Linha comercial.
- Referência L.
- Quantidade.

Preservar a interface compacta já implementada.

Não transformar todas as colunas em campos editáveis permanentes.

Utilizar o painel de detalhes para informações secundárias.

## RF-43 — Edição segura

Permitir corrigir campos autorizados.

Registrar justificativa para alterações críticas.

Não permitir mudanças que ultrapassem saldos documentais ou violem vínculos de itens importados.

## RF-44 — Resumo

Antes de confirmar, apresentar separações agrupadas por:

**Projeto + estação**

Exibir claramente as Ordens SAT.

Exemplo:

ORDSAT26024 — Estação 0.

O resumo deverá considerar somente os itens selecionados.

# 17. QR CODE E BIPAGEM

## RF-45 — Preservar leitor atual

Não modificar indevidamente os formatos já reconhecidos.

Continuar aceitando BMA e BPZ.

## RF-46 — Etiquetas reais

Investigar o conteúdo real dos QR Codes dos documentos anexados.

Verificar se incluem RefFab, fornecedor ou apenas os campos operacionais.

Não assumir que todo texto visível na etiqueta está codificado no QR.

## RF-47 — Enriquecimento

Quando o QR não possuir fornecedor ou RefFab:

- Não inventar informações.
- Permitir preenchimento autorizado.
- Quando existir vínculo documental inequívoco, utilizar os metadados já armazenados.
- Não associar automaticamente a um pedido com base somente no código BMA/BPZ quando houver múltiplas correspondências possíveis.

# 18. PROTEÇÕES POSTGRESQL

## RF-48 — Migrações incrementais

Criar novas migrações com timestamp.

Não editar migrações antigas já aplicadas.

Não excluir dados.

Não remover triggers de proteção documental.

## RF-49 — Atualizar validações de destino

Permitir:

Projeto numérico + estação numérica.

ORDSAT + estação 0.

Rejeitar combinações inválidas.

Aplicar as mesmas regras em funções de importação, criação de separações, edição, agrupamento e romaneios.

## RF-50 — Preservar alocações PDF

Manter imutáveis, salvo fluxo administrativo autorizado:

- Código.
- Pedido.
- Referência documental.
- Origem PDF.
- Alocação.
- Quantidade máxima.
- Projeto.
- Estação.

Os metadados adicionais não poderão permitir burlar essas proteções.

## RF-51 — Prevenção de duplicidades

Preservar:

- Hash do PDF.
- Identidade documental.
- Saldo importável.
- Controle de importação parcial.
- Idempotência.
- Auditoria.

Não duplicar linhas por causa das etiquetas.

Não confundir diferentes distribuições L da mesma linha comercial.

# 19. ROMANEIOS E HISTÓRICO

## RF-52 — Dados completos

O romaneio deverá conservar:

- Identificação da separação.
- Projeto.
- Estação.
- Código BMA/BPZ.
- Referência BP, quando disponível.
- Descrição.
- Quantidade.
- Pedido.
- Linha.
- Fornecedor.
- Nota Fiscal.
- Caixa física.
- Data/hora.
- Almoxarife.

## RF-53 — Histórico

Adicionar consulta e filtros, quando pertinente, por:

- Fornecedor.
- Código BMA/BPZ.
- RefFab/BP.
- Pedido.
- ORDSAT.
- Projeto.
- Estação.

Preservar registros anteriores.

Não alterar silenciosamente documentos confirmados.

# 20. USABILIDADE

## RF-54 — Interface moderna e operacional

Preservar a identidade visual do SMART.

Evitar telas excessivamente carregadas.

Priorizar:

- Leitura rápida.
- Campos proporcionais.
- Preenchimento em lote.
- Filtros combinados.
- Pesquisa inteligente.
- Painéis de edição.
- Ausência de sobreposição.
- Responsividade.
- Feedback claro.
- Proteção contra cliques repetidos.

Os novos campos deverão melhorar a experiência sem tornar a operação de bipagem mais lenta.

# 21. TESTES OBRIGATÓRIOS

## 21.1. Extração dos documentos

Executar testes com os seis PDFs novos.

Validar:

- Pedido.
- Fornecedor.
- Código do fornecedor.
- Comprador.
- BMA/BPZ.
- RefFab.
- BP.
- Descrição.
- Quantidade.
- Projeto.
- Estação.
- ORDSAT.
- Referência L.
- Linha comercial.
- Etiquetas.

## 21.2. Testes específicos

**EZ22109**

- Reconhecer FESTO.
- Reconhecer ORDSAT26024.
- Reconhecer ORDSAT26030.
- Aplicar estação 0 às SAT.
- Preservar referências de fabricante.

**YD22037**

- Aceitar prefixo YD.
- Reconhecer MECTROL.
- Preservar a distribuição do BMA0000497 em quatro destinos.
- Não perder linhas que continuam em outra página.
- Reconhecer ORDSAT26024.

**EZ22102**

- Reconhecer BMA0000705 e BMA0013614.
- Reconhecer MECTROL.
- Preservar RefFab comercial.
- Não criar código BP inexistente.

**VH21347, VH21353 e VH21715**

- Reconhecer BPZ.
- Extrair BP de RefFab.
- Preservar destino verdadeiro.
- Não deduzir estação pelo código BP.
- Não duplicar itens das etiquetas.

## 21.3. Regressão dos 13 PDFs anteriores

Resultados de referência:

- 13 arquivos.
- 13 pedidos.
- 521 linhas.
- 1.888 peças.
- 2 projetos.
- 8 agrupamentos.

Não aceitar divergências de dados introduzidas pelas novas alterações.

Comparar linha por linha, não somente os totais.

## 21.4. Testes de fornecedor manual

Testar:

1. BPZ bipado sem fornecedor.
2. BMA bipado sem fornecedor.
3. Fornecedor individual.
4. Fornecedor aplicado a todos.
5. Fornecedor aplicado somente aos selecionados.
6. Aplicar somente a campos vazios.
7. Substituição com confirmação.
8. Preservação após salvar.
9. Auditoria.
10. Edição autorizada.
11. Tentativa de edição pelo Leitor.
12. Separação com fornecedores diferentes.

## 21.5. Testes SAT

Testar:

- Importação ORDSAT.
- Bipagem ORDSAT.
- Digitação manual.
- Estação 0.
- Agrupamento.
- Cadastro de gestor.
- SAT sem gestor.
- Inclusão de e-mail na revisão.
- Confirmação.
- Envio.
- Reenvio.
- Histórico.

## 21.6. Testes de romaneio

Testar:

- Fornecedor único.
- Múltiplos fornecedores.
- Fornecedor não informado.
- BP + BPZ.
- BMA com RefFab comercial.
- Romaneio SAT.
- PDF baixado.
- PDF enviado por e-mail.
- Corpo do e-mail.
- Destinatários fixos.
- Gestores.
- Checkbox Material Elétrico.
- Reenvio.
- Histórico de destinatários.

# 22. CRITÉRIOS DE ACEITE

A implementação estará concluída quando:

1. Todos os prefixos válidos de compradores forem reconhecidos.
2. O nome do PDF não limitar a leitura.
3. O fornecedor for corretamente extraído.
4. BMA e BPZ continuarem funcionando.
5. RefFab e BP forem preservados.
6. ORDSAT for reconhecida corretamente.
7. SAT utilizar estação 0.
8. Os gestores SAT puderem ser cadastrados.
9. A revisão exigir destinatário SAT válido antes do envio.
10. O fornecedor puder ser informado manualmente.
11. O fornecedor puder ser aplicado individualmente ou em lote.
12. Os romaneios PDF apresentarem os fornecedores.
13. Os e-mails apresentarem os fornecedores.
14. Romaneios com vários fornecedores permanecerem corretos.
15. As quantidades distribuídas entre destinos forem preservadas.
16. As etiquetas não provocarem duplicidades.
17. Os 13 PDFs anteriores continuarem funcionando.
18. Nenhuma funcionalidade existente apresentar regressões.

# 23. IMPLEMENTAÇÃO EM ETAPAS

**Etapa 1 — Diagnóstico**

Mapear código atual, banco e dependências.

**Etapa 2 — Modelo de dados**

Preparar migrações incrementais e campos necessários.

**Etapa 3 — Extrator**

Implementar fornecedores, novos prefixos, RefFab, BP, SAT e distribuições múltiplas.

**Etapa 4 — Validação documental**

Reconciliar pedidos e etiquetas.

**Etapa 5 — Interface**

Atualizar conferência, edição e pesquisa.

**Etapa 6 — Separações**

Implementar fornecedor opcional e edição em lote.

**Etapa 7 — Romaneios**

Incluir fornecedor, BP e destinatários SAT.

**Etapa 8 — Testes**

Executar testes automatizados e regressões.

**Etapa 9 — Homologação**

Validar com documentos reais e usuários autorizados.

**Etapa 10 — Publicação**

Publicar somente após aprovação dos testes e verificação das migrações.

# 24. RESTRIÇÕES CRÍTICAS

**NÃO EXCLUIR DADOS EXISTENTES.**

**NÃO MODIFICAR MIGRAÇÕES HISTÓRICAS APLICADAS.**

**NÃO ELIMINAR A LEITURA QR CODE.**

**NÃO SUBSTITUIR BMA/BPZ PELO CÓDIGO BP.**

**NÃO DEDUZIR DESTINO PELO CÓDIGO BP.**

**NÃO TRANSFORMAR ORDSAT EM PROJETO NUMÉRICO.**

**NÃO MISTURAR ORDENS SAT DISTINTAS.**

**NÃO DUPLICAR ITENS DAS ETIQUETAS.**

**NÃO PERDER DISTRIBUIÇÕES DE QUANTIDADE.**

**NÃO INVENTAR FORNECEDORES OU REFERÊNCIAS.**

**NÃO TORNAR O FORNECEDOR OBRIGATÓRIO NA BIPAGEM.**

**NÃO ALTERAR A NOTA FISCAL AO EDITAR FORNECEDOR.**

**NÃO ALTERAR DOCUMENTOS CONFIRMADOS SILENCIOSAMENTE.**

**NÃO REMOVER PROTEÇÕES DE ALOCAÇÕES PDF.**

**NÃO ALTERAR PERMISSÕES INDEVIDAMENTE.**

**NÃO CRIAR UM SEGUNDO SERVIÇO DE ROMANEIOS OU E-MAILS.**

**NÃO PUBLICAR EM PRODUÇÃO SEM TESTES.**

# 25. ENTREGÁVEIS OBRIGATÓRIOS DO CODEX

Ao finalizar, apresentar:

1. Diagnóstico da arquitetura anterior.
2. Arquivos modificados.
3. Migrações criadas.
4. Alterações do extrator.
5. Validações de BMA/BPZ/BP.
6. Implementação das Ordens SAT.
7. Regras de fornecedor.
8. Correções dos romaneios.
9. Resultados dos seis PDFs novos.
10. Regressão dos 13 PDFs anteriores.
11. Testes de QR Code.
12. Testes de fornecedores em lote.
13. Testes de envio de e-mails.
14. Testes de segurança.
15. Pendências identificadas.
16. Instruções de implantação.

Não declarar testes aprovados sem executá-los.

---

# INSTRUÇÃO FINAL AO CODEX

Implementar integralmente esta evolução do Almoxarifado SMART Mondragon.

A prioridade é ampliar a rastreabilidade dos materiais por meio de fornecedores, códigos BP/BPZ, referências de fabricação, pedidos de compra e Ordens SAT, sem comprometer o sistema já operacional.

Inspecionar previamente o repositório e o banco atual.

Preservar os fluxos de leitura QR Code, separações, caixas físicas, romaneios, notas fiscais, destinatários, comprovantes, usuários, permissões e auditoria.

Utilizar os seis PDFs novos para validar as regras de fornecedores, códigos BP, pedidos com prefixos variáveis e Ordens SAT.

Utilizar os 13 PDFs anteriores como referência de regressão.

Priorizar código organizado, migrações seguras, consistência entre frontend e PostgreSQL, rastreabilidade, proteção contra duplicidades e experiência operacional simples.

Executar testes antes de publicar.

**O SMART deve permitir que BMA e BPZ sejam separados por QR Code, digitação ou PDF, preservando a identificação correta do material, fabricante, fornecedor, pedido e destino, inclusive quando o destino for uma Ordem SAT.**
