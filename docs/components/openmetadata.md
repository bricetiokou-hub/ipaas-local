# OpenMetadata 1.12 — Data Catalog & Gouvernance

## Pourquoi ce choix ?

OpenMetadata est la plateforme de gouvernance des données la plus complète de l'écosystème open source. Elle centralise le catalogue des assets de données (tables, topics Kafka, buckets MinIO, pipelines NiFi), le lignage de bout en bout, la qualité des données et la classification de sensibilité (PII, confidential). Son API REST et ses connecteurs natifs pour Kafka, MinIO, Airflow et les bases de données font de lui le choix idéal pour gouverner un iPaaS.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **OpenMetadata 1.12** | Lignage E2E, connecteurs Kafka/MinIO/NiFi natifs, Data Quality, UI moderne, Apache License | Stack lourde (MySQL + Elasticsearch + Airflow) | ✅ **Retenu** |
| DataHub (LinkedIn) | Très scalable, GraphQL API | Complexité opérationnelle, moins de connecteurs | ❌ |
| Apache Atlas | Mature, intégration Hadoop native | Interface vieillissante, focalisé Hadoop | ❌ |
| Amundsen (Lyft) | Découverte données simple, Neo4j | Lignage limité, moins actif | ❌ |
| Collibra | Enterprise-grade, très complet | Licence commerciale très élevée | ❌ |
| Microsoft Purview | Intégration Azure native | Lock-in Azure | ❌ |

## Architecture — Gouvernance des données

```mermaid
graph TB
    subgraph OM["OpenMetadata 1.12"]
        subgraph Core["Services principaux"]
            API[OpenMetadata API\n:8585]
            UI[OpenMetadata UI\n:8585]
        end
        subgraph Deps["Dépendances"]
            MYSQL[(MySQL 8\nMétadonnées)]
            ES[(Elasticsearch 8\nRecherche full-text)]
            AIRFLOW[Apache Airflow\nIngestion pipelines]
        end
        subgraph Features["Fonctionnalités"]
            CATALOG[Data Catalog\nTopics, Buckets, Tables]
            LINEAGE[Data Lineage\nLignage E2E graphique]
            QUALITY[Data Quality\nTests automatisés]
            CLASSIF[Classification\nPII, Confidential, Public]
            GLOSSARY[Business Glossary\nTerminologie métier]
        end
    end

    subgraph Sources["Sources indexées"]
        KAFKA_SRC[Kafka\nexchange.erp.finance\nexchange.iot.telemetrie]
        MINIO_SRC[MinIO\nraw-data/ processed-data/]
        NIFI_SRC[NiFi\nPipelines data]
        FLINK_SRC[Flink\nJobs metadata]
    end

    KAFKA_SRC -->|Kafka Connector| AIRFLOW
    MINIO_SRC -->|S3 Connector| AIRFLOW
    NIFI_SRC -->|NiFi Connector| AIRFLOW
    AIRFLOW -->|Ingest metadata| API
    API --> MYSQL
    API --> ES
    API --> CATALOG & LINEAGE & QUALITY & CLASSIF & GLOSSARY
```

## Configuration dans ce projet

```yaml
# Helm values (openmetadata chart)
openmetadata:
  image: docker.getcollate.io/openmetadata/server:1.12.0
  resources:
    requests:
      memory: 1Gi
      cpu: 500m
    limits:
      memory: 2Gi
      cpu: 2000m
  config:
    database:
      host: mysql.ipaas-governance
      port: 3306
      driverClass: com.mysql.cj.jdbc.Driver
      dbScheme: openmetadata_db
    elasticsearch:
      host: elasticsearch.ipaas-governance
      port: 9200
    airflow:
      host: airflow-webserver.ipaas-governance
      port: 8080

mysql:
  enabled: true
  auth:
    rootPassword: openmetadata-root
    database: openmetadata_db

elasticsearch:
  enabled: true
  replicas: 1
  resources:
    requests:
      memory: 1Gi
    limits:
      memory: 2Gi

airflow:
  enabled: true
  web:
    resources:
      requests:
        memory: 512Mi
```

