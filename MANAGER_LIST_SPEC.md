# ESPECIFICAÇÃO TÉCNICA PARA CODEX
## MONDRAGON — ALMOXARIFADO SMART V3
### Melhoria da tela Gestores por Projeto / Ordem SAT

**Repositório:** https://github.com/almoxarifadomondragon/smart

**Módulo:** Configurações → Gestores por Projeto / Ordem SAT

**Tipo:** Evolução de interface e usabilidade

**Prioridade:** Média/Alta

**Escopo:** Pesquisa, filtros, ordenação, paginação, indicadores e responsividade.

---

# 1. OBJETIVO

Modernizar a tela de cadastro e consulta de Gestores por Projeto / Ordem SAT, preparando-a para o crescimento da quantidade de projetos cadastrados na Mondragon.

Atualmente, a tela apresenta os registros em uma tabela contínua, sem mecanismos suficientes de pesquisa, filtros e paginação.

Com o crescimento da quantidade de projetos, essa estrutura dificultará localizar responsáveis, consultar e-mails e atualizar cadastros.

A nova interface deverá permitir localizar rapidamente qualquer projeto ou Ordem SAT, visualizar seus gestores, aplicar filtros e navegar entre páginas.

**Não alterar as regras de negócio existentes.**

# 2. ANÁLISE OBRIGATÓRIA DA ARQUITETURA

Antes de modificar o código, analisar a implementação atual.

Identificar:

- Componente de Configurações.
- Renderização da tabela de gestores.
- Funções de consulta ao Supabase.
- Cadastro e edição de gestores.
- Validações de projeto e Ordem SAT.
- Campo de nome do responsável.
- Campo de e-mail.
- Situação ativo/inativo.
- Permissões de Administrador, Operador e Leitor.
- Relacionamento entre gestor e projeto.
- Regras de recuperação dos destinatários do romaneio.
- Testes existentes.

Verificar especialmente:

- `public/administration.js`
- `public/app.js`
- `public/api.js`

Os nomes acima são referências da arquitetura conhecida. Confirmar a localização atual dos componentes.

Não criar novas funções ou tabelas se a estrutura existente puder ser reutilizada.

# 3. NOVA ESTRUTURA DA TELA

Manter o título:

**Gestores por Projeto / Ordem SAT**

Organizar a interface em quatro áreas:

1. Indicadores resumidos.
2. Barra de pesquisa e filtros.
3. Tabela de resultados.
4. Paginação.

A tela deverá continuar utilizando a identidade visual existente do SMART Mondragon.

# 4. INDICADORES SUPERIORES

Adicionar três indicadores compactos:

**Total de projetos cadastrados**

Quantidade total de registros, incluindo projetos e Ordens SAT.

**Gestores ativos**

Quantidade de cadastros com status ativo.

**Ordens SAT**

Quantidade de registros cujo projeto corresponde a uma Ordem SAT.

Os números deverão ser dinâmicos.

Não utilizar valores fixos.

Não alterar os dados existentes para produzir os indicadores.

Se houver filtros aplicados, manter clara a distinção entre total cadastrado e resultados filtrados.

# 5. CAMPO DE PESQUISA

## RF-01 — Pesquisa instantânea

Adicionar um campo acima da tabela:

**Pesquisar projeto, Ordem SAT ou gestor**

Placeholder:

`Digite o projeto, ORDSAT, nome ou e-mail...`

Permitir pesquisar por:

- Código completo do projeto.
- Parte do código do projeto.
- Código da Ordem SAT.
- Parte do código da Ordem SAT.
- Nome do gestor.
- E-mail do gestor.
- Parte do e-mail.

Exemplos:

`26005`

`ORDSAT26024`

`garcia`

`@mondragon-assembly.com`

A pesquisa deverá ignorar diferenças entre letras maiúsculas e minúsculas.

Remover espaços excedentes da consulta.

## RF-02 — Busca sem necessidade de botão

A pesquisa deverá funcionar conforme o usuário digita.

Para consultas remotas, aplicar debounce de aproximadamente 250 a 350 ms.

Evitar uma requisição ao Supabase para cada tecla digitada.

## RF-03 — Pesquisa em todos os cadastros

A pesquisa deverá considerar todos os registros disponíveis, e não apenas os 20 itens apresentados na página atual.

