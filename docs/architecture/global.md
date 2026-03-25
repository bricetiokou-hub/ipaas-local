# Architecture Globale iPaaS

## Vue d'ensemble

L'iPaaS local est architecturé en **6 couches fonctionnelles** qui séparent les responsabilités de façon claire : sources de données, gateway/sécurité, messagerie, traitement, stockage et gouvernance. Chaque couche est déployée dans son propre namespace Kubernetes pour isoler les ressources et les permissions RBAC.

## Diagramme 1 — Vue d'ensemble des composants

```mermaid
graph TB
    subgraph Sources["📥 Sources de données"]
        ERP[app-erp\n:7001]
        FIN[app-finance\n:7002]
        IOT[app-iot\n:7003]
        EXT[app-partenaire\n:7004]
    end

    subgraph Gateway["🔐 Couche Gateway & Sécurité"]
        APISIX[APISIX Gateway\nRate limiting / Auth]
        BAO[OpenBao\nSecrets Manager]
    end

    subgraph Messaging["📨 Messagerie"]
        KAFKA[Apache Kafka\nKRaft 4.1.0\n3 topics métier]
        SR[Schema Registry\nAvro/JSON/Protobuf]
        KUI[Kafka UI\nMonitoring]
    end

    subgraph Processing["⚙️ Traitement"]
        NIFI[Apache NiFi\nData Routing]
        FLINK[Apache Flink\nStream Processing]
    end

    subgraph Storage["💾 Stockage"]
        MINIO[MinIO\nObject Storage S3]
    end

    subgraph Governance["📊 Gouvernance"]
        OM[OpenMetadata\nData Catalog]
    end

    ERP -->|REST| APISIX
    FIN -->|REST| APISIX
    IOT -->|REST| APISIX
    EXT -->|REST + API Key| APISIX

    APISIX --> KAFKA
    KAFKA <--> SR
    KAFKA --> KUI
    KAFKA --> NIFI
    KAFKA --> FLINK

    NIFI --> MINIO
    FLINK --> MINIO

    BAO -.->|Secrets| APISIX
    BAO -.->|Secrets| NIFI
    BAO -.->|Secrets| FLINK

    MINIO --> OM
    KAFKA --> OM
```

## Diagramme 2 — Flux de données End-to-End

```mermaid
sequenceDiagram
    participant ERP as app-erp
    participant GW as APISIX Gateway
    participant K as Kafka
    participant SR as Schema Registry
    participant N as NiFi
    participant F as Flink
    participant S as MinIO
    participant OM as OpenMetadata

    ERP->>GW: POST /api/commandes (JWT)
    GW->>GW: Rate limit + Auth check
    GW->>K: Produce → exchange.erp.finance
    K->>SR: Validate Avro schema
    SR-->>K: Schema OK
    K->>N: Consume (NiFi Kafka processor)
    N->>N: Transform + Enrich
    N->>S: PUT raw-data/batch.json
    K->>F: Consume (Flink job)
    F->>F: Stream processing
    F->>S: PUT processed-data/output.parquet
    S->>OM: Lineage event
    OM->>OM: Update data catalog
```

## Diagramme 3 — Architecture Kubernetes (k3d)

```mermaid
graph LR
    subgraph WSL2["WSL2 Ubuntu 24.04"]
        subgraph k3d["k3d cluster: ipaas-local"]
            subgraph ns_transport["ipaas-transport"]
                KAFKA_NS[Kafka\nKRaft 4.1.0\nStrimzi 0.51]
            end
            subgraph ns_monitoring["ipaas-monitoring"]
                SR_NS[Schema Registry]
                KUI_NS[Kafka UI]
            end
            subgraph ns_storage["ipaas-storage"]
                MINIO_NS[MinIO]
            end
            subgraph ns_processing["ipaas-processing"]
                FLINK_NS[Flink Operator]
            end
            subgraph ns_orchestration["ipaas-orchestration"]
                NIFI_NS[NiFi]
            end
            subgraph ns_gateway["ipaas-gateway"]
                APISIX_NS[APISIX]
            end
            subgraph ns_security["ipaas-security"]
                BAO_NS[OpenBao]
            end
            subgraph ns_governance["ipaas-governance"]
                OM_NS[OpenMetadata\n+MySQL+ES+Airflow]
            end
            INGRESS[Nginx Ingress\nController]
        end
    end

    WIN[Windows Host] -->|localhost| WSL2
    INGRESS --> ns_monitoring
    INGRESS --> ns_storage
    INGRESS --> ns_processing
    INGRESS --> ns_gateway
    INGRESS --> ns_governance
```

## Namespaces Kubernetes

| Namespace | Composants | CPU Request | RAM Request |
|-----------|-----------|-------------|-------------|
| `ipaas-transport` | Kafka (3 brokers KRaft) | 3 × 500m | 3 × 2Gi |
| `ipaas-monitoring` | Schema Registry, Kafka UI | 2 × 250m | 2 × 512Mi |
| `ipaas-storage` | MinIO (4 nœuds) | 4 × 250m | 4 × 512Mi |
| `ipaas-processing` | Flink JobManager + TaskManagers | 1.5 CPU | 4Gi |
| `ipaas-orchestration` | NiFi (1 nœud) | 1 CPU | 2Gi |
| `ipaas-gateway` | APISIX + etcd | 500m | 1Gi |
| `ipaas-security` | OpenBao | 250m | 256Mi |
| `ipaas-governance` | OpenMetadata + MySQL + ES + Airflow | 4 CPU | 8Gi |

**Total minimum requis** : ~12 CPU / 20 Gi RAM

## Topics Kafka

| Topic | Partitions | Rétention | Producteur | Consommateurs |
|-------|-----------|-----------|-----------|---------------|
| `exchange.erp.finance` | 3 | 7 jours | app-erp via APISIX | NiFi, Flink, app-finance |
| `exchange.iot.telemetrie` | 6 | 24h | app-iot via APISIX | Flink (agrégation), MinIO sink |
| `exchange.partenaire.commandes` | 3 | 7 jours | app-partenaire via APISIX | NiFi (validation), app-erp |

## Sécurité — Vue d'ensemble

```mermaid
graph TD
    subgraph External["Externe"]
        CLIENT[Client HTTP]
    end

    subgraph Gateway["APISIX Gateway"]
        AUTH[Plugin Auth\nJWT / API Key]
        RL[Rate Limiter\nper consumer]
        ROUTE[Router]
    end

    subgraph Secrets["OpenBao"]
        KV[KV Secrets Engine\nAPI Keys, Passwords]
        PKI[PKI Engine\nCertificats TLS]
        LEASE[Lease Management\nRotation auto]
    end

    subgraph Internal["Services internes"]
        KAFKA_S[Kafka mTLS]
        NIFI_S[NiFi HTTPS]
        MINIO_S[MinIO TLS]
    end

    CLIENT --> AUTH
    AUTH -->|Vérifie token| KV
    AUTH --> RL
    RL --> ROUTE
    ROUTE --> KAFKA_S & NIFI_S & MINIO_S
    PKI -.->|Certificats| KAFKA_S & NIFI_S & MINIO_S
    LEASE -.->|Rotation| KV
```

> 📄 Détail sécurité : [security.md](security.md)
> 📄 Flux de données : [data-flow.md](data-flow.md)
