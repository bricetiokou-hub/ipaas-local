# Flux de données — End-to-End

## Flux 1 : Commande ERP → Finance

Ce flux représente le cas d'usage le plus commun : une commande créée dans l'ERP doit déclencher la facturation dans le système Finance.

```mermaid
flowchart LR
    A[app-erp\nPOST /commandes] -->|JWT Bearer| B[APISIX\nauth-plugin]
    B -->|Vérifie JWT\nOpenBao| C{Auth OK?}
    C -->|Non| D[401 Unauthorized]
    C -->|Oui| E[APISIX\nrate-limit-plugin]
    E -->|100 req/min| F{Limit atteint?}
    F -->|Oui| G[429 Too Many Requests]
    F -->|Non| H[Kafka Producer\nschema-registry validate]
    H -->|Avro schema OK| I[exchange.erp.finance\nPartition par client_id]
    I --> J[NiFi Consumer Group\nRoutage]
    I --> K[Flink Consumer Group\nAgrégation]
    J -->|Transform JSON→XML| L[app-finance\nPOST /factures]
    J -->|Archivage brut| M[MinIO\nraw-data/erp/YYYY/MM/DD/]
    K -->|Agrégation par heure| N[MinIO\nprocessed-data/finance/hourly/]
    L & M & N --> O[OpenMetadata\nLignage mis à jour]
```

### Exemple de payload

**Entrée (app-erp → APISIX)** :
```json
{
  "commande_id": "CMD-2024-001234",
  "client_id": "CLIENT-456",
  "produits": [
    {"sku": "SKU-001", "quantite": 5, "prix_unitaire": 29.99}
  ],
  "total": 149.95,
  "devise": "EUR",
  "timestamp": "2024-03-15T10:30:00Z"
}
```

**Schéma Avro (Schema Registry)** :
```json
{
  "type": "record",
  "name": "Commande",
  "namespace": "com.ipaas.erp",
  "fields": [
    {"name": "commande_id", "type": "string"},
    {"name": "client_id", "type": "string"},
    {"name": "total", "type": "double"},
    {"name": "devise", "type": "string"},
    {"name": "timestamp", "type": "long", "logicalType": "timestamp-millis"}
  ]
}
```

## Flux 2 : IoT Télémétrie → Agrégation → MinIO

```mermaid
flowchart TD
    A[1000 capteurs IoT\nHTTP POST /telemetrie] -->|Rate limit 10k/s| B[APISIX\nAPI Key auth]
    B --> C[Kafka Topic\nexchange.iot.telemetrie\n6 partitions]
    C --> D[Flink Job\nTelemetrieAggregator]
    D -->|Fenêtre 5 min\nTumbling Window| E{Anomalie?}
    E -->|Oui > 3σ| F[Kafka Topic\nalerts.iot.anomalies]
    E -->|Non| G[Kafka Topic\nexchange.iot.aggregated]
    F --> H[NiFi\nAlert Routing]
    G --> I[MinIO\nprocessed-data/iot/\nformat Parquet]
    H -->|Email/Webhook| J[app-finance\nNotification coût]
    I --> K[OpenMetadata\nData Quality check]
```

### Métriques de performance attendues

| Métrique | Valeur cible | Mesurée |
|----------|-------------|---------|
| Throughput IoT | 10 000 events/s | ~8 500 events/s |
| Latence P99 APISIX | < 10ms | ~7ms |
| Latence Kafka end-to-end | < 50ms | ~35ms |
| Latence Flink window | 5min (tumbling) | exact |
| Débit MinIO write | > 500 MB/s | ~480 MB/s |

## Flux 3 : API Partenaire → ERP via Gateway

```mermaid
sequenceDiagram
    participant P as app-partenaire\n(:7004)
    participant GW as APISIX Gateway
    participant BAO as OpenBao
    participant K as Kafka
    participant N as NiFi
    participant ERP as app-erp

    P->>GW: POST /api/v1/commandes\nX-API-Key: partner-key-123
    GW->>BAO: GET /kv/api-keys/partner-key-123
    BAO-->>GW: {valid: true, partner_id: "PART-001", rate_limit: 100}
    GW->>GW: Apply rate limit per partner
    GW->>K: Produce → exchange.partenaire.commandes
    Note over K: topic partition by partner_id
    K->>N: Consume (NiFi KafkaConsume processor)
    N->>N: Validate JSON schema
    N->>N: Enrich: add internal_id, timestamp
    N->>N: Transform: partenaire format → erp format
    N->>ERP: POST /commandes (enriched)
    ERP-->>N: 201 Created {commande_id: "CMD-..."}
    N->>K: Produce ack → exchange.partenaire.ack
    K->>GW: (webhook callback optionnel)
    GW-->>P: 202 Accepted {tracking_id: "TRK-..."}
```

## Lignage des données (OpenMetadata)

```mermaid
graph LR
    A[app-erp\nSource] -->|REST event| B[Kafka Topic\nexchange.erp.finance]
    B -->|NiFi pipeline| C[MinIO\nraw-data/erp/]
    B -->|Flink job| D[MinIO\nprocessed-data/finance/]
    C -->|Metadata crawl| E[OpenMetadata\nAsset: raw-commandes]
    D -->|Metadata crawl| F[OpenMetadata\nAsset: processed-commandes]
    E & F -->|Lineage graph| G[OpenMetadata\nData Lineage View]
    G -->|Classification| H{PII détecté?}
    H -->|Oui: client_id| I[Tag: PII\nAccès restreint]
    H -->|Non| J[Tag: Public]
```

## Gestion des erreurs et DLQ

Chaque topic Kafka dispose d'un **Dead Letter Queue (DLQ)** pour les messages qui ne peuvent pas être traités :

| Topic principal | DLQ | Rétention DLQ |
|----------------|-----|---------------|
| `exchange.erp.finance` | `dlq.erp.finance` | 30 jours |
| `exchange.iot.telemetrie` | `dlq.iot.telemetrie` | 7 jours |
| `exchange.partenaire.commandes` | `dlq.partenaire.commandes` | 30 jours |

```bash
# Lire les messages en DLQ
kubectl run dlq-reader --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-console-consumer.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --topic dlq.erp.finance \
  --from-beginning \
  --max-messages 10
```
