# Confluent Schema Registry 7.6

## Pourquoi ce choix ?

Le Schema Registry est le composant qui garantit la **compatibilité des messages** entre producteurs et consommateurs Kafka. Sans lui, un changement de format de données côté producteur peut silencieusement casser tous les consommateurs. Le Schema Registry centralise la définition des schémas (Avro, JSON Schema, Protobuf) et valide chaque message à la production.

Confluent Schema Registry 7.6 a été retenu car il est l'implémentation de référence, la plus mature, avec le plus grand nombre de connecteurs compatibles. Il est distribué sous licence Apache 2.0 pour les fonctionnalités de base (sans les features Confluent Platform).

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **Confluent Schema Registry 7.6** | Standard de facto, Avro/JSON/Protobuf, API REST stable, compatibilité Flink/NiFi | Interface UI limitée (nécessite Kafka UI) | ✅ **Retenu** |
| Apicurio Registry | Interface UI riche, support OAS 3.x, Apache License | Moins de connecteurs natifs, moins testé en prod | ❌ Alternative valide |
| AWS Glue Schema Registry | Managé AWS, intégration MSK native | Lock-in AWS, pas disponible en local | ❌ |
| Karapace | Compatible API Confluent SR, open source pur | Moins de fonctionnalités, moins stable | ❌ |

## Architecture — Cycle de vie des schémas

```mermaid
sequenceDiagram
    participant P as Producer (APISIX)
    participant SR as Schema Registry
    participant K as Kafka Broker
    participant C as Consumer (NiFi/Flink)

    Note over P,SR: Première production — enregistrement du schéma
    P->>SR: POST /subjects/exchange.erp.finance-value/versions\n{schema: "...Avro..."}
    SR->>SR: Vérifier compatibilité\n(BACKWARD par défaut)
    SR-->>P: {id: 1}

    Note over P,K: Production du message
    P->>K: Magic byte(0) + Schema ID(4B) + Avro payload
    K->>K: Stocker message

    Note over K,C: Consommation
    C->>K: Poll messages
    K-->>C: Magic byte(0) + Schema ID(1) + Avro payload
    C->>SR: GET /schemas/ids/1
    SR-->>C: {schema: "...Avro..."}
    C->>C: Désérialiser avec schéma

    Note over SR: Évolution du schéma (ajout champ optionnel)
    P->>SR: POST /subjects/.../versions\n{schema: "...Avro v2..."}
    SR->>SR: Validate: BACKWARD compat OK\n(nouveau champ avec default)
    SR-->>P: {id: 2}
```

## Modes de compatibilité

| Mode | Description | Cas d'usage |
|------|-------------|-------------|
| **BACKWARD** (défaut) | Nouveau schéma peut lire anciens messages | Ajout de champs optionnels |
| **FORWARD** | Ancien schéma peut lire nouveaux messages | Suppression de champs optionnels |
| **FULL** | Bidirectionnel | Combinaison des deux |
| **NONE** | Aucune validation | Développement uniquement |

## Configuration dans ce projet

```yaml
# Helm values
schemaRegistry:
  image: confluentinc/cp-schema-registry:7.6.0
  replicaCount: 1
  environment:
    SCHEMA_REGISTRY_HOST_NAME: schema-registry
    SCHEMA_REGISTRY_KAFKASTORE_BOOTSTRAP_SERVERS: >-
      PLAINTEXT://ipaas-kafka-kafka-bootstrap.ipaas-transport:9092
    SCHEMA_REGISTRY_LISTENERS: http://0.0.0.0:8081
    SCHEMA_REGISTRY_SCHEMA_COMPATIBILITY_LEVEL: BACKWARD
    SCHEMA_REGISTRY_KAFKASTORE_TOPIC: _schemas
    SCHEMA_REGISTRY_KAFKASTORE_TOPIC_REPLICATION_FACTOR: "3"
  resources:
    requests:
      memory: 512Mi
      cpu: 250m
    limits:
      memory: 1Gi
      cpu: 500m
```

## URLs et accès

| Endpoint | URL |
|----------|-----|
| API REST Schema Registry | http://schema-registry.ipaas.local |
| Via kubectl port-forward | http://localhost:8081 |

```bash
# Port-forward
kubectl port-forward svc/schema-registry 8081:8081 -n ipaas-monitoring
```

## Vérification du fonctionnement

```bash
# 1. Lister tous les sujets enregistrés
curl http://localhost:8081/subjects

# 2. Lister les versions d'un sujet
curl http://localhost:8081/subjects/exchange.erp.finance-value/versions

# 3. Récupérer un schéma par ID
curl http://localhost:8081/schemas/ids/1

# 4. Enregistrer un schéma Avro manuellement
curl -X POST http://localhost:8081/subjects/exchange.erp.finance-value/versions \
  -H "Content-Type: application/vnd.schemaregistry.v1+json" \
  -d '{
    "schema": "{\"type\":\"record\",\"name\":\"Commande\",\"namespace\":\"com.ipaas.erp\",\"fields\":[{\"name\":\"commande_id\",\"type\":\"string\"},{\"name\":\"client_id\",\"type\":\"string\"},{\"name\":\"total\",\"type\":\"double\"},{\"name\":\"timestamp\",\"type\":\"long\"}]}"
  }'

# 5. Tester la compatibilité d'un nouveau schéma
curl -X POST http://localhost:8081/compatibility/subjects/exchange.erp.finance-value/versions/latest \
  -H "Content-Type: application/vnd.schemaregistry.v1+json" \
  -d '{"schema": "..."}'

# 6. Supprimer un sujet (soft delete)
curl -X DELETE http://localhost:8081/subjects/exchange.erp.finance-value
```

## Troubleshooting connu

### Problème 1 : Schema not found (ID inconnu)

```bash
# Le Schema Registry a redémarré et le topic _schemas est vide
kubectl logs -n ipaas-monitoring deploy/schema-registry | grep ERROR

# Vérifier que le topic _schemas existe
kubectl run kafka-check --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-topics.sh --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --describe --topic _schemas
```

### Problème 2 : Incompatible schema error

```
Schema being registered is incompatible with an earlier schema; error code: 409
```

**Fix** : Changer temporairement le niveau de compatibilité pour la migration :

```bash
curl -X PUT http://localhost:8081/config/exchange.erp.finance-value \
  -H "Content-Type: application/vnd.schemaregistry.v1+json" \
  -d '{"compatibility": "NONE"}'
# Enregistrer le nouveau schéma
# Puis remettre BACKWARD
curl -X PUT http://localhost:8081/config/exchange.erp.finance-value \
  -H "Content-Type: application/vnd.schemaregistry.v1+json" \
  -d '{"compatibility": "BACKWARD"}'
```