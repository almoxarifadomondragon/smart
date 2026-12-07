# V3.3 — desempenho medido

## Método

Banco PGlite descartável, PostgreSQL 17.5 WASM; Node v24.22.3; Windows; 11th Gen Intel(R) Core(TM) i5-1135G7 @ 2.40GHz; 7.74 GiB RAM. Mesma instância, documentos e parâmetros antes/depois da migração, duas amostras de aquecimento e dez medidas por cenário. Cada medida usa BEGIN/ROLLBACK. Mediana é a média das duas amostras centrais; p95 empírico de dez amostras é o maior valor. Não inclui rede, Gmail, geração de PDF ou tempo de navegador. Não é SLA de produção.

Fixture: quatro documentos, 500 itens PDF, 500 itens manuais, um material confirmado, dois registros de caixa e staging sintético de 521 linhas / oito destinos. A confirmação V3.3 mede a nova RPC com revisão e declaração ativas. Importação mede confirmação do staging, não extração/upload do arquivo.

## Comparativo em milissegundos

| Cenário | Mediana V3.2 | Mediana V3.3 | p95 V3.3 | Variação mediana |
|---|---:|---:|---:|---:|
| box_search | 1.960 | 2.910 | 6.387 | 48.4% |
| box_get | 0.977 | 1.882 | 2.914 | 92.6% |
| binding | 1.772 | 2.278 | 3.778 | 28.6% |
| create | 1.255 | 1.557 | 2.472 | 24.1% |
| confirm | 143.726 | 142.775 | 176.085 | -0.7% |
| close | 3.861 | 4.887 | 5.830 | 26.6% |
| dashboard | 2.490 | 2.344 | 3.233 | -5.9% |
| search | 0.738 | 0.712 | 0.779 | -3.5% |
| pdf_import_521 | 313.541 | 296.471 | 304.094 | -5.4% |
| supplier_500 | 26.064 | 26.130 | 27.406 | 0.3% |
| invoice_500 | 474.775 | 478.513 | 548.483 | 0.8% |
| cancel | — | 3.583 | 4.218 | nova |
| adjustment | — | 3.485 | 4.421 | nova |
| create_bind | — | 3.447 | 4.252 | nova |

## Diferenças que exigem revisão antes da publicação

Pesquisar caixas, consultar conteúdo, vincular, cadastrar e fechar caixa ultrapassaram o limite relativo indicativo de 10% nesta amostra. O custo absoluto adicional é pequeno (aproximadamente 0,3–1,1 ms), mas não foi tratado como aprovação implícita. A especificação V33_SPEC.md, seção 19.2, exige justificativa e aprovação para esse caso. A exceção de desempenho foi aprovada explicitamente pelo usuário em 07/12/2026: “Aprovar e publicar a V3.3”.

A pesquisa passa a resolver vínculos vigentes em projeção indexada. A consulta valida também os destinos dos itens e vínculos históricos. O cadastro serializa a decisão de nomes semelhantes no servidor. Esses controles são necessários para as novas regras de integridade. O primeiro protótipo com funções correlacionadas por linha foi substituído por subconsultas SQL diretas e índices; a pesquisa caiu de cerca de 13 ms para 2,9 ms.

Dashboard, pesquisa de romaneios, confirmação, importação PDF, fornecedor e NF em lote não apresentaram regressão mediana relevante na rodada final. A bancada compartilhada apresentou variação entre rodadas; os valores brutos e o método estão em V33_BENCHMARKS.json.

## Planos e locks

EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) confirmou acesso por physical_box_current_target_idx (destino), physical_box_current_links_pkey (documento/volume) e physical_box_adjustment_history_idx (histórico). Os planos completos estão no JSON, com identificadores exclusivamente sintéticos.

O teste nativo de concorrência usa PostgreSQL 17.11 UTF-8 em cluster local descartável. Foram aprovadas 15 corridas e uma espera de lock observada: lock transactionid, retenção controlada de aproximadamente 124,4 ms e conclusão da operação em aproximadamente 284,6 ms. Esses tempos demonstram a espera e recuperação, não representam duração usual de lock nem um benchmark de produção. Não houve deadlock observado.

## Payloads

As novas escritas enviam UUIDs, revisão/fingerprint, motivo e declarações; não reenviam os itens confirmados. Os snapshots complementares são montados no servidor. Cadastro/vínculo reutiliza internamente o salvamento existente dentro da mesma transação. Corpos HTTP JSON nomeados (UTF-8) foram medidos em V33_PAYLOADS.json: cancelamento 184 bytes; ajuste 411 bytes; cadastro/vínculo 316 bytes; confirmação 235 bytes. Textos máximos com caracteres acentuados também estão registrados. Não se confunde JSON de parâmetros SQL posicionais com corpo HTTP.
