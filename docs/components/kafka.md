# Apache Kafka — KRaft 4.1.0 (Strimzi)

## Pourquoi ce choix ?

Apache Kafka est le choix standard de l'industrie pour les architectures event-driven à grande échelle. LinkedIn, Uber, Netflix et des milliers d'entreprises l'utilisent pour traiter des milliards d'événements quotidiennement. Pour un iPaaS, le bus d'événements est la pièce centrale — il doit être fiable, scalable et disposer d'un écosystème mature.

Le passage au mode **KRaft** (Kafka Raft — sans ZooKeeper) dans la version 4.1.0 représente une simplification opérationnelle majeure : une seule dépendance à gérer, un démarrage plus rapide, et une résilience améliorée en cas de partition réseau.

**Strimzi** (l'opérateur Kubernetes officiel pour Kafka) permet de déployer Kafka comme une ressource Kubernetes native via des CRDs, avec gestion automatique des certificats TLS via cert-manager, scaling déclaratif et rolling upgrades sans downtime.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **Kafka KRaft (Strimzi)** | Standard industrie, écosystème riche, Kafka Streams natif, Flink/NiFi connectors | Complexité opérationnelle initiale | ✅ **Retenu** |
| Kafka + ZooKeeper | Stable, longue histoire | ZooKeeper = complexité supplémentaire, déprécié depuis Kafka 3.x | ❌ Déprécié |
| Apache Pulsar | Multi-tenancy natif, géo-réplication | Moins mature, moins de connecteurs, équipe plus petite | ❌ |
| RabbitMQ | Simple, AMQP standard, bonne UI | Pas de log-based storage, pas de replay, limité en throughput | ❌ Cas d'usage différent |
| NATS JetStream | Ultra-léger, très performant | Écosystème limité, pas de Schema Registry natif | ❌ |
| Amazon MSK | Kafka managé AWS | Lock-in AWS, coût élevé, pas disponible en local | ❌ |

## Architecture Kafka dans ce projet

```mermaid
graph TB
    subgraph KRaft["Mode KRaft — Sans ZooKeeper"]
        subgraph Brokers["3 Brokers Kafka (Combined mode)"]
            B1[broker-0\nController + Broker\nPartition leader]
            B2[broker-1\nController + Broker\nFollower]
            B3[broker-2\nController + Broker\nFollower]
        end
        subgraph Topics["Topics métier"]
            T1[exchange.erp.finance\n3 partitions / RF=3]
            T2[exchange.iot.telemetrie\n6 partitions / RF=3]
            T3[exchange.partenaire.commandes\n3 partitions / RF=3]
            DLQ1[dlq.erp.finance\n1 partition / RF=3]
            DLQ2[dlq.iot.telemetrie\n1 partition / RF=3]
            DLQ3[dlq.partenaire.commandes\n1 partition / RF=3]
        end
    end

    subgraph Clients["Clients Kafka"]
        PROD1[APISIX\nProducer]
        CONS1[NiFi\nConsumer Group]
        CONS2[Flink\nConsumer Group]
        CONS3[Kafka UI\nRead-only]
        SR[Schema Registry\nMeta-topic: _schemas]
    end

    B1 <-->|Raft consensus| B2
    B2 <-->|Raft consensus| B3
    B1 <-->|Raft consensus| B3

    PROD1 -->|Produce| T1 & T2 & T3
    T1 & T2 & T3 --> CONS1
    T1 & T2 & T3 --> CONS2
    T1 & T2 & T3 --> CONS3
    SR <-->|_schemas topic| B1

    T1 -.->|Erreur traitement| DLQ1
    T2 -.->|Erreur traitement| DLQ2
    T3 -.->|Erreur traitement| DLQ3
```

## Configuration dans ce projet

### Strimzi Kafka CR (values Helm simplifiées)

```yaml
kafka:
  version: 4.1.0
  replicas: 3
  listeners:
    - name: plain
      port: 9092
      type: internal
      tls: false
    - name: tls
      port: 9093
      type: internal
      tls: true
      authentication:
        type: tls
  config:
    offsets.topic.replication.factor: 3
    transaction.state.log.replication.factor: 3
    transaction.state.log.min.isr: 2
    default.replication.factor: 3
    min.insync.replicas: 2
    inter.broker.protocol.version: "4.1"
    log.retention.hours: 168          # 7 jours
    log.segment.bytes: 1073741824    # 1 GB
    log.cleanup.policy: delete
  storage:
    type: persistent-claim
    size: 20Gi
    class: local-path
  resources:
    requests:
      memory: 2Gi
      cpu: 500m
    limits:
      memory: 4Gi
      cpu: 2000m
  metricsConfig:
    type: jmxPrometheusExporter
```

### Topics créés automatiquement

```yaml
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaTopic
metadata:
  name: exchange-erp-finance
  namespace: ipaas-transport
  labels:
    strimzi.io/cluster: ipaas-kafka
spec:
  partitions: 3
  replicas: 3
  config:
    retention.ms: 604800000  # 7 jours
    cleanup.policy: delete
    compression.type: lz4
    min.insync.replicas: "2"
```

## URLs et accès

| Endpoint | Valeur |
|----------|--------|
| Bootstrap interne (plain) | `ipaas-kafka-kafka-bootstrap.ipaas-transport:9092` |
| Bootstrap interne (TLS) | `ipaas-kafka-kafka-bootstrap.ipaas-transport:9093` |
| Bootstrap externe (kubectl port-forward) | `localhost:9092` |
| Kafka UI | http://kafka-ui.ipaas.local |

```bash
# Port-forward pour accès local
kubectl port-forward svc/ipaas-kafka-kafka-bootstrap 9092:9092 -n ipaas-transport

# Variables d'environnement pour clients
export KAFKA_BOOTSTRAP_SERVERS=localhost:9092
```

## Vérification du fonctionnement

```bash
# 1. Vérifier le statut du cluster Kafka
kubectl get kafka ipaas-kafka -n ipaas-transport
kubectl get kafkapodmonitor -n ipaas-transport

# 2. Lister les topics
kubectl run kafka-cli --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-topics.sh --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 --list

# 3. Produire un message de test
kubectl run kafka-producer --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-console-producer.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --topic exchange.erp.finance

# 4. Consommer des messages
kubectl run kafka-consumer --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-console-consumer.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --topic exchange.erp.finance \
  --from-beginning \
  --max-messages 5

# 5. Vérifier les consumer groups
kubectl run kafka-groups --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-consumer-groups.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --list

# 6. Lag des consumer groups
kubectl run kafka-lag --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-consumer-groups.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --describe --group nifi-consumer-group
```

## Troubleshooting connu

### Problème 1 : Broker en CrashLoopBackOff

**Cause** : Mémoire insuffisante, le JVM heap dépasse les limits Kubernetes.

```bash
# Diagnostic
kubectl logs ipaas-kafka-kafka-0 -n ipaas-transport | grep -i "OutOfMemoryError\|heap"
kubectl describe pod ipaas-kafka-kafka-0 -n ipaas-transport | grep -A5 "OOMKilled"

# Fix : augmenter les limites mémoire dans values.yaml
kafka.resources.limits.memory: 6Gi
```

### Problème 2 : Under-replicated partitions

**Cause** : Un broker est down ou réseau lent entre brokers.

```bash
# Vérifier les partitions sous-répliquées
kubectl run kafka-check --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-topics.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --describe \
  --under-replicated-partitions
```

### Problème 3 : Strimzi operator non démarré

```bash
# Vérifier l'opérateur
kubectl get pods -n ipaas-transport -l name=strimzi-cluster-operator
kubectl logs -n ipaas-transport -l name=strimzi-cluster-operator --tail=50

# Réinstaller si nécessaire
helm upgrade --install strimzi-operator oci://quay.io/strimzi-helm-charts/strimzi-kafka-operator \
  --namespace ipaas-transport \
  --set watchNamespaces="{ipaas-transport}"
```

### Problème 4 : Topics non créés (KRaft metadata)

```bash
# En mode KRaft, vérifier le quorum
kubectl run kafka-metadata --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-metadata-quorum.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  describe --status
```