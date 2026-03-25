# MinIO — Object Storage S3-compatible

## Pourquoi ce choix ?

MinIO est le choix évident pour un stockage objet S3-compatible en environnement Kubernetes. Il est entièrement open source (sous licence AGPL-3.0 pour la version community), haute performance (il détient des records de benchmark S3), et dispose d'une compatibilité totale avec l'API AWS S3 — permettant de migrer vers AWS S3 en production sans changer le code applicatif.

Pour l'iPaaS, MinIO sert de couche de stockage persistant pour : les données brutes reçues par NiFi, les résultats de traitement Flink (format Parquet), les archives d'audit et les backups des configurations.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **MinIO** | S3-compatible, haute performance, opérateur K8s, console UI | Licence AGPL (commercial = payant au-delà de 1TB) | ✅ **Retenu** |
| Ceph (Rook) | Production-grade, multi-protocol (S3+RBD+CephFS) | Très complexe à opérer, lent à démarrer | ❌ Sur-dimensionné |
| Rook-Ceph | Opérateur K8s pour Ceph | Même complexité que Ceph | ❌ |
| Longhorn | Block storage K8s simple | Pas d'API S3 native | ❌ Cas d'usage différent |
| AWS S3 | Managé, infiniment scalable | Lock-in AWS, coût, pas disponible en local | ❌ En production uniquement |
| SeaweedFS | Très performant, S3-compatible | Moins mature, communauté plus petite | ❌ |

## Architecture — Buckets et politiques

```mermaid
graph TB
    subgraph MinIO["MinIO — Déploiement 4 nœuds (erasure coding)"]
        subgraph Nodes["4 nœuds MinIO"]
            N1[minio-0\n20Gi PVC]
            N2[minio-1\n20Gi PVC]
            N3[minio-2\n20Gi PVC]
            N4[minio-3\n20Gi PVC]
        end
        subgraph Buckets["Buckets"]
            B1[raw-data/\nerp/ iot/ partenaire/\nRétention: 30 jours]
            B2[processed-data/\nfinance/ iot/ analytics/\nRétention: 90 jours]
            B3[audit-logs/\napisix/ openbao/ kafka/\nRétention: 365 jours]
            B4[backups/\nhelmcharts/ configs/\nRétention: indéfinie]
        end
    end

    subgraph Writers["Producteurs de données"]
        NIFI_W[NiFi\nraw-data/]
        FLINK_W[Flink\nprocessed-data/]
        APISIX_W[APISIX logger\naudit-logs/]
    end

    subgraph Readers["Consommateurs"]
        OM_R[OpenMetadata\nCrawl métadonnées]
        SPARK_R[Spark/Trino\nAnalytics SQL]
    end

    NIFI_W --> B1
    FLINK_W --> B2
    APISIX_W --> B3
    B1 & B2 --> OM_R
    B2 --> SPARK_R

    N1 <-->|Erasure coding| N2
    N2 <-->|Erasure coding| N3
    N3 <-->|Erasure coding| N4
```

## Configuration dans ce projet

```yaml
# Helm values
minio:
  mode: distributed
  replicas: 4
  persistence:
    size: 20Gi
    storageClass: local-path
  rootUser: minioadmin
  rootPassword: MinIO@dmin123
  resources:
    requests:
      memory: 512Mi
      cpu: 250m
    limits:
      memory: 2Gi
      cpu: 1000m
  buckets:
    - name: raw-data
      policy: none
      purge: false
    - name: processed-data
      policy: none
      purge: false
    - name: audit-logs
      policy: none
      purge: false
    - name: backups
      policy: none
      purge: false
  lifecycleRules:
    - bucket: raw-data
      expiry:
        days: 30
    - bucket: processed-data
      expiry:
        days: 90
    - bucket: audit-logs
      expiry:
        days: 365
```

## URLs et accès

| Endpoint | URL | Credentials |
|----------|-----|-------------|
| Console MinIO | http://minio.ipaas.local | minioadmin / MinIO@dmin123 |
| API S3 | http://minio-api.ipaas.local | Access Key / Secret Key |
| Via port-forward Console | http://localhost:9001 | — |
| Via port-forward API | http://localhost:9000 | — |

```bash
# Port-forward
kubectl port-forward svc/minio-console 9001:9001 -n ipaas-storage
kubectl port-forward svc/minio 9000:9000 -n ipaas-storage
```

## Vérification du fonctionnement

```bash
# 1. Installer le client mc (MinIO Client)
curl https://dl.min.io/client/mc/release/linux-amd64/mc -o /usr/local/bin/mc
chmod +x /usr/local/bin/mc

# 2. Configurer l'alias
mc alias set ipaas http://localhost:9000 minioadmin MinIO@dmin123

# 3. Lister les buckets
mc ls ipaas/

# 4. Tester upload/download
echo '{"test": "data", "timestamp": "2024-01-01"}' | \
  mc pipe ipaas/raw-data/test/test.json

mc cat ipaas/raw-data/test/test.json

# 5. Vérifier la santé du cluster MinIO
mc admin info ipaas

# 6. Vérifier l'état des nœuds
kubectl get pods -n ipaas-storage -l app=minio

# 7. Via API S3 (compatible AWS SDK)
aws s3 ls s3://raw-data/ \
  --endpoint-url http://localhost:9000 \
  --aws-access-key-id minioadmin \
  --aws-secret-access-key MinIO@dmin123
```

## Troubleshooting connu

### Problème 1 : MinIO en mode standalone au lieu de distributed

**Cause** : Moins de 4 nœuds disponibles sur le cluster k3d.

```bash
# Vérifier le nombre de nœuds
kubectl get nodes
kubectl get pods -n ipaas-storage

# Si < 4 pods running, passer en mode standalone pour le dev local
helm upgrade minio bitnami/minio -n ipaas-storage \
  --set mode=standalone \
  --set persistence.size=10Gi
```

### Problème 2 : PVC en Pending (no storage class)

```bash
kubectl get pvc -n ipaas-storage
kubectl describe pvc data-minio-0 -n ipaas-storage

# Vérifier les storage classes disponibles
kubectl get storageclass

# Sur k3d, local-path est disponible par défaut
kubectl get sc local-path
```

### Problème 3 : Accès refusé (Access Denied)

```bash
# Vérifier les credentials
mc admin user list ipaas
mc admin policy list ipaas

# Réinitialiser les credentials
kubectl get secret minio-credentials -n ipaas-storage -o yaml
```

### Problème 4 : Healing en cours (données récupérées)

```bash
# Vérifier le statut du healing
mc admin heal ipaas/raw-data --recursive --verbose

# Statut global
mc admin info ipaas | grep -i heal
```