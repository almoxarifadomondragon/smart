# Entrega — Gestores por Projeto / Ordem SAT

Implementação de 30/11/2026 para almoxarifadomondragon/smart. Supabase oficial qrcpprvxjgcnlxyushsg: nenhuma alteração de esquema, política ou registro real.

## Diagnóstico e solução
A tabela anterior era contínua e a consulta REST única não comprovava recuperação completa. Agora getManagers percorre lotes ordenados por UUID, com cursor exclusivo, até resposta vazia, inclusive quando o limite do servidor é inferior ao solicitado. Falhas rejeitam a consulta inteira. A lista completa permanece disponível à conferência de destinatários.

A pesquisa local considera projeto, SAT, nome e e-mail em todos os cadastros, ignora caixa, acentos e espaços excedentes. Filtros de tipo e situação combinam-se com ordenação natural estável. Indicadores globais não dependem dos filtros. Paginação padrão 20, opções 10/20/50/100 e quatro controles. Edição conserva estado e ajusta página quando necessário. Resultados vazios oferecem limpeza. Em celular as linhas viram cartões.

## Arquivos
- public/manager-list.js: estado, pesquisa, filtros, ordenação, paginação e eventos delegados.
- public/administration.js: integração com formulário existente e estado de navegação persistente.
- public/api.js: recuperação completa, mantendo o contrato de array compartilhado.
- public/style.css: estilos limitados ao componente.
- test/manager-list.test.mjs: sete testes com até 137 registros sintéticos.
- test/confirmation-review.test.mjs: injeta a nova dependência no contexto VM existente; preserva cenários de destinatários.
- scripts/manager-list-harness.mjs: homologação local sem escrita de produção.
- MANAGER_LIST_SPEC.md: especificação recebida.

## Validação
Suíte completa: 123 testes aprovados, zero falhas, zero ignorados (node --test --test-isolation=none). Inclui regressão de destinatários, concorrência, perfis, PDF, caixas e romaneios. Teste REST recuperou 137 registros com respostas limitadas a 17; falha intermediária e cursor repetido rejeitaram lista parcial. Pesquisa, filtros, totais, limites de página, ordenação e preservação da coleção original cobertos.

Navegador: pesquisa João Garcia encontrou cadastro 121 fora da página inicial; filtros SAT + inativos retornaram sete; edição pelo botão da página 7 carregou o registro correto e salvou mantendo a página. Operador pesquisou sem botões de edição. Console sem erros nas verificações. Larguras reais 390 e 768 sem transbordamento horizontal. Evidências locais ignoradas no Git: tmp/manager-list-desktop.jpg e tmp/manager-list-mobile.jpg.

As regras PostgreSQL de gravação por administrador, destinatários congelados e revisão permanecem intactas. Nenhum e-mail de produção foi enviado para testar esta melhoria; a evidência de destinatários é a regressão automatizada, sem alterar contatos reais. Leitor mantém a restrição existente de acesso às configurações.

## Limites
Filtragem local é adequada ao volume atual. A recuperação completa evita resultados ocultos pelo limite REST, mas não cria snapshot transacional entre requisições concorrentes. Cadastros legados fora dos padrões numérico/ORDSAT permanecem em Todos. Para crescimento muito elevado, avaliar consulta administrativa no servidor sem alterar o carregamento compartilhado utilizado na confirmação.

Nenhuma pendência funcional identificada nos cenários exercitados. Publicação deve ser verificada pelo workflow Pages e comparação dos arquivos servidos com a versão testada.
