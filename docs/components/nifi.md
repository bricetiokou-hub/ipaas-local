# Apache NiFi 1.23.2 — Data Routing & Orchestration

## Pourquoi ce choix ?

Apache NiFi est la référence pour l'orchestration visuelle des flux de données. Son modèle Flow-Based Programming permet de créer des pipelines complexes via une interface drag-and-drop, rendant accessible la configuration des flux aux équipes non-développeurs. NiFi gère nativement la pression arrière (backpressure), la traçabilité des données (data provenance) et plus de 300 processeurs prêts à l'emploi.

Pour l'iPaaS, NiFi joue le rôle de couche d'orchestration entre Kafka (événements) et MinIO (stockage) : il consomme les messages Kafka, les transforme (format, enrichissement) et les route vers les destinations appropriées.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **Apache NiFi 1.23.2** | Interface visuelle, traçabilité native, 300+ processeurs, backpressure, data provenance | Consomme beaucoup de RAM (JVM), interface complexe | ✅ **Retenu** |
| Apache Airflow | DAGs en Python, riche écosystème, scheduling avancé | Orienté batch/scheduling, pas de streaming natif | ❌ Cas d'usage différent |
| Prefect | Python natif, observabilité moderne | Pas d'interface visuelle, moins de connecteurs | ❌ |
| Temporal | Workflows durables, réessais automatiques | Orienté microservices, pas de data routing | ❌ |
| StreamSets | Similaire à NiFi | Licence commerciale restrictive | ❌ |
| Apache Camel | Framework Java léger, 300+ components | Code requis, pas d'interface visuelle | ❌ |

## Architecture — Pipeline NiFi dans ce projet

```mermaid
graph LR
    subgraph NiFi["Apache NiFi — Process Groups"]
        subgraph PG1["Process Group: ERP-Finance"]
            A1[ConsumeKafka\nexchange.erp.finance] --> A2[ValidateRecord\nAvro Schema]
            A2 --> A3{Valid?}
            A3 -->|Non| A4[PublishKafka\ndlq.erp.finance]
            A3 -->|Oui| A5[TransformRecord\nJSON → app-finance format]
            A5 --> A6[InvokeHTTP\nPOST app-finance /factures]
            A5 --> A7[PutS3Object\nraw-data/erp/YYYY/MM/DD/]
            A6 -->|Success| A8[UpdateAttribute\nstatus=sent]
            A6 -->|Failure| A9[RetryFlowFile\nmax 3 fois]
        end
        subgraph PG2["Process Group: IoT-Archive"]
            B1[ConsumeKafka\nexchange.iot.aggregated] --> B2[ConvertRecord\nJSON → Parquet]
            B2 --> B3[MergeContent\nBatch 1000 records]
            B3 --> B4[PutS3Object\nprocessed-data/iot/]
            B4 --> B5[UpdateLineage\nOpenMetadata API]
        end
        subgraph PG3["Process Group: Partenaire-ERP"]
            C1[ConsumeKafka\nexchange.partenaire.commandes] --> C2[EvaluateJsonPath\nExtract partner_id]
            C2 --> C3[EnrichPayload\nLookup internal data]
            C3 --> C4[InvokeHTTP\nPOST app-erp /commandes]
            C4 -->|Success| C5[PublishKafka\nexchange.partenaire.ack]
        end
    end

    K[Kafka\nipaas-transport] -->|Consume| A1 & B1 & C1
    A7 & B4 --> M[MinIO\nipaas-storage]
    A6 --> FIN[app-finance\n:7002]
    C4 --> ERP[app-erp\n:7001]
```

## Configuration dans ce projet

```yaml
# Helm values (nifi chart)
nifi:
  image: apache/nifi:1.23.2
  replicaCount: 1
  resources:
    requests:
      memory: 2Gi
      cpu: 1000m
    limits:
      memory: 4Gi
      cpu: 2000m
  env:
    NIFI_WEB_HTTP_HOST: "0.0.0.0"
    NIFI_WEB_HTTP_PORT: "8080"
    NIFI_CLUSTER_IS_NODE: "false"
    JAVA_OPTS: "-Xms1g -Xmx2g"
  persistence:
    enabled: true
    storageClass: local-path
    size: 10Gi
  # Credentials OpenBao injectés via init container
  vault:
    enabled: true
    role: nifi-role
    secrets:
      - path: secret/ipaas/kafka
        key: bootstrap-servers
      - path: secret/ipaas/minio
        key: access-key
```

## URLs et accès

| Endpoint | URL | Credentials |
|----------|-----|-------------|
| NiFi UI | http://nifi.ipaas.local/nifi | admin / NiFiAdmin123 |
| API REST NiFi | http://nifi.ipaas.local/nifi-api | Token Bearer |
| Via port-forward | http://localhost:8080/nifi | — |

```bash
kubectl port-forward svc/nifi 8080:8080 -n ipaas-orchestration
```

## Vérification du fonctionnement

```bash
# 1. Statut du pod NiFi
kubectl get pods -n ipaas-orchestration
kubectl logs -n ipaas-orchestration deploy/nifi --tail=50

# 2. Vérifier la connexion Kafka (depuis NiFi)
kubectl exec -n ipaas-orchestration deploy/nifi -- \
  curl -s http://localhost:8080/nifi-api/system-diagnostics | \
  python3 -c "import sys, json; d=json.load(sys.stdin); print('NiFi version:', d['systemDiagnostics']['aggregateSnapshot']['versionInfo']['niFiVersion'])"

# 3. Vérifier les Process Groups actifs
curl -s http://localhost:8080/nifi-api/process-groups/root | \
  python3 -m json.tool | grep -E "name|id|runningCount|stoppedCount"

# 4. Vérifier les queues (backpressure)
curl -s http://localhost:8080/nifi-api/process-groups/root/status | \
  python3 -c "import sys, json; d=json.load(sys.stdin); print('Queued:', d['processGroupStatus']['aggregateSnapshot']['queuedCount'], 'messages')"
```

## Troubleshooting connu

### Problème 1 : NiFi OOM (Out of Memory)

```bash
kubectl logs -n ipaas-orchestration deploy/nifi | grep "OutOfMemoryError"
# Fix : augmenter le heap JVM
# Dans les env vars du déploiement :
JAVA_OPTS: "-Xms2g -Xmx3g"
```

### Problème 2 : ConsumeKafka — pas de messages consommés

```bash
# Vérifier le consumer group NiFi dans Kafka
kubectl run kafka-check --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-consumer-groups.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --describe --group nifi-exchange-erp-finance

# Si le group est inconnu, le processeur NiFi n'a jamais démarré
# Vérifier l'état du processeur dans NiFi UI
```

### Problème 3 : PutS3Object — access denied MinIO

```bash
# Vérifier les credentials S3 dans le processeur NiFi
# Access Key ID : minioadmin
# Secret Access Key : MinIO@dmin123
# Endpoint Override URL : http://minio.ipaas-storage:9000
# Region : us-east-1 (valeur bidon pour MinIO)
```
