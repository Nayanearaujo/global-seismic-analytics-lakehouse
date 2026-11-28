-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Terremotos por mês e catálogo
-- MAGIC
-- MAGIC A tabela agrega os eventos classificados como `earthquake` na Silver.
-- MAGIC Cada linha representa um mês em UTC e um catálogo de origem.

-- COMMAND ----------

SET TIME ZONE 'UTC';

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS sismos.gold;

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

WITH fontes AS (
    SELECT fonte FROM VALUES ('usgs'), ('emsc') AS f(fonte)
),
silver AS (
    SELECT fonte, COUNT(*) AS total
    FROM sismos.silver.eventos
    WHERE tipo = 'earthquake'
    GROUP BY fonte
),
gold AS (
    SELECT fonte, SUM(terremotos) AS total
    FROM sismos.gold.terremotos_por_mes
    GROUP BY fonte
)
SELECT
    f.fonte,
    s.total AS terremotos_silver,
    g.total AS terremotos_gold,
    CASE WHEN s.total > 0 AND s.total = g.total THEN 'OK' ELSE 'REVISAR' END AS status
FROM fontes AS f
LEFT JOIN silver AS s ON f.fonte = s.fonte
LEFT JOIN gold AS g ON f.fonte = g.fonte
ORDER BY f.fonte;
