# Databricks notebook source
# MAGIC %md
# MAGIC # 02 · Ingestão da camada Bronze (USGS e EMSC)
# MAGIC Extrai os arquivos mensais em UTC (quando `extrair = sim`) e faz a carga incremental via Auto Loader na camada Bronze.
# MAGIC
# MAGIC Parâmetros aceitos via widget ou Job:
# MAGIC - `fonte`: `usgs` ou `emsc` (definido por task no Job)
# MAGIC - `ano`: ano de referência para extração (definido no nível do Job)
# MAGIC - `extrair`: `sim` para baixar da API ou `nao` para carregar apenas os arquivos já salvos na Landing

# COMMAND ----------

import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import requests

SOURCES = {
    "usgs": ("https://earthquake.usgs.gov/fdsnws/event/1", "terremotos", "geojson", "terremotos_raw"),
    "emsc": ("https://www.seismicportal.eu/fdsnws/event/1", "emsc", "json", "emsc_raw"),
}
LANDING = Path("/Volumes/sismos/bronze/landing")
MIN_MAGNITUDE = 2.5

# COMMAND ----------

def month_filters(year, month):
    start = datetime(year, month, 1, tzinfo=timezone.utc)
    next_month = (start.replace(day=28) + timedelta(days=4)).replace(day=1)
    end = next_month - timedelta(milliseconds=1)
    return {
        "starttime": start.isoformat(timespec="milliseconds"),
        "endtime": end.isoformat(timespec="milliseconds"),
        "minmagnitude": MIN_MAGNITUDE,
        "orderby": "time-asc",
    }


def fetch_month(session, source, year, month):
    api, _, response_format, _ = SOURCES[source]
    params = {**month_filters(year, month), "format": response_format}
    count_response = session.get(f"{api}/count", params=params, timeout=60)
    count_response.raise_for_status()
    count = count_response.json()
    expected = count["count"]
    maximum = count.get("maxAllowed")
    if maximum is not None and expected > maximum:
        raise ValueError(f"{expected} eventos excedem o limite de {maximum} por consulta")

    response = session.get(f"{api}/query", params=params, timeout=60)
    response.raise_for_status()
    payload = response.json()
    if (
        payload.get("type") != "FeatureCollection"
        or not isinstance(payload.get("features"), list)
        or len(payload["features"]) != expected
        or payload.get("metadata", {}).get("count", expected) != expected
    ):
        raise ValueError(f"GeoJSON inconsistente com os {expected} eventos do /count")
    return response.content, expected


def extract_year(source, year):
    _, folder, _, _ = SOURCES[source]
    failures = []
    with requests.Session() as session:
        for month in range(1, 13):
            period = f"{year}-{month:02d}"
            path = LANDING / folder / f"ano={year}" / f"mes={month:02d}.geojson"
            try:
                body, expected = fetch_month(session, source, year, month)
                if path.exists():
                    if json.loads(path.read_bytes())["features"] != json.loads(body)["features"]:
                        raise ValueError(f"O arquivo histórico em {path} diverge da API")
                else:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(body)
                print(f"{period}: {expected} eventos conferidos")
            except (requests.RequestException, OSError, ValueError, KeyError, TypeError) as error:
                failures.append(f"{period}: {error}")

    if failures:
        raise RuntimeError("Extração incompleta:\n" + "\n".join(failures))


def load_bronze(source):
    _, folder, _, table = SOURCES[source]
    landing = f"/Volumes/sismos/bronze/landing/{folder}"
    checkpoint = f"/Volumes/sismos/bronze/checkpoints/{table}"
    target = f"sismos.bronze.{table}"
    before = spark.table(target).count() if spark.catalog.tableExists(target) else 0

    documents = (
        spark.readStream.format("cloudFiles")
        .option("cloudFiles.format", "json")
        .option("cloudFiles.schemaLocation", f"{checkpoint}/_schema")
        .option("cloudFiles.partitionColumns", "ano")
        .option("cloudFiles.inferColumnTypes", "true")
        .option("multiLine", "true")
        .option("mode", "FAILFAST")
        .load(landing)
        .selectExpr("*", "_metadata.file_path AS _source_file", "current_timestamp() AS _ingested_at")
    )
    query = (
        documents.writeStream.format("delta")
        .outputMode("append")
        .option("checkpointLocation", checkpoint)
        .trigger(availableNow=True)
        .toTable(target)
    )
    query.awaitTermination()
    print(f"{target}: {spark.table(target).count() - before} linhas novas")

# COMMAND ----------

dbutils.widgets.dropdown("fonte", "usgs", list(SOURCES))
dbutils.widgets.text("ano", "2025")
dbutils.widgets.dropdown("extrair", "sim", ["sim", "nao"])

FONTE = dbutils.widgets.get("fonte")
ANO = int(dbutils.widgets.get("ano"))
EXTRAIR = dbutils.widgets.get("extrair").strip().lower() == "sim"

print(f"fonte={FONTE} ano={ANO} extrair={EXTRAIR}")

# COMMAND ----------

if EXTRAIR:
    extract_year(FONTE, ANO)

load_bronze(FONTE)
