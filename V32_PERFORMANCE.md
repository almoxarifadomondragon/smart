# V3.2 — Performance e integridade

Medições de 02/12/2026 em banco descartável. Não representam SLA ou latência de ponta a ponta do Supabase.

## Regressão pareada V3.1 → V3.2

Mesma instância PGlite, mesmos documentos e parâmetros, duas execuções de aquecimento e 20 amostras por fase. Alteração da migração no mesmo banco entre as fases. Rollback isola cada amostra. p95 empírico pela ordem 19 de 20; mediana pela média das ordens 10 e 11.

| Cenário | Antes: mediana (ms) | Depois: mediana (ms) | Depois: p95 empírico (ms) |
|---|---:|---:|---:|
| confirm_521 | 1055,77 | 968,69 | 1552,21 |
| supplier_pdf_500 | 78,25 | 61,98 | 90,70 |
| dashboard | 6,68 | 6,14 | 26,28 |
| search | 2,99 | 2,58 | 4,10 |

As amostras brutas e execuções preliminares estão em V32_BENCHMARKS.json. A máquina Windows é compartilhada e apresentou oscilação de CPU: os valores absolutos desta janela são maiores que a janela V3.1 de 373,7/50,2 ms, inclusive na fase anterior à V3.2. A comparação da mesma janela não mostrou regressão nos quatro cenários. Não se atribui toda variação ao código nem se promete o tempo local em produção. Não houve remoção de trava ou aumento de timeout para obter os resultados.

## Cancelamento

10 amostras após aquecimento por cenário, transação seguida de rollback; payload mínimo, sem items/boxes. Não há tempo de cancel_picking antes da V3.2: a RPC não existia. Não se compara cancelamento individual ao cancelamento de lote, pois são operações distintas.

| Origem | Itens/alocações | Mediana (ms) | p95 empírico (ms) | Parâmetros SQL (bytes) |
|---|---:|---:|---:|---:|
| manual | 0 | 4,50 | 9,35 | 132 |
| manual | 500 | 7,98 | 9,26 | 132 |
| manual | 1000 | 6,63 | 8,74 | 132 |
| PDF | 100 | 7,35 | 11,30 | 132 |
| PDF | 500 | 32,82 | 46,22 | 132 |

Bytes referem-se à representação JSON do array de parâmetros SQL, sem headers HTTP. O frontend transmite um objeto compacto com os cinco parâmetros, sem items/boxes.

Cada conclusão faz um UPDATE mínimo do documento, zero regravações do conteúdo items/boxes e um evento picking.cancel. PDF adiciona um UPDATE por conjunto das alocações próprias. As declarações de quantidade e igualdade de JSON foram verificadas fora do intervalo cronometrado. p95 em 10 amostras coincide com o máximo observado e é uma estimativa de baixa resolução.

## Consultas com histórico cancelado

Cinco documentos sintéticos de 500 itens cada. Antes de cancelar: 2.500 unidades operacionais. Após cancelar: zero unidades/rascunhos ativos, preservando as 2.500 unidades históricas. A consulta de canceladas retorna os cinco documentos e as sugestões de fornecedor não usam os registros cancelados. Cinco amostras após aquecimento.

| Consulta | Antes (ms) | Após cancelar (ms) |
|---|---:|---:|
| get_picking_dashboard | 5,07 | 0,72 |
| search_picking_documents_v3 | 3,90 | 3,95 |

## Concorrência e limites das medições

PostgreSQL nativo 17.11, cluster novo ligado somente a 127.0.0.1:54389, encoding UTF8 e locale C. Cada conexão tem timeout de teste de 15 s; isso não altera os limites de 8 s do projeto oficial. Os testes detectam erro 40P01 como falha e verificam resultados persistidos após as corridas. Manual foi executado enquanto outra sessão mantinha a trava documental; PDF mantém a serialização 20261123. O tempo independente consta no JSON. Não foi medido o tempo interno de lock por statement em produção, CPU por componente ou latência de rede/Storage.

Ambiente PGlite: {"engine":"PostgreSQL 17.5 on aarch64-unknown-linux-gnu, compiled by emcc (Emscripten gcc/clang-like replacement + linker emulating GNU ld) 3.1.74 (1092ec30a3fb1d46b1782ff1b4db5094d3d06ae5), 32-bit","node":"v24.22.3","platform":"win32","cpu":"11th Gen Intel(R) Core(TM) i5-1135G7 @ 2.40GHz","memory_gb":7.740997314453125}

## Reprodução

`node scripts/benchmark-paired-v32.mjs`

`node scripts/benchmark-cancellation-v32.mjs`

`node scripts/benchmark-cancelled-queries-v32.mjs`

`node scripts/concurrency-v32.mjs` — dependências temporárias de PostgreSQL descritas em V31_DELIVERY.md.

`node --test --test-isolation=none`

Todos os scripts usam fixtures locais descartáveis; não aceitam URL de produção.
