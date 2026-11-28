-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Distribuição de terremotos por magnitude e região
-- MAGIC
-- MAGIC As agregações usam os eventos classificados como `earthquake` na Silver.
-- MAGIC Cada catálogo tem seu próprio denominador e sua própria convenção de nomes regionais.

-- COMMAND ----------

CREATE OR REPLACE TABLE sismos.gold.terremotos_por_magnitude
USING DELTA
COMMENT 'Terremotos por grau inteiro de magnitude e catálogo, com percentual sobre o total da fonte.'
AS
WITH por_grau AS (
    SELECT fonte, FLOOR(magnitude) AS grau_magnitude, COUNT(*) AS terremotos
    FROM sismos.silver.eventos
    WHERE tipo = 'earthquake'
    GROUP BY fonte, FLOOR(magnitude)
)
SELECT
    fonte,
    grau_magnitude,
    terremotos,
    CAST(ROUND(100.0 * terremotos / SUM(terremotos) OVER (PARTITION BY fonte), 2)
        AS DECIMAL(5, 2)) AS percentual_na_fonte
FROM por_grau;

-- COMMAND ----------

CREATE OR REPLACE TABLE sismos.gold.terremotos_por_regiao
USING DELTA
COMMENT 'Terremotos por rótulo regional e catálogo, com total, M5+, magnitude máxima e profundidade média em km.'
AS
WITH rotulos AS (
    SELECT
        fonte,
        CASE
            WHEN fonte = 'usgs' THEN REGEXP_REPLACE(
                TRIM(ELEMENT_AT(SPLIT(lugar, ','), -1)),
                '^[0-9]{4} +| +Earthquake$',
                ''
            )
            ELSE TRIM(lugar)
        END AS rotulo,
        magnitude,
        profundidade_km
    FROM sismos.silver.eventos
    WHERE tipo = 'earthquake'
),
eventos AS (
    SELECT
        fonte,
        COALESCE(NULLIF(TRIM(rotulo), ''), 'Sem região informada') AS regiao,
        magnitude,
        profundidade_km
    FROM rotulos
)
SELECT
    fonte,
    regiao,
    COUNT(*) AS terremotos,
    COUNT_IF(magnitude >= 5) AS m5_ou_mais,
    MAX(magnitude) AS magnitude_maxima,
    ROUND(AVG(profundidade_km), 1) AS profundidade_media_km
FROM eventos
GROUP BY fonte, regiao;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Prova 1 · Distribuição por magnitude
-- MAGIC
-- MAGIC Na linha do grau 5, a razão divide a contagem do grau 4 pela do grau 5.
-- MAGIC A leitura de Gutenberg–Richter usa transições consecutivas. O corte em 2,5 cobre apenas parte do grau 2.

-- COMMAND ----------

WITH distribuicao AS (
    SELECT
        fonte, grau_magnitude, terremotos, percentual_na_fonte,
        LAG(grau_magnitude) OVER (PARTITION BY fonte ORDER BY grau_magnitude) AS grau_anterior,
        LAG(terremotos) OVER (PARTITION BY fonte ORDER BY grau_magnitude) AS total_anterior
    FROM sismos.gold.terremotos_por_magnitude
    WHERE grau_magnitude IS NOT NULL
),
comparacao AS (
    SELECT
        fonte, grau_magnitude, terremotos, percentual_na_fonte,
        CASE WHEN grau_anterior = grau_magnitude - 1
             THEN ROUND(1.0 * total_anterior / terremotos, 2)
        END AS razao_grau_inferior
    FROM distribuicao
)
SELECT
    grau_magnitude AS grau,
    MAX(terremotos) FILTER (WHERE fonte = 'usgs') AS usgs,
    MAX(percentual_na_fonte) FILTER (WHERE fonte = 'usgs') AS usgs_pct,
    MAX(razao_grau_inferior) FILTER (WHERE fonte = 'usgs') AS usgs_razao,
    MAX(terremotos) FILTER (WHERE fonte = 'emsc') AS emsc,
    MAX(percentual_na_fonte) FILTER (WHERE fonte = 'emsc') AS emsc_pct,
    MAX(razao_grau_inferior) FILTER (WHERE fonte = 'emsc') AS emsc_razao
FROM comparacao
GROUP BY grau_magnitude
ORDER BY grau DESC;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Prova 2 · Regiões com mais terremotos M5+
-- MAGIC
-- MAGIC No USGS, a região é o último trecho de `lugar`, com limpeza do ano e do sufixo de eventos nomeados.
-- MAGIC No EMSC, o rótulo Flinn-Engdahl é preservado por inteiro. O ranking é calculado dentro de cada catálogo.

-- COMMAND ----------

WITH ranking AS (
    SELECT
        fonte, regiao, terremotos, m5_ou_mais, magnitude_maxima, profundidade_media_km,
        ROW_NUMBER() OVER (
            PARTITION BY fonte
            ORDER BY m5_ou_mais DESC, magnitude_maxima DESC, regiao
        ) AS posicao
    FROM sismos.gold.terremotos_por_regiao
    WHERE m5_ou_mais > 0
)
SELECT fonte, posicao, regiao, terremotos, m5_ou_mais, magnitude_maxima, profundidade_media_km
FROM ranking
WHERE posicao <= 5
ORDER BY fonte, posicao;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Prova 3 · Reconciliação com a Silver
-- MAGIC
-- MAGIC As três Gold devem preservar o total de terremotos da Silver por catálogo.
-- MAGIC A tolerância da soma dos percentuais considera o arredondamento de cada grau a duas casas.

-- COMMAND ----------

WITH fontes AS (
    SELECT fonte FROM VALUES ('usgs'), ('emsc') AS f(fonte)
),
silver AS (
    SELECT fonte, COUNT(*) AS total
    FROM sismos.silver.eventos
    WHERE tipo = 'earthquake'
    GROUP BY fonte
),
mensal AS (
    SELECT fonte, SUM(terremotos) AS total
    FROM sismos.gold.terremotos_por_mes
    GROUP BY fonte
),
magnitude AS (
    SELECT fonte, SUM(terremotos) AS total, SUM(percentual_na_fonte) AS soma_pct, COUNT(*) AS graus
    FROM sismos.gold.terremotos_por_magnitude
    GROUP BY fonte
),
regiao AS (
    SELECT fonte, SUM(terremotos) AS total
    FROM sismos.gold.terremotos_por_regiao
    GROUP BY fonte
)
SELECT
    f.fonte,
    s.total AS silver,
    m.total AS gold_mes,
    g.total AS gold_magnitude,
    r.total AS gold_regiao,
    g.soma_pct AS soma_percentuais,
    CASE
        WHEN s.total > 0 AND s.total = m.total AND s.total = g.total AND s.total = r.total
         AND ABS(g.soma_pct - 100.00) <= 0.005 * g.graus
        THEN 'OK' ELSE 'REVISAR'
    END AS status
FROM fontes AS f
LEFT JOIN silver AS s ON f.fonte = s.fonte
LEFT JOIN mensal AS m ON f.fonte = m.fonte
LEFT JOIN magnitude AS g ON f.fonte = g.fonte
LEFT JOIN regiao AS r ON f.fonte = r.fonte
ORDER BY f.fonte;