Ao alterar o texto pesquisado, retornar automaticamente à primeira página dos resultados.

Exibir mensagem clara quando não houver correspondências.

# 6. FILTROS

## RF-04 — Filtro por tipo

Adicionar:

**Tipo de cadastro**

Opções:

- Todos.
- Projetos.
- Ordens SAT.

Classificar como Ordem SAT os projetos que utilizam o identificador `ORDSAT` seguido de números.

Projetos numéricos deverão aparecer na categoria Projetos.

Não alterar os códigos armazenados.

## RF-05 — Filtro por situação

Adicionar:

**Situação**

Opções:

- Todos.
- Ativos.
- Inativos.

O padrão inicial deverá ser **Todos**, evitando ocultar registros sem que o usuário perceba.

## RF-06 — Filtros combinados

Permitir aplicar simultaneamente:

- Pesquisa.
- Tipo de projeto.
- Situação.
- Ordenação.

Exemplo:

Pesquisar `260`, filtrar Projetos e situação Ativos.

A tabela deverá retornar somente os registros correspondentes.

## RF-07 — Limpar filtros

Adicionar o botão:

**Limpar filtros**

Ao clicar:

- Limpar pesquisa.
- Restaurar tipo para Todos.
- Restaurar situação para Todos.
- Restaurar ordenação padrão.
- Retornar à primeira página.

Não modificar nenhum cadastro.

# 7. ORDENAÇÃO

## RF-08 — Opções de ordenação

Permitir ordenar por:

- Projeto / Ordem SAT — crescente.
- Projeto / Ordem SAT — decrescente.
- Nome do gestor — A a Z.
- E-mail do gestor — A a Z.
- Data de cadastro — mais recente primeiro, caso o campo exista.

A ordenação padrão deverá priorizar o código do projeto em ordem crescente.

Utilizar ordenação numérica natural para projetos compostos exclusivamente por números, evitando resultados incoerentes em comparações textuais.

A ordenação deverá ser estável, utilizando um identificador único como critério secundário quando houver valores iguais.

Não criar o campo de data apenas para suportar uma opção de ordenação, caso ele não exista e sua inclusão não seja necessária.

# 8. PAGINAÇÃO

## RF-09 — Paginação padrão

Implementar paginação de **20 registros por página**.

Exemplo:

Página 1: registros 1 a 20.

Página 2: registros 21 a 40.

Página 3: registros 41 a 60.

## RF-10 — Quantidade por página

Permitir selecionar:

- 10 registros.
- 20 registros.
- 50 registros.
- 100 registros.

Valor padrão: 20.

Ao alterar a quantidade, retornar à primeira página.

## RF-11 — Controles de navegação

Adicionar:

- Primeira página.
- Página anterior.
- Próxima página.
- Última página.

Exibir:

**Página 2 de 7**

E:

**Exibindo 21–40 de 138 registros**

Desabilitar as ações que não estiverem disponíveis, como Anterior na primeira página.

## RF-12 — Persistência durante a navegação

Ao avançar ou voltar páginas, preservar:

- Pesquisa.
- Filtros.
- Ordenação.
- Quantidade por página.

Quando o usuário editar um cadastro, procurar preservar também sua página atual.

Se a edição alterar os critérios de filtragem, atualizar corretamente os resultados.

Se a página atual deixar de existir após uma alteração, navegar para a última página válida.

# 9. TABELA DE GESTORES

Manter os dados principais:

| Coluna | Informação |
|---|---|
| Projeto / Ordem SAT | Código |
| Responsável | Nome, quando disponível |
| E-mail | E-mail do gestor |
| Situação | Ativo / Inativo |
| Ações | Editar |

O nome do responsável poderá ser apresentado na mesma célula do e-mail, caso isso melhore a organização em telas menores.

Não aumentar desnecessariamente a quantidade de colunas.

## RF-13 — Destaque de Ordem SAT

Quando o código corresponder a uma Ordem SAT, apresentar uma identificação discreta, como:

**ORDSAT26024**

Tipo: SAT

Não usar cores excessivamente chamativas.

## RF-14 — Botão Editar

Manter a edição atual.

Ao clicar:

- Abrir o formulário existente.
- Carregar os dados corretos.
- Permitir alterações conforme as permissões atuais.
- Salvar pelas rotinas existentes.
- Atualizar a tabela após sucesso.

Não modificar a estrutura ou as validações de cadastro.

## RF-15 — Estado vazio

Se não houver registros, apresentar:

**Nenhum gestor encontrado para os filtros selecionados.**

Exibir o botão Limpar filtros.

Não apresentar uma tabela vazia sem explicação.

# 10. RESPONSIVIDADE

## RF-16 — Desktop

Utilizar adequadamente a largura da área principal.

Evitar rolagem horizontal.

Manter cabeçalhos alinhados.

Não permitir sobreposição de e-mails e botões.

## RF-17 — Tablet

A barra de filtros deverá se reorganizar conforme a largura disponível.

Os campos poderão ocupar duas linhas.

Preservar botões com dimensões adequadas para toque.

## RF-18 — Celular

Adaptar a tabela para uma apresentação compacta ou cartões por registro, caso necessário.

Cada registro deverá apresentar:

- Código do projeto.
- Nome do responsável.
- E-mail.
- Situação.
- Botão Editar.

A paginação deverá permanecer acessível.

Não ocultar informações essenciais.

# 11. ESTRATÉGIA DE CONSULTA AO SUPABASE

## RF-19 — Avaliar a implementação atual

Verificar como `getManagers()` recupera os cadastros.

Determinar se a consulta atual:

- Carrega todos os registros.
- Possui limite.
- Utiliza ordenação.
- Utiliza cache.
- É compartilhada com outras funcionalidades.

**A listagem administrativa não poderá comprometer a recuperação dos gestores utilizada na confirmação dos romaneios.**

## RF-20 — Estratégia recomendada

Se o volume for pequeno e a consulta atual recuperar comprovadamente todos os registros, admitir inicialmente paginação e filtros no frontend.

Entretanto, preparar a implementação para crescimento.

Preferencialmente, utilizar paginação no Supabase quando houver aumento significativo de registros ou limite de consulta.

Nesse caso, implementar uma função de listagem administrativa com:

- Pesquisa.
- Filtro por tipo.
- Filtro por situação.
- Ordenação.
- Página.
- Quantidade por página.
- Total de registros.

A consulta deverá retornar somente os registros da página solicitada, além da contagem total.

Não assumir que a primeira resposta de uma consulta sem paginação representa todos os cadastros do banco.

## RF-21 — Separação entre consulta administrativa e regras de envio

Se for criada uma consulta paginada, ela deverá atender à tela administrativa.

Não substituir indevidamente a função utilizada para identificar o gestor responsável durante a confirmação de romaneios.

O envio de e-mails deverá continuar recuperando o gestor correto independentemente da página ou filtro atualmente aberto na interface.

# 12. PERMISSÕES

## RF-22 — Preservação

Manter as permissões atuais.

A inclusão de pesquisa e paginação não poderá permitir que usuários sem autorização acessem ou modifiquem gestores.

Não ampliar permissões de Operador ou Leitor.

Validar permissões também no backend.

# 13. DESEMPENHO E EXPERIÊNCIA

## RF-23 — Carregamento

Apresentar indicador de carregamento quando necessário.

Evitar bloquear toda a aplicação durante uma pesquisa.

## RF-24 — Consultas remotas

Quando utilizar Supabase:

- Aplicar debounce.
- Evitar requisições redundantes.
- Descartar respostas obsoletas.
- Tratar falhas de comunicação.
- Evitar que respostas antigas substituam resultados de uma pesquisa mais recente.

## RF-25 — Feedback

Após edição ou salvamento:

- Exibir mensagem de sucesso.
- Atualizar os resultados.
- Manter filtros.
- Evitar retornar desnecessariamente ao início da tela.

Não informar sucesso antes da confirmação real da gravação.

# 14. TESTES OBRIGATÓRIOS

## 14.1. Pesquisa

Testar:

1. Pesquisa por projeto completo.
2. Pesquisa por parte do projeto.
3. Pesquisa por Ordem SAT.
4. Pesquisa por nome do gestor.
5. Pesquisa por e-mail.
6. Pesquisa sem resultados.
7. Pesquisa com letras maiúsculas e minúsculas.

## 14.2. Filtros

Testar:

1. Todos os projetos.
2. Projetos normais.
3. Ordens SAT.
4. Ativos.
5. Inativos.
6. Filtros combinados.
7. Limpar filtros.

## 14.3. Paginação

