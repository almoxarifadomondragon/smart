# V3.1 — Comparativo de desempenho

02/12/2026. Medições de escrita exclusivamente locais. Linha de base: commit d313e5517ed69fb8358414a75abb3ed6a4d06cea.

| Operação sintética | Antes (ms) | Depois (ms) | Redução |
|---|---:|---:|---:|
| Confirmar PDF / 20 linhas | 99.8 | 41.7 | 58.3% |
| Confirmar PDF / 142 linhas | 509.8 | 152.8 | 70.0% |
| Confirmar PDF / 521 linhas | 6214.8 | 373.7 | 94.0% |
| Fornecedor manual / 10 linhas | 29.8 | 4.2 | 85.8% |
| Fornecedor manual / 20 linhas | 47.6 | 3.6 | 92.3% |
| Fornecedor manual / 50 linhas | 105.0 | 5.5 | 94.8% |
| Fornecedor manual / 100 linhas | 288.7 | 7.4 | 97.4% |
| Fornecedor manual / 250 linhas | 1296.3 | 13.6 | 99.0% |
| Fornecedor manual / 500 linhas | 2699.0 | 24.2 | 99.1% |
| Fornecedor manual / 1000 linhas | 6124.0 | 45.8 | 99.3% |

As confirmações usam linhas sintéticas e até oito destinos. Números incluem chamada local de RPC, resposta e triggers; não representam rede/Storage/Edge hospedados. Cinco repetições após aquecimento por cenário, mesma máquina e engine. A máquina também é usada pelo usuário, portanto não foi eliminada toda variabilidade. P95 empírico e amostras completas em V31_BENCHMARKS.json; com n=5 o p95 é o máximo observado e não uma estimativa robusta de cauda.

## PDFs reais

Os 13 PDFs originais em Downloads foram reprocessados. As 521 linhas preservaram todos os hashes do fixture; 1.888 peças, dois projetos e oito destinos. O ensaio do modelo antigo/novo comparou também o JSON completo por linha, incluindo fornecedor e RefFab. Nenhuma alteração do parser.

Modelo local de leitura: duas extrações por arquivo (antes) versus preflight e uma extração (depois). Medianas 3063.1 → 1462.6 ms; redução 52.2%. Mede extração local, não latência de rede/Edge. No navegador, os 13 arquivos produziram a mesma prévia e oito separações no banco descartável.

## Fornecedor em itens PDF

100 itens: 392.3 → 13.1 ms; payload 66346 → 211 bytes.

500 itens: 1829.1 → 50.2 ms; payload 333146 → 211 bytes.

1000 itens: 6738.3 → 90.0 ms; payload 666649 → 211 bytes.

## Concorrência e limite

PostgreSQL 17.11 descartável em 127.0.0.1. Aprovados: fornecedor independente com trava global e outro documento retidos; importação em paralelo ao fornecedor; conflito de mesma revisão; importações com linhas coincidentes; importações independentes; bipagem concorrente a fornecedor em documentos diferentes.

O ensaio funcional final de 5.000 linhas criou oito separações e preservou 5.000 itens em 5.73 s (n=1), com statement_timeout de 8 s igual ao papel authenticated do projeto oficial. Nenhum timeout de produção foi aumentado. Versões intermediárias excederam 15 s; foram corrigidas a leitura repetida do JSON completo e a concatenação cumulativa de JSONB. O resultado final não usa o orçamento intermediário de 60 s. Não há p95 para n=1.

## Métricas oficiais e limites da comparação

Foi consultado pg_stat_statements existente, sem ativar logs adicionais: amostras agregadas de rotinas relacionadas tiveram médias entre 9,77 e 76,23 ms e máximos entre 58,22 e 95,05 ms nas entradas retornadas. Não constituem benchmark de lotes grandes e não descartam lentidão, pois falhas/timeouts podem não estar representados. A fotografia de pg_stat_activity não mostrou espera de lock ativa; não mede esperas passadas. CPU/memória e separação interna de tempo de triggers/JSONB/auditoria não foram isoladas. Nenhum EXPLAIN ANALYZE de escrita foi executado em produção.

A Edge registra por arquivo tempos de hash/lookup, extração/validação, upload e staging, sem tokens/conteúdo. Não foram enviados PDFs de teste ao projeto oficial para medir essas etapas; os tempos hospedados permanecem pendentes de observação operacional. O cenário de seis PDFs novos/142 linhas foi representado por linhas sintéticas, pois esses seis originais não foram fornecidos nesta solicitação. Requisições de escrita de fornecedor continuam únicas por operação; a nova confirmação da visualização consulta o documento atual depois da gravação, sem repetir a escrita. A fila tem concorrência configurável internamente, inicialmente dois arquivos.
