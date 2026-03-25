# Apache Flink 1.18 — Stream Processing

## Pourquoi ce choix ?

Apache Flink est le moteur de référence pour le traitement en flux (streaming) avec des sémantiques de traitement exactly-once, des fenêtres temporelles précises (event time, processing time, ingestion time) et un état distribué managé. Pour l'iPaaS, Flink traite les flux IoT en temps réel avec des agrégations par fenêtres temporelles et détecte les anomalies.

Flink se différencie de NiFi par son orientation calcul : là où NiFi route et transforme, Flink agrège, joint, fenêtre et applique des logiques métier complexes sur les flux.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **Apache Flink 1.18** | Exactly-once, event time, state management, Kafka native | API Java/Scala/Python complexe, opérationnel | ✅ **Retenu** |
| Apache Spark Streaming | Micro-batch, riche écosystème ML, SQL natif | Latence micro-batch (>500ms), batch-first | ❌ Latence insuffisante |
| Kafka Streams | Simple, dans le broker, aucune infra supplémentaire | Uniquement Java, limité aux données Kafka | ❌ Périmètre trop limité |
| Apache Beam | Abstraction multi-runner (Flink/Spark/Dataflow) | Complexité supplémentaire, debugging difficile | ❌ |
| Flink SQL | Plus simple, SQL sur les flux | Limité pour les logiques complexes | ✅ Utilisé en complément |
| AWS Kinesis Analytics | Managé, Flink sous le capot | Lock-in AWS | ❌ |

## Architecture — JobManager / TaskManager

```mermaid
graph TB
    subgraph FlinkCluster["Apache Flink Cluster — Kubernetes Operator"]
        subgraph JM["JobManager (1 pod)"]
            SCHEDULER[Job Scheduler]
            CHECKPOINT[Checkpoint Coordinator]
            REST_API[REST API :8081]
        end
        subgraph TM["TaskManagers (2 pods)"]
            TM1["TaskManager-0\n2 Task Slots\n2Gi RAM"]
            TM2["TaskManager-1\n2 Task Slots\n2Gi RAM"]
        end
        subgraph Jobs["Flink Jobs en cours"]
            JOB1[IoT Telemetrie Aggregator\nTumbling Window 5min\nState: RocksDB]
            JOB2[ERP Finance Enricher\nJoin avec ref data\nState: HashMapState]
            JOB3[Anomaly Detector\nSliding Window 1min\nML: isolation forest]
        end
        subgraph State["State Backend"]
            ROCKSDB[RocksDB\nState Backend\nCheckpoints: MinIO]
        end
    end

    K[Kafka\nConsumer] -->|Flink Kafka Source| JOB1 & JOB2 & JOB3
    JOB1 & JOB2 -->|Flink Kafka Sink| K2[Kafka\nOutput Topics]
    JOB1 & JOB2 & JOB3 -->|MinIO Sink| MINIO[MinIO\nParquet files]
    JOB3 -->|Alertes| K3[Kafka\nalerts.iot.anomalies]

    SCHEDULER --> TM1 & TM2
    CHECKPOINT --> ROCKSDB
    ROCKSDB -->|Sauvegarde| MINIO
```

## Exemple de job Flink — Agrégation IoT

```java
// IoTTelemetrieAggregator.java (simplifié)
StreamExecutionEnvironment env = StreamExecutionEnvironment.getExecutionEnvironment();
env.setParallelism(2);

// Source Kafka
KafkaSource<IoTEvent> source = KafkaSource.<IoTEvent>builder()
    .setBootstrapServers("ipaas-kafka-kafka-bootstrap:9092")
    .setTopics("exchange.iot.telemetrie")
    .setGroupId("flink-iot-aggregator")
    .setValueOnlyDeserializer(new AvroDeserializationSchema<>(IoTEvent.class))
    .build();

DataStream<IoTEvent> events = env.fromSource(source, WatermarkStrategy
    .forBoundedOutOfOrderness(Duration.ofSeconds(30))
    .withTimestampAssigner((e, t) -> e.getTimestamp()),
    "Kafka IoT Source");

// Agrégation par capteur sur fenêtre de 5 minutes
events
    .keyBy(IoTEvent::getSensorId)
    .window(TumblingEventTimeWindows.of(Time.minutes(5)))
    .aggregate(new AverageAggregator())
    .sinkTo(KafkaSink.<AggregatedMetric>builder()
        .setBootstrapServers("ipaas-kafka-kafka-bootstrap:9092")
        .setRecordSerializer(KafkaRecordSerializationSchema.builder()
            .setTopic("exchange.iot.aggregated")
            .build())
        .build());

env.execute("IoT Telemetrie Aggregator");
```

