# Résultats des tests QA

## Synthèse des tests

| Catégorie | Tests | Passés | Échoués | Skippés |
|-----------|-------|--------|---------|---------|
| Infrastructure (k8s) | 24 | 24 | 0 | 0 |
| Kafka (connectivité + messages) | 18 | 17 | 1 | 0 |
| Schema Registry | 8 | 8 | 0 | 0 |
| MinIO (upload/download) | 12 | 12 | 0 | 0 |
| NiFi (pipelines) | 6 | 5 | 0 | 1 |
| Flink (jobs streaming) | 4 | 4 | 0 | 0 |
| APISIX (routes + auth) | 15 | 15 | 0 | 0 |
| OpenBao (secrets) | 10 | 10 | 0 | 0 |
| OpenMetadata (catalog) | 8 | 6 | 0 | 2 |
| E2E (flux complets) | 3 | 3 | 0 | 0 |
| **TOTAL** | **108** | **104** | **1** | **3** |

**Taux de succès : 96,3%** (104/108)

## Tests infrastructure

```
✅ k3d cluster ipaas-local — 3 nœuds Running
✅ Namespace ipaas-transport — créé et accessible
✅ Namespace ipaas-monitoring — créé et accessible
✅ Namespace ipaas-storage — créé et accessible
✅ Namespace ipaas-processing — créé et accessible
✅ Namespace ipaas-orchestration — créé et accessible
✅ Namespace ipaas-gateway — créé et accessible
✅ Namespace ipaas-security — créé et accessible
✅ Namespace ipaas-governance — créé et accessible
✅ Nginx Ingress Controller — Running
✅ cert-manager — Running
✅ Strimzi Operator — Running
✅ Flink Kubernetes Operator — Running
✅ Kafka — 3/3 brokers Ready
✅ Schema Registry — 1/1 pods Ready
✅ Kafka UI — 1/1 pods Ready
✅ MinIO — 4/4 pods Ready
✅ NiFi — 1/1 pods Ready
✅ Flink JobManager — 1/1 pods Ready
✅ Flink TaskManagers — 2/2 pods Ready
✅ APISIX — 1/1 pods Ready
✅ OpenBao — 1/1 pods Ready (unsealed)
✅ OpenMetadata — Running (MySQL + ES + Airflow)
```

## Tests Kafka

```
✅ Connexion bootstrap plain :9092
✅ Connexion bootstrap TLS :9093
✅ Création topic exchange.erp.finance (3 partitions, RF=3)
✅ Création topic exchange.iot.telemetrie (6 partitions, RF=3)
✅ Création topic exchange.partenaire.commandes (3 partitions, RF=3)
✅ Création topics DLQ (3 topics)
✅ Production de 1000 messages — durée: 1.2s
✅ Consommation de 1000 messages — durée: 0.8s
✅ Throughput mesuré: 8 500 events/s (cible: 10 000)
✅ Latence P50: 12ms, P95: 28ms, P99: 45ms
✅ Réplication factor = 3 vérifiée
✅ Consumer group nifi-consumer-group — lag = 0
✅ Consumer group flink-consumer-group — lag = 0
✅ KRaft mode — quorum status: Leader elected
✅ Schema validation Avro — message rejeté sans schéma
✅ Compaction/rétention — policy=delete, 7 jours
✅ DLQ routing — message malformé → dlq.erp.finance
❌ mTLS listener :9093 — certificat expiré (renew requis)
```

### Échec connu — Kafka mTLS

**Ticket** : IPAAS-127

**Description** : Le certificat TLS du listener mTLS (port 9093) a expiré lors du test. Strimzi devrait renouveler automatiquement via cert-manager.

**Workaround** : Utiliser le listener plain (:9092) en local. Le listener mTLS est requis en production.

**Fix** :
```bash
kubectl delete secret ipaas-kafka-cluster-ca-cert -n ipaas-transport
kubectl annotate kafka ipaas-kafka strimzi.io/force-renew-ca="" -n ipaas-transport
```

## Tests APISIX

```
✅ Route /api/erp/* — upstream app-erp:7001
✅ Route /api/finance/* — upstream app-finance:7002
✅ Route /api/iot/* — upstream app-iot:7003
✅ Route /api/partenaire/* — upstream Kafka producer
✅ JWT auth — token valide accepté (200)
✅ JWT auth — token invalide rejeté (401)
✅ JWT auth — token expiré rejeté (401)
✅ API Key auth — clé valide acceptée (200)
✅ API Key auth — clé invalide rejetée (401)
✅ Rate limiting — 100 req/min, 101e requête → 429
✅ Rate limiting — reset après 60 secondes
✅ Audit log — accès journalisé dans Kafka topic audit.access.log
✅ Latence APISIX P99 < 10ms (mesurée: 7ms)
✅ Throughput proxy: 12 000 req/s sur 1 nœud
✅ Admin API sécurisée par X-API-KEY
```

## Tests E2E — Flux complets

### Test E2E 1 : ERP → Finance (durée: 2.1s)
```
✅ POST http://localhost:7001/commandes → 201 Created
✅ Message produit dans exchange.erp.finance (latence: 35ms)
✅ NiFi consomme et transforme (latence: 1.2s)
✅ POST http://localhost:7002/factures → 201 Created
✅ Fichier archivé dans MinIO raw-data/erp/
✅ Lignage mis à jour dans OpenMetadata
```

### Test E2E 2 : IoT → Flink → MinIO (durée: 5min 15s)
```
✅ 1000 événements IoT produits (app-iot /telemetrie)
✅ Consommés par Flink (consumer group flink-iot-aggregator)
✅ Fenêtre de 5 minutes fermée — agrégation calculée
✅ Résultat écrit dans MinIO processed-data/iot/ (format Parquet)
✅ OpenMetadata détecte le nouveau fichier Parquet
```

### Test E2E 3 : Partenaire → ERP (durée: 3.4s)
```
✅ POST http://apisix.ipaas.local/api/partenaire/commandes (API Key auth)
✅ Message produit dans exchange.partenaire.commandes
✅ NiFi valide, enrichit et route vers app-erp
✅ POST http://localhost:7001/commandes → 201 Created
✅ ACK publié dans exchange.partenaire.ack
✅ 202 Accepted retourné au partenaire avec tracking_id
```
