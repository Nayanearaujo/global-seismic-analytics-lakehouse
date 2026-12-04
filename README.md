# Global Seismic Analytics Lakehouse

Projeto da trilha de Engenharia de Dados Pleno da EmpregaDados. O pipeline consulta os catálogos sísmicos do USGS e do EMSC, carrega e trata os dados no Databricks Free Edition seguindo as camadas Bronze, Silver e Gold e orquestra tudo em um único job parametrizável via Databricks Asset Bundles (DABs).

O recorte analisado cobre janeiro a dezembro de 2025, com magnitude mínima de 2,5.

## Arquitetura do pipeline

```mermaid
flowchart LR
    subgraph APIs
        A1[USGS FDSN]
        A2[EMSC SeismicPortal]
    end

    subgraph Landing[Unity Catalog Volume]
        L1[landing/terremotos]
        L2[landing/emsc]
    end

    subgraph Bronze[sismos.bronze]
        B1[terremotos_raw]
        B2[emsc_raw]
    end

    subgraph Silver[sismos.silver]
        S1[eventos]
    end

    subgraph Gold[sismos.gold]
        G1[terremotos_por_mes]
        G2[terremotos_por_magnitude]
        G3[terremotos_por_regiao]
    end

    A1 --> L1 --> B1 --> S1
    A2 --> L2 --> B2 --> S1
    S1 --> G1
    S1 --> G2
    S1 --> G3
```

### Como os dados passam pelas camadas

- **Landing e Bronze:** o notebook [src/02_bronze_ingestao.py](src/02_bronze_ingestao.py) recebe `fonte`, `ano` e `extrair`. Quando `extrair = sim`, consulta cada mês em UTC, valida o total com `/count` e grava na Landing. Em seguida, o Auto Loader carrega `sismos.bronze.terremotos_raw` e `sismos.bronze.emsc_raw` (uma linha por mês, preservando o array `features`), com checkpoint dedicado por fonte.
- **Silver:** [src/03_silver_merge_events.py](src/03_silver_merge_events.py) normaliza os dois contratos em `sismos.silver.eventos`, com grão de um evento por catálogo identificado por `(fonte, id)`. O `MERGE` insere registros novos e aplica apenas revisões mais recentes, mantendo o histórico no Change Data Feed. No job, `silver_emsc` espera `silver_usgs` para evitar `ConcurrentAppendException`.
- **Gold:** [src/04_gold_seismic_risk_marts.sql](src/04_gold_seismic_risk_marts.sql) filtra os eventos do tipo `earthquake`, recria as três tabelas (`terremotos_por_mes`, `terremotos_por_magnitude` e `terremotos_por_regiao`) e executa a conferência conjunta contra a Silver.

## Tecnologias usadas

| Tecnologia | Uso no projeto |
|---|---|
| Databricks Free Edition | Execução dos notebooks, consultas SQL e job em compute serverless. |
| Databricks Asset Bundles | Configuração portável em `databricks.yml` e definição do job em `resources/`. |
| Python e Requests | Consumo das APIs FDSN, conferência das contagens e gravação dos arquivos mensais. |
| Unity Catalog e Volumes | Organização do catálogo `sismos`, da Landing e dos checkpoints. |
| Auto Loader e Spark | Leitura incremental dos arquivos e normalização dos catálogos. |
| Delta Lake | Persistência das tabelas, `MERGE` na Silver e histórico com Change Data Feed. |
| SQL | Tabelas da Gold, comparações mensais e conferências entre camadas. |

## Resultados validados no Databricks

### Bronze (20/11/2026)

| Fonte | Arquivos | Eventos na Bronze | Meses conferidos |
|---|---:|---:|---:|
| USGS | 12 | 29.312 | 12 de 12 |
| EMSC | 12 | 79.492 | 12 de 12 |