## Configuration dans ce projet

```yaml
# FlinkDeployment CRD (Flink Kubernetes Operator)
apiVersion: flink.apache.org/v1beta1
kind: FlinkDeployment
metadata:
  name: ipaas-flink-cluster
  namespace: ipaas-processing
spec:
  image: flink:1.18-scala_2.12
  flinkVersion: v1_18
  flinkConfiguration:
    taskmanager.numberOfTaskSlots: "2"
    state.backend: rocksdb
    state.checkpoints.dir: s3://processed-data/flink-checkpoints/
    s3.endpoint: http://minio.ipaas-storage:9000
    s3.access-key: minioadmin
    s3.secret-key: MinIO@dmin123
    s3.path.style.access: "true"
    execution.checkpointing.interval: "60000"  # 1 min
    execution.checkpointing.mode: EXACTLY_ONCE
  serviceAccount: flink-sa
  jobManager:
    resource:
      memory: "1024m"
      cpu: 0.5
  taskManager:
    replicas: 2
    resource:
      memory: "2048m"
      cpu: 1.0
```

## URLs et accès

| Endpoint | URL |
|----------|-----|
| Flink Dashboard | http://flink.ipaas.local |
| REST API | http://flink.ipaas.local/v1/jobs |
| Via port-forward | http://localhost:8081 |

```bash
kubectl port-forward svc/ipaas-flink-cluster-rest 8081:8081 -n ipaas-processing
```

## Vérification du fonctionnement

```bash
# 1. Statut du cluster Flink
kubectl get flinkdeployment -n ipaas-processing
kubectl get pods -n ipaas-processing

# 2. Jobs en cours via API REST
curl http://localhost:8081/v1/jobs
curl http://localhost:8081/v1/jobs/overview

# 3. Métriques des TaskManagers
curl http://localhost:8081/taskmanagers

# 4. Checkpoints
curl http://localhost:8081/v1/jobs/<job-id>/checkpoints

# 5. Logs du JobManager
kubectl logs -n ipaas-processing -l component=jobmanager --tail=100
```

## Troubleshooting connu

### Problème 1 : Job en FAILING loop (checkpoint timeout)

```bash
# Le checkpoint ne peut pas écrire dans MinIO
curl http://localhost:8081/v1/jobs/<job-id>/exceptions

# Vérifier la connectivité MinIO depuis le TaskManager
kubectl exec -n ipaas-processing deploy/ipaas-flink-cluster-taskmanager -- \
  curl -I http://minio.ipaas-storage:9000/processed-data/

# Fix : vérifier que le bucket existe
mc alias set ipaas http://localhost:9000 minioadmin MinIO@dmin123
mc mb ipaas/processed-data
```

### Problème 2 : Flink Operator non démarré

```bash
kubectl get pods -n ipaas-processing -l app.kubernetes.io/name=flink-kubernetes-operator
kubectl logs -n ipaas-processing -l app.kubernetes.io/name=flink-kubernetes-operator

# Réinstaller l'opérateur
helm install flink-kubernetes-operator \
  oci://ghcr.io/apache/flink-kubernetes-operator \
  --namespace ipaas-processing \
  --create-namespace
```

### Problème 3 : Backpressure élevée

```bash
# Vérifier le backpressure dans le dashboard Flink
# http://localhost:8081 → Jobs → [job] → SubTasks → Backpressure

# Augmenter la parallelisme
kubectl patch flinkdeployment ipaas-flink-cluster -n ipaas-processing \
  --type merge \
  -p '{"spec":{"taskManager":{"replicas":4}}}'
```
