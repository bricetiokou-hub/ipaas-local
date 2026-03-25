# Kafka UI — Interface de monitoring Kafka

## Pourquoi ce choix ?

Kafka UI (by Provectus) a été retenu comme interface de supervision Kafka pour sa légèreté (image ~150MB vs AKHQ ~300MB), sa support natif du Schema Registry Confluent, son interface React moderne et son déploiement simple (1 pod, 1 ConfigMap). Il permet de visualiser les topics, messages, consumer groups et métriques sans configuration complexe.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **Kafka UI (Provectus)** | Léger, UI moderne, Schema Registry intégré, open source | Moins de features enterprise | ✅ **Retenu** |
| AKHQ | Très complet, multi-cluster, ACL management | Plus lourd, interface moins intuitive | ❌ Alternative valide |
| Conduktor | UI très complète, tests intégrés | Freemium (features limitées en gratuit) | ❌ |
| Kafdrop | Ultra-léger, simple | Interface datée, fonctionnalités limitées | ❌ |
| Confluent Control Center | Feature-complet | Licence commerciale requise | ❌ |

## Configuration dans ce projet

```yaml
# Helm values
kafkaUi:
  image: provectuslabs/kafka-ui:latest
  env:
    KAFKA_CLUSTERS_0_NAME: ipaas-local
    KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: >-
      ipaas-kafka-kafka-bootstrap.ipaas-transport:9092
    KAFKA_CLUSTERS_0_SCHEMAREGISTRY: >-
      http://schema-registry.ipaas-monitoring:8081
    KAFKA_CLUSTERS_0_READONLY: "false"
    AUTH_TYPE: disabled   # En local uniquement
  resources:
    requests:
      memory: 256Mi
      cpu: 100m
    limits:
      memory: 512Mi
      cpu: 500m
```

## URLs et accès

| Endpoint | URL |
|----------|-----|
| Kafka UI | http://kafka-ui.ipaas.local |
| Via port-forward | http://localhost:8080 |

```bash
kubectl port-forward svc/kafka-ui 8080:8080 -n ipaas-monitoring
```

## Fonctionnalités utilisées

- **Topics** : Création, suppression, configuration des rétentions
- **Messages** : Lecture des messages avec désérialisation Avro automatique
- **Consumer Groups** : Suivi du lag par groupe et par partition
- **Schema Registry** : Visualisation des schémas enregistrés
- **Brokers** : Métriques JMX des brokers (CPU, mémoire, réseau)

## Vérification du fonctionnement

```bash
# Accéder à l'interface
open http://kafka-ui.ipaas.local

# Via API REST de Kafka UI
curl http://kafka-ui.ipaas.local/api/clusters
curl http://kafka-ui.ipaas.local/api/clusters/ipaas-local/topics
curl http://kafka-ui.ipaas.local/api/clusters/ipaas-local/consumer-groups
```

## Troubleshooting connu

### Kafka UI ne peut pas se connecter à Kafka

```bash
kubectl logs -n ipaas-monitoring deploy/kafka-ui | grep -i "error\|refused\|timeout"

# Vérifier la résolution DNS entre namespaces
kubectl run dns-test --rm -it --restart=Never \
  --image=busybox -n ipaas-monitoring \
  -- nslookup ipaas-kafka-kafka-bootstrap.ipaas-transport.svc.cluster.local
```