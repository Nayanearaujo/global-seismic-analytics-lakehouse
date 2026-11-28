# Validação da camada Gold

Execução de 28/11/2026 no Databricks, sobre os eventos de 2025 classificados como `earthquake` na Silver. [Notebook SQL](../notebooks/05_gold_desafio.sql) · [Execução no Databricks](https://dbc-45143533-298c.cloud.databricks.com/editor/notebooks/2225713549787712?o=7474645586750804)

## Distribuição por magnitude

A razão de cada linha divide a contagem do grau imediatamente inferior pela contagem do grau atual. Os percentuais usam o total do respectivo catálogo.

| Grau | USGS | USGS % | Razão USGS | EMSC | EMSC % | Razão EMSC |
|---:|---:|---:|---:|---:|---:|---:|
| 8 | 1 | 0,00 | 15,00 | 1 | 0,00 | 14,00 |
| 7 | 15 | 0,05 | 8,60 | 14 | 0,02 | 9,50 |
| 6 | 129 | 0,44 | 15,38 | 133 | 0,17 | 15,03 |
| 5 | 1.984 | 6,83 | 8,15 | 1.999 | 2,52 | 7,76 |
| 4 | 16.173 | 55,64 | 0,27 | 15.515 | 19,55 | 2,40 |
| 3 | 4.374 | 15,05 | 1,46 | 37.283 | 46,97 | 0,66 |
| 2 | 6.393 | 21,99 |  | 24.433 | 30,78 |  |

Nos dois catálogos, o padrão aproximado de Gutenberg–Richter aparece a partir do grau 4. Nas transições de 5 para 4, 6 para 5 e 7 para 6, cada grau a menos traz de 7,76 a 15,38 vezes mais registros. A faixa de grau 8 tem apenas um evento por catálogo, então sua razão é sensível a poucos registros. Na transição de 4 para 3, o USGS cai para 0,27 e o EMSC cresce por um fator de 2,40. Cobertura e critérios de catalogação podem contribuir para essa diferença. A faixa 2 é parcial, pois o corte começa em 2,5.

## Regiões com mais eventos M5+

No USGS, a região é o último trecho do campo `lugar`, com limpeza do ano e do sufixo de eventos nomeados. No EMSC, o rótulo Flinn-Engdahl é preservado por inteiro. O ranking é calculado dentro de cada catálogo, pois eles usam convenções geográficas diferentes.

| Fonte | Posição | Região | Total | M5+ | Magnitude máxima | Profundidade média (km) |
|---|---:|---|---:|---:|---:|---:|
| EMSC | 1 | OFF EAST COAST OF KAMCHATKA | 1.658 | 287 | 8,8 | 25,9 |
| EMSC | 2 | KURIL ISLANDS | 566 | 85 | 6,8 | 56,9 |
| EMSC | 3 | SOUTH SANDWICH ISLANDS REGION | 202 | 71 | 6,1 | 46,2 |
| EMSC | 4 | NEAR EAST COAST OF KAMCHATKA | 369 | 57 | 7,8 | 51,6 |
| EMSC | 5 | EAST OF KURIL ISLANDS | 296 | 57 | 6,2 | 19,1 |
| USGS | 1 | Russia | 4.096 | 510 | 8,8 | 32,4 |
| USGS | 2 | Indonesia | 1.431 | 144 | 6,7 | 76,9 |
| USGS | 3 | Japan | 1.075 | 128 | 7,6 | 47,3 |
| USGS | 4 | Papua New Guinea | 866 | 123 | 6,9 | 50,8 |
| USGS | 5 | Philippines | 798 | 91 | 7,4 | 64,5 |

## Reconciliação com a Silver

| Fonte | Silver filtrada | Gold mensal | Gold magnitude | Gold região | Soma dos percentuais | Status |
|---|---:|---:|---:|---:|---:|---|
| EMSC | 79.378 | 79.378 | 79.378 | 79.378 | 100,01% | OK |
| USGS | 29.069 | 29.069 | 29.069 | 29.069 | 100,00% | OK |

A diferença de 0,01 ponto percentual no EMSC vem do arredondamento de cada faixa a duas casas e ficou dentro da tolerância da consulta.