Testar:

1. Até 20 registros.
2. Exatamente 20.
3. Mais de 20.
4. Mais de 100.
5. Primeira página.
6. Última página.
7. Página anterior.
8. Próxima página.
9. Alteração da quantidade por página.
10. Pesquisa enquanto estiver na última página.
11. Exclusão ou alteração de registro que reduza o número de páginas.

## 14.4. Cadastro e edição

Testar:

1. Abrir cadastro existente.
2. Editar e-mail.
3. Editar nome do responsável.
4. Alterar status.
5. Salvar.
6. Atualizar a tabela.
7. Preservar filtros quando possível.
8. Rejeitar dados inválidos.
9. Respeitar permissões.

## 14.5. Regressão

Garantir que permaneçam funcionando:

- Cadastro de gestores.
- Cadastro de Ordens SAT.
- Associação entre projeto e gestor.
- Destinatários de romaneios.
- Envio para PCP.
- Envio para Almoxarifado.
- Envio para Elétrica.
- Destinatários adicionais.
- Responsáveis SAT.
- Separações.
- Importação PDF.
- Histórico e auditoria.

# 15. CRITÉRIOS DE ACEITE

A implementação estará concluída quando:

1. O usuário conseguir pesquisar todos os projetos cadastrados.
2. A pesquisa funcionar por projeto, Ordem SAT, nome e e-mail.
3. Os filtros funcionarem de maneira combinada.
4. A ordenação funcionar corretamente.
5. A paginação apresentar 20 registros por padrão.
6. O usuário puder escolher 10, 20, 50 ou 100 registros.
7. A navegação preservar filtros e pesquisa.
8. A tabela funcionar adequadamente em desktop e tablet.
9. A edição continuar funcionando.
10. Nenhuma regra de destinatários for alterada.
11. Nenhuma permissão for ampliada indevidamente.
12. Os testes de regressão forem aprovados.

# 16. RESTRIÇÕES CRÍTICAS

**NÃO EXCLUIR CADASTROS EXISTENTES.**

**NÃO MODIFICAR E-MAILS EXISTENTES.**

**NÃO ALTERAR OS VÍNCULOS ENTRE PROJETOS E GESTORES.**

**NÃO ALTERAR AS REGRAS DE ENVIO DOS ROMANEIOS.**

**NÃO ALTERAR O PROCESSO DE IMPORTAÇÃO PDF.**

**NÃO ALTERAR AS PERMISSÕES EXISTENTES.**

**NÃO CRIAR UMA SEGUNDA BASE DE GESTORES.**

**NÃO MODIFICAR MIGRAÇÕES HISTÓRICAS.**

**NÃO IMPLEMENTAR PAGINAÇÃO QUE OCULTE RESULTADOS DA PESQUISA.**

**NÃO PUBLICAR SEM EXECUTAR TESTES.**

# 17. ENTREGÁVEIS DO CODEX

Apresentar:

1. Diagnóstico da implementação anterior.
2. Arquivos modificados.
3. Componentes criados.
4. Estratégia de consulta utilizada.
5. Resultado dos testes de pesquisa.
6. Resultado dos testes de filtros.
7. Resultado dos testes de paginação.
8. Testes de cadastro e edição.
9. Testes de responsividade.
10. Testes de regressão.
11. Evidência de que os destinatários dos romaneios continuam funcionando.
12. Pendências identificadas.

---

# 18. INSTRUÇÃO FINAL AO CODEX

Implementar a melhoria da tela Gestores por Projeto / Ordem SAT no Almoxarifado SMART Mondragon.

Adicionar pesquisa instantânea, filtros por tipo e situação, ordenação, indicadores e paginação com 20 registros por página.

Permitir selecionar 10, 20, 50 ou 100 registros por página.

Garantir que a pesquisa considere todos os cadastros, não apenas os registros exibidos na página atual.

Preservar filtros e paginação durante a navegação e a edição, sempre que possível.

Utilizar a arquitetura existente, evitando estruturas redundantes.

Não alterar cadastros, permissões ou regras de envio de romaneios.

Executar os testes necessários e apresentar evidências.

**Objetivo final: proporcionar uma tela administrativa moderna, rápida, organizada e preparada para o crescimento dos cadastros de projetos e Ordens SAT da Mondragon, preservando integralmente as funcionalidades existentes.**