### Connecteur Kafka (ingestion automatique)

```python
# kafka_ingestion.py — lancé par Airflow
from metadata.workflow.metadata import MetadataWorkflow

kafka_config = {
    "source": {
        "type": "kafka",
        "serviceName": "ipaas-kafka",
        "serviceConnection": {
            "config": {
                "type": "Kafka",
                "bootstrapServers": "ipaas-kafka-kafka-bootstrap.ipaas-transport:9092",
                "schemaRegistryURL": "http://schema-registry.ipaas-monitoring:8081"
            }
        },
        "sourceConfig": {
            "config": {
                "type": "MessagingMetadata",
                "topicFilterPattern": {
                    "includes": ["exchange.*", "dlq.*", "audit.*"]
                }
            }
        }
    },
    "sink": {"type": "metadata-rest", "config": {}},
    "workflowConfig": {
        "openMetadataServerConfig": {
            "hostPort": "http://openmetadata-api.ipaas-governance:8585/api",
            "authProvider": "openmetadata",
            "securityConfig": {"jwtToken": "<ingestion-token>"}
        }
    }
}

workflow = MetadataWorkflow.create(kafka_config)
workflow.execute()
workflow.raise_from_status()
```

## URLs et accès

| Endpoint | URL | Credentials |
|----------|-----|-------------|
| OpenMetadata UI | http://openmetadata.ipaas.local | admin@openmetadata.org / Admin1234 |
| API REST | http://openmetadata.ipaas.local/api | Bearer token |
| Via port-forward | http://localhost:8585 | — |

```bash
kubectl port-forward svc/openmetadata 8585:8585 -n ipaas-governance
```

## Vérification du fonctionnement

```bash
# 1. Vérifier que tous les pods sont Running
kubectl get pods -n ipaas-governance
# Attendu: openmetadata, mysql, elasticsearch, airflow-webserver, airflow-scheduler

# 2. Tester l'API OpenMetadata
curl http://localhost:8585/api/v1/system/version

# 3. Lister les topics Kafka indexés
curl -H "Authorization: Bearer $(om-login)" \
  http://localhost:8585/api/v1/topics | jq '.data[].name'

# 4. Vérifier le lignage d'un asset
curl http://localhost:8585/api/v1/lineage/topic/name/ipaas-kafka.exchange.erp.finance

# 5. Vérifier la qualité des données
curl http://localhost:8585/api/v1/dataQuality/testSuites
```

## Troubleshooting connu

### Problème 1 : OpenMetadata ne démarre pas (Elasticsearch pas prêt)

```bash
kubectl logs -n ipaas-governance deploy/openmetadata | grep "elasticsearch"
# OpenMetadata attend qu'Elasticsearch soit prêt (peut prendre 3-5min)

kubectl get pods -n ipaas-governance -l app=elasticsearch
kubectl logs -n ipaas-governance -l app=elasticsearch --tail=30
```

### Problème 2 : Ingestion Kafka échoue (schema registry unreachable)

```bash
kubectl logs -n ipaas-governance deploy/airflow-scheduler | grep -i kafka

# Vérifier la connectivité depuis le namespace governance vers monitoring
kubectl run test --rm -it --restart=Never \
  --image=busybox -n ipaas-governance \
  -- wget -qO- http://schema-registry.ipaas-monitoring:8081/subjects
```

### Problème 3 : Interface UI lente (Elasticsearch RAM insuffisante)

```bash
# Vérifier l'utilisation mémoire Elasticsearch
kubectl top pod -n ipaas-governance -l app=elasticsearch

# Augmenter la RAM
kubectl patch statefulset elasticsearch -n ipaas-governance \
  --type merge \
  -p '{"spec":{"template":{"spec":{"containers":[{"name":"elasticsearch","resources":{"limits":{"memory":"3Gi"}}}]}}}}'
```
