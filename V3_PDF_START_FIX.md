# MONDRAGON SMART V3 — correção de início de separações PDF

Data: 30/11/2026. Repositório: https://github.com/almoxarifadomondragon/smart. Base: 35ae99f01f89cb235443185e6957bf1a8cc674be.

## Causa raiz confirmada

`picking()` já exibia documentos com `import_state = pending/cancelled` em somente leitura, sem `scan-form`, `project` e `station`. Entretanto, `render()` inicializava eventos apenas verificando status draft, propriedade e perfil. Ao consultar uma pendente própria, tentava atribuir `onsubmit` a `null`. O teste anterior usava elementos de formulário fictícios mesmo quando não estavam no HTML, ocultando essa falha; o mock agora retorna null quando o formulário não foi renderizado.

O aviso `Conclua sua separação em andamento antes de iniciar outra.` tem causa diferente: é uma proteção operacional legítima de `public.start_pdf_picking()`, não uma falha do parser nem motivo para remover a trava.

## Correção

- Condição comum de edição exige draft, proprietário, perfil operacional e import_state diferente de pending/cancelled. A tela e a inicialização de eventos seguem essa condição.
- Existência de formulário, campo de bipagem, projeto e estação é conferida antes de associar eventos. A condição de estado é corrigida antes dessas verificações defensivas.
- Tela pendente/cancelada mantém consulta dos dados e não habilita edição. Botão de início só aparece para pending/draft do proprietário ou administrador autorizado a assumir.
- Início busca novamente o documento, consulta o dashboard atual e confirma a separação ativa própria pelo endpoint autorizado do documento.
- Havendo ativa, mostra seu número e o número da pendente com botão **Abrir separação em andamento**. A pendente permanece intacta. O botão revalida o estado; não inicia a nova automaticamente.
- Após concluir a ativa, o operador retorna à pendente e tenta iniciar novamente. O início continua passando exclusivamente pelo RPC existente.
- Se outra aba iniciar uma separação entre a conferência e o RPC, a rejeição do servidor é preservada; o cliente atualiza o estado e orienta sobre a bloqueadora, sem repetir automaticamente o início.
- Propriedade, permissão de Administrador/Operador/Leitor e Assumir Separação preservadas. Falha de consulta interrompe o fluxo, sem gravação alternativa pelo cliente.

Revisão das demais associações em render: configurações, histórico, caixas físicas e importação são inicializados apenas em suas respectivas telas. A vinculação de NF já verifica o contêiner correspondente; agora também fica sob a condição comum de edição. As rotinas de modais e confirmações existentes não foram alteradas.

## Arquivos modificados/criados

- `public/app.js`: única mudança no código de produção.
- `test/multiuser.test.mjs`: DOM simulado estrito, perfis, leitura pendente/cancelada, aviso, acesso à ativa, retorno, estado atualizado e corrida de início.
- `test/pdf-import-database.test.mjs`: prova de igualdade integral da pendente após rejeição; início após conclusão, bipagem BMA/BPZ, confirmação, Leitor bloqueado, Administrador assume e antigo proprietário não edita.
- `scripts/pdf-start-harness.mjs`: ambiente local com aplicação real e todos os RPCs em PostgreSQL descartável, dados sintéticos, identidades example.invalid e envio simulado. Não conecta ao Supabase de produção. Executar `node scripts/pdf-start-harness.mjs`; acessar http://127.0.0.1:4186/ com operator/admin/reader@example.invalid e senha fictícia. Banco é recriado em memória a cada execução.
- Este relatório: `V3_PDF_START_FIX.md`.

Nenhuma migração criada ou executada; nenhuma Edge Function ou política alterada. `public.start_pdf_picking()` e seu bloqueio PostgreSQL permaneceram sem mudanças. Extrator PDF, dados reais, quantidades, fornecedores, metadados e relações documentais não foram modificados por esta correção.

## Testes e evidências

Comando: `node --test --test-isolation=none`.

**116 testes aprovados, 0 falhas, 0 ignorados**, incluindo toda a regressão V3 e os 13 PDFs BPZ reais (521 linhas). Log local ignorado: `tmp/pdf-start-full-suite.log`.

| Cenário solicitado | Evidência |
|---|---|
| Pendentes/canceladas abrem sem erro e sem edição | Testes de renderização com elementos ausentes reais no mock, nos três perfis; navegador com aplicação real |
| Dados importados preservados | Comparação integral do documento antes/depois de início rejeitado; comparação itens/caixas após início; referências e fornecedor visíveis |
| Início sem outra ativa | RPC real em PostgreSQL descartável e navegação pelo botão |
| Bloqueio com outra ativa | RPC real rejeita; UI não envia início quando já identifica bloqueadora |
| Número e acesso à bloqueadora | Aviso #000027 → #000028 e botão exercitados no navegador |
| Concluir, retornar, iniciar | #000027 confirmada e #000028 iniciada depois em homologação local |
| BMA e BPZ após início | Duas leituras estruturadas salvas no navegador e teste SQL correspondente |
| Confirmar romaneio PDF | Confirmação real via RPC no banco descartável; envio de e-mail simulado |
| Administrador, Operador, Leitor | Testes UI e PostgreSQL; assumir reservado ao administrador; leitor sem mutação |
| Concorrência entre abas | Simulação de rejeição do RPC após pré-conferência; pendente permanece igual e aviso atualizado |
| Console sem erros | Captura dev.logs com nível error retornou [] durante todo o fluxo de homologação |

Capturas locais: `tmp/pdf-start-blocked.jpg` e `tmp/pdf-start-confirmed.jpg`. Console: `tmp/pdf-start-console.json`. Esses artefatos mostram **dados sintéticos locais**, não a alteração da separação real #000028. Nenhuma separação real foi iniciada ou confirmada para testar a correção. Nenhum e-mail real foi enviado.

## Orientação operacional

Após a publicação, atualizar o painel e abrir novamente a pendente. Se existir separação própria ativa, usar o botão do aviso, concluir o trabalho real correspondente e retornar à pendente para iniciar explicitamente. Não cancelar ou excluir separações apenas para contornar o bloqueio.

## Publicação concluída

Correção de produção: commit `f4c689b99aefb1215fc1513ed765d2ba2b9a3987`. [GitHub Pages #23](https://github.com/almoxarifadomondragon/smart/actions/runs/46436719022) concluído com sucesso em 29 segundos. O app.js público respondeu HTTP 200 e foi comparado integralmente ao arquivo testado (normalizando CRLF): conteúdo idêntico, SHA-256 `5d5d1b938a00f3f308094e23e917015a8202bc4f43364954e41df66b98865bc6`.

Os cinco arquivos desta entrega foram conferidos no remoto sem divergências. [Abrir painel oficial](https://almoxarifadomondragon.github.io/smart/). Atualizar a página para carregar a correção; a separação real #000028 permanece sob controle operacional do usuário.