Nos 24 pares de fonte e mês, a Bronze tinha um arquivo e a mesma contagem de eventos registrada na extração. Ao rodar a carga do EMSC novamente com o mesmo checkpoint, o Auto Loader gravou zero linhas novas e a tabela Delta permaneceu na versão 2. [Guia e evidências da Bronze](docs/parte_1_ingestao_bronze.md) · [Entrega do Desafio 2](https://github.com/ckoliveiraa/lakehouse-sismico/issues/3)

### Gold (28/11/2026)

| Fonte | Silver (`earthquake`) | Gold mensal | Gold magnitude | Gold região | Status |
|---|---:|---:|---:|---:|---|
| USGS | 29.069 | 29.069 | 29.069 | 29.069 | OK |
| EMSC | 79.378 | 79.378 | 79.378 | 79.378 | OK |

A distribuição por magnitude, o ranking de regiões M5+ e a reconciliação completa estão em [docs/validacao_gold.md](docs/validacao_gold.md).

### Job orquestrado via DAB (03/12/2026)

O bundle foi validado com `databricks bundle validate --strict`, implantado no target `dev` e executado em compute serverless pelo job `pipeline_terremotos` com `--params ano=2025,extrair=nao` (duração total: 5 min 14 s):

| Tarefa | Etapa | Dependência | Status |
|---|---|---|---|
| `bronze_usgs` | Ingestão e Auto Loader (USGS) | nenhuma | SUCCESS |
| `bronze_emsc` | Ingestão e Auto Loader (EMSC) | nenhuma | SUCCESS |
| `silver_usgs` | Normalização e `MERGE` (USGS) | `bronze_usgs` | SUCCESS |
| `silver_emsc` | Normalização e `MERGE` (EMSC) | `bronze_emsc`, `silver_usgs` | SUCCESS |
| `gold` | Três tabelas Gold e conferência | `silver_emsc` | SUCCESS |

## Estrutura do repositório

```text
global-seismic-analytics-lakehouse/
├── databricks.yml                      # Configuração portável do bundle e target dev
├── resources/
│   └── sismos_pipeline.job.yml         # Job pipeline_terremotos (5 tasks, parâmetros ano e extrair)
├── src/
│   ├── 00_setup_and_delta_fundamentals.sql
│   ├── 00_validate_usgs_api.py
│   ├── 01_extract_usgs_landing.py
│   ├── 02_bronze_autoloader.py
│   ├── 02_bronze_ingestao.py           # Ingestão unificada (fonte, ano, extrair) usada no Job
│   ├── 03_silver_merge_events.py       # Normalização e MERGE com Change Data Feed
│   ├── 04_gold_seismic_risk_marts.sql  # Gold completa (mês, magnitude, região e conferência)
│   ├── 05_gold_desafio.sql
│   ├── evidencias_desafio_02.py
│   └── ingestao_inicial_usgs.ipynb
└── docs/
    ├── parte_1_ingestao_bronze.md
    └── validacao_gold.md
```

## Como rodar

1. Autentique no workspace usando OAuth e um perfil local (por exemplo `dev`):
   ```bash
   databricks auth login --host https://<seu-workspace>.cloud.databricks.com --profile dev
   ```
2. Crie o catálogo, os schemas e os volumes com a parte 2 do [SQL de configuração do Unity Catalog](src/00_setup_and_delta_fundamentals.sql).
3. Valide e suba o bundle para o workspace:
   ```bash
   databricks bundle validate --strict -p dev
   databricks bundle deploy -p dev
   ```
4. Rode o job pelo CLI (ou pela aba de Jobs no Databricks), alterando `ano` e `extrair` quando precisar sem editar código nem YAML:
   ```bash
   # Reprocessar com os arquivos já salvos na Landing (padrão do Job)
   databricks bundle run pipeline_terremotos -p dev

   # Baixar e carregar um ano específico direto das APIs
   databricks bundle run pipeline_terremotos -p dev --params ano=2025,extrair=sim
   ```

Para rodar os notebooks manualmente ou conferir os prints da execução, veja [docs/parte_1_ingestao_bronze.md](docs/parte_1_ingestao_bronze.md) e [docs/validacao_gold.md](docs/validacao_gold.md).

## Fontes

- [USGS Earthquake Hazards Program](https://earthquake.usgs.gov/fdsnws/event/1/)
- [EMSC SeismicPortal, CC BY 4.0](https://seismicportal.eu/fdsn-wsevent.html)
- [Guia da Aula 2](https://ckoliveiraa.github.io/lakehouse-sismico/aula-2.html)

## Padrão de commits

Use `tipo(escopo): descrição curta`, em português, com um verbo no presente. Mantenha uma mudança por commit. Por exemplo, `fix(bronze): corrige a leitura dos arquivos mensais`.

| Tipo | Uso |
|---|---|
| `feat` | Nova funcionalidade |
| `fix` | Correção de comportamento |
| `docs` | Documentação |
| `test` | Testes |
| `chore` | Manutenção do repositório |

## Autora

[Nayane Oliveira](https://github.com/Nayanearaujo)
