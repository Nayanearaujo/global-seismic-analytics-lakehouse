# Global Seismic Analytics Lakehouse

Projeto da trilha de Engenharia de Dados Pleno da EmpregaDados. O pipeline consulta os catálogos sísmicos do USGS e do EMSC, carrega e trata os dados no Databricks Free Edition seguindo as camadas Bronze, Silver e Gold e orquestra tudo com Databricks Asset Bundles (DABs).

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

- **Landing:** a extração consulta cada mês em UTC e compara o total retornado por `/count` com o número de eventos em `features`. Só grava o arquivo quando as contagens batem.
- **Bronze:** o Auto Loader lê os arquivos mensais e grava em `sismos.bronze.terremotos_raw` e `sismos.bronze.emsc_raw` (uma linha por mês, preservando o array `features`). Cada fonte tem seu próprio checkpoint.
- **Silver:** normaliza os dois contratos em `sismos.silver.eventos`, com grão de um evento por catálogo identificado por `(fonte, id)`. O `MERGE` insere registros novos e aplica apenas revisões mais recentes, mantendo o histórico no Change Data Feed.
- **Gold:** filtra os eventos do tipo `earthquake` e gera três tabelas analíticas: `terremotos_por_mes`, `terremotos_por_magnitude` e `terremotos_por_regiao`.

## Tecnologias usadas

| Tecnologia | Uso no projeto |
|---|---|
| Databricks Free Edition | Execução dos notebooks, consultas SQL e jobs em compute serverless. |
| Databricks Asset Bundles | Configuração do projeto em `databricks.yml` e definição dos jobs em `resources/`. |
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

O bundle foi validado com `databricks bundle validate --strict`, implantado no target `dev` e executado ponta a ponta em compute serverless pelo job `sismos_lakehouse_pipeline` (duração total: 5 min 14 s):

| Tarefa | Etapa | Status |
|---|---|---|
| `bronze_usgs` | Carga incremental Auto Loader (USGS) | SUCCESS |
| `bronze_emsc` | Carga incremental Auto Loader (EMSC) | SUCCESS |
| `silver_usgs` | Normalização e `MERGE` (USGS) | SUCCESS |
| `silver_emsc` | Normalização e `MERGE` (EMSC) | SUCCESS |
| `gold_mensal` | Agregação mensal (`terremotos_por_mes`) | SUCCESS |
| `gold_desafio` | Agregações de magnitude, região e reconciliação | SUCCESS |

## Estrutura do repositório

```text
global-seismic-analytics-lakehouse/
├── databricks.yml                      # Configuração do bundle, variáveis e target dev
├── resources/                          # Jobs do Lakeflow em YAML
│   ├── sismos_extracao.job.yml         # Extração mensal das APIs para o volume landing
│   └── sismos_pipeline.job.yml         # Pipeline Bronze, Silver e Gold
├── src/                                # Notebooks Python e SQL do projeto
│   ├── 00_setup_and_delta_fundamentals.sql
│   ├── 00_validate_usgs_api.py
│   ├── 01_extract_usgs_landing.py
│   ├── 02_bronze_autoloader.py
│   ├── 03_silver_merge_events.py
│   ├── 04_gold_seismic_risk_marts.sql
│   ├── 05_gold_desafio.sql
│   ├── evidencias_desafio_02.py
│   └── ingestao_inicial_usgs.ipynb
└── docs/                               # Guias e registros de validação
    ├── parte_1_ingestao_bronze.md
    └── validacao_gold.md
```

## Como rodar

1. Autentique no workspace usando OAuth e o perfil `dev`:
   ```bash
   databricks auth login --host https://<seu-workspace>.cloud.databricks.com --profile dev
   ```
2. Crie o catálogo, os schemas e os volumes com a parte 2 do [SQL de configuração do Unity Catalog](src/00_setup_and_delta_fundamentals.sql).
3. Valide e suba o bundle para o workspace:
   ```bash
   databricks bundle validate --strict -t dev --profile dev
   databricks bundle deploy -t dev --profile dev
   ```
4. Rode os jobs pelo CLI ou pela aba de Jobs no Databricks:
   ```bash
   databricks bundle run sismos_extracao_landing -t dev --profile dev
   databricks bundle run sismos_lakehouse_pipeline -t dev --profile dev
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
