-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 04 · Camada Gold (mensal, magnitude e região)
-- MAGIC
-- MAGIC As três tabelas agregam os eventos classificados como `earthquake` na Silver.
-- MAGIC Cada catálogo mantém seu próprio denominador e sua convenção regional.

-- COMMAND ----------

SET TIME ZONE 'UTC';

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS sismos.gold;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 1 · Terremotos por mês e catálogo

-- COMMAND ----------

CREATE OR REPLACE TABLE sismos.gold.terremotos_por_mes
USING DELTA
COMMENT 'Contagem de terremotos, magnitude média e máxima e total M5+ por mês UTC e catálogo.'
AS
SELECT
    CAST(DATE_TRUNC('MONTH', evento_em) AS DATE) AS mes,
    fonte,
    COUNT(*) AS terremotos,
    AVG(magnitude) AS magnitude_media,
    MAX(magnitude) AS magnitude_maxima,
    COUNT_IF(magnitude >= 5) AS m5_ou_mais
FROM sismos.silver.eventos
WHERE tipo = 'earthquake'
GROUP BY CAST(DATE_TRUNC('MONTH', evento_em) AS DATE), fonte;

-- COMMAND ----------

SELECT
    mes,
    SUM(terremotos) FILTER (WHERE fonte = 'usgs') AS usgs,
    SUM(terremotos) FILTER (WHERE fonte = 'emsc') AS emsc,
    SUM(m5_ou_mais) FILTER (WHERE fonte = 'usgs') AS usgs_m5,
    SUM(m5_ou_mais) FILTER (WHERE fonte = 'emsc') AS emsc_m5
FROM sismos.gold.terremotos_por_mes
GROUP BY mes
ORDER BY mes;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 2 · Distribuição por grau de magnitude (Gutenberg-Richter)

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
-- MAGIC ## 3 · Terremotos por região

-- COMMAND ----------

CREATE OR REPLACE TABLE sismos.gold.terremotos_por_regiao
USING DELTA
COMMENT 'Terremotos por rótulo regional e catálogo, com total, M5+, magnitude máxima e profundidade média em km. USGS usa o fim de place; EMSC preserva a região Flinn-Engdahl.'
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
-- MAGIC ## 4 · Conferência conjunta das três Gold com a Silver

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
