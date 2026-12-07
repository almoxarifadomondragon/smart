# V3.3 — contratos e implantação

## RPCs

Todos os novos endpoints exigem membro ativo autenticado. Escritas exigem operador; regularização exige administrador. UUID de operação deve ser novo por intenção, persistido até comprovação do resultado.

| RPC | Parâmetros |
|---|---|
| `cancel_physical_box` | `p_id uuid, p_reason text, p_notes text, p_physical_confirmation boolean, p_operation_id uuid` |
| `get_physical_box_operation` | `p_operation_id uuid` |
| `preview_physical_box_adjustment` | `p_document_id uuid, p_volume_id uuid, p_target_box_id uuid` |
| `adjust_confirmed_physical_box_link` | `p_document_id uuid, p_volume_id uuid, p_target_box_id uuid, p_expected_fingerprint text, p_reason text, p_physical_confirmation boolean, p_operation_id uuid, p_notes text default ''` |
| `get_physical_box_adjustment_history` | `p_document_id uuid` |
| `get_physical_box_links` | `p_document_id uuid` |
| `find_similar_physical_boxes` | `p_project text, p_station text, p_name text` |
| `create_and_bind_physical_box` | `p_document_id uuid, p_volume_id uuid, p_revision bigint, p_box_id uuid, p_name text, p_duplicate_confirmed boolean, p_reason text, p_operation_id uuid, p_bind boolean default true` |
| `acknowledge_unbound_volumes` | `p_id uuid, p_revision bigint, p_confirmed boolean` |
| `finalize_picking_v33` | `p_id uuid, p_revision bigint, p_additional jsonb, p_exception_reason text, p_expected text, p_material_eletrico boolean, p_unbound_ack boolean` |

Operações persistidas retornam `state: completed` e `operation_id`. A consulta retorna `state: unknown` quando não existe resultado comprovado para esse ator. Não interpretar `unknown` como falha confirmada nem gerar outra intenção automaticamente.

A prévia de regularização contém documento, volume, itens/unidades, vínculo original, anterior/vigente, destino, revisão e fingerprint. A confirmação revalida tudo sob locks. Histórico retorna snapshots complementares; consulta de vínculos retorna `original_box_id`, `current_box_id`, código/status atual, `adjustment_id` e revisão, sem modificar o romaneio.

`P4093` indica revisão/fingerprint alterado; reabrir e conferir novamente. `P4227` exige declaração para volumes sem vínculo. `P4228` exige decisão explícita diante de cadastro semelhante. Erros de autorização não podem ser tratados como uma consulta vazia bem-sucedida.

## Sequência de implantação

1. Confirmar repositório e projeto oficiais e comparar HEAD remoto. Nunca instalar em outro projeto para contornar indisponibilidade.
2. Capturar backup privado atualizado, catálogo, grants, políticas, índices, sequências e funções afetadas. Testar restauração somente em instância descartável.
3. Executar regressão completa, concorrência nativa e benchmark pareado. Resolver falhas e eventuais exceções de performance antes de publicar.
4. Aplicar a migração inteira, sem separar os blocos. Uma falha deve resultar em rollback integral. Conferir objetos, ACL/RLS e igualdade das linhas preexistentes.
5. Publicar todos os módulos frontend V3.3 em um único commit de interface. `app.js` e `administration.js` devem importar exatamente a mesma URL de `api.js?v=3.3.20261207`.
6. Conferir os arquivos servidos pelo GitHub Pages e a conclusão do workflow. Não confundir commit remoto com implantação terminada.
7. Só após verificar a interface V3.3, ativar a declaração no projeto oficial:

```sql
begin;
update smart_private.physical_management_settings set enforce_unbound=true where id;
commit;
```

8. Validar somente leituras e catálogo em produção. As operações do caso #000095 dependem de conferência física e autorização operacional específica.

A configuração começa com a exigência desligada para compatibilidade durante a troca de frontend/backend. O frontend novo sempre coleta e envia a declaração/revisão. Após a ativação, a ausência de declaração é rejeitada também pelas entradas legadas de confirmação.

## Rollback que preserva operações legítimas

Antes do commit da migração, qualquer erro aborta a transação inteira. Após a publicação e uso legítimo, não restaurar a base por cima dos dados em uso e não remover tabelas, cancelamentos, ajustes ou projeções.

Se necessário conter um defeito, revogar temporariamente o EXECUTE das novas mutações afetadas e publicar uma correção V3.3 mantendo os leitores de vínculos vigentes. Preservar consultas de histórico e comprovantes. Não voltar ao frontend V3.2 nem às consultas antigas que ignoram o vínculo vigente. Não reativar caixas canceladas e não reabrir romaneios/entregas.

Uma restauração de desastre exige preservar avanços de sequências e operações posteriores ao backup, além dos serviços Auth/Storage/Vault não incluídos no backup lógico das tabelas de aplicação. Não executar a ferramenta local de restauração contra uma URL de produção; ela aceita somente a fixture descartável.

## Homologação do caso real

Consultar #000095 e confirmar 26011/31300, uma unidade e volume sem caixa física. O responsável deve identificar fisicamente CX-000013 ou CX-000014. O administrador abre **Vínculos físicos e regularizações**, escolhe o volume completo, confere o destino, informa motivo e confirma a conferência física. Depois verifica uma unidade na caixa vigente e emite o comprovante complementar.

CX-000012 pertence à estação 31400 e deve ser rejeitada. A outra caixa só poderá ser cancelada após conferência e validação integral de elegibilidade; não existe limpeza automática.
