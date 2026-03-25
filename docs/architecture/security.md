# Modèle de Sécurité iPaaS

## Principes Zero Trust

L'iPaaS local applique les principes **Zero Trust** : aucune communication n'est approuvée par défaut, chaque service doit s'authentifier avant d'accéder aux ressources.

```mermaid
graph TD
    subgraph Perimeter["Périmètre externe"]
        EXT[Client externe\napp-partenaire]
    end

    subgraph Gateway["APISIX — Point d'entrée unique"]
        AUTH_PLUGIN[Plugin: jwt-auth\nou key-auth]
        RL_PLUGIN[Plugin: limit-count\nrate limiting]
        LOG_PLUGIN[Plugin: http-logger\naudit log]
    end

    subgraph Secrets["OpenBao — Source de vérité"]
        KV_ENGINE[KV v2\nAPI Keys, Passwords]
        PKI_ENGINE[PKI Engine\nCertificats TLS]
        DYNAMIC[Dynamic Secrets\nDB credentials]
    end

    subgraph Internal["Services internes — mTLS"]
        KAFKA_TLS[Kafka\nmTLS listener :9093]
        NIFI_TLS[NiFi\nHTTPS :8443]
        MINIO_TLS[MinIO\nTLS :9000]
        OM_TLS[OpenMetadata\nHTTPS]
    end

    EXT -->|HTTPS + API Key| AUTH_PLUGIN
    AUTH_PLUGIN -->|Vérifie| KV_ENGINE
    AUTH_PLUGIN --> RL_PLUGIN
    RL_PLUGIN --> LOG_PLUGIN
    LOG_PLUGIN -->|Requête autorisée| KAFKA_TLS

    PKI_ENGINE -.->|Émet certificats| KAFKA_TLS & NIFI_TLS & MINIO_TLS & OM_TLS
    DYNAMIC -.->|Credentials temporaires| NIFI_TLS & KAFKA_TLS
```

## Authentification par service

| Service | Méthode auth entrante | Méthode auth sortante |
|---------|----------------------|----------------------|
| **APISIX** | JWT (app interne) / API Key (partenaires) | mTLS vers Kafka |
| **Kafka** | mTLS (certificats Strimzi) | — |
| **NiFi** | OIDC/LDAP (UI) | mTLS (Kafka), TLS (MinIO) |
| **Flink** | Kubernetes RBAC | mTLS (Kafka), TLS (MinIO) |
| **MinIO** | Access Key / Secret Key | — |
| **OpenBao** | Token (root/app-role) | — |
| **OpenMetadata** | Basic Auth / OIDC | API tokens (services) |

## Gestion des secrets avec OpenBao

### Hiérarchie des paths

```
secret/
├── ipaas/
│   ├── kafka/
│   │   ├── bootstrap-servers    → "ipaas-kafka-kafka-bootstrap:9093"
│   │   └── sasl-password        → [généré]
│   ├── minio/
│   │   ├── access-key           → "minioadmin"
│   │   └── secret-key           → "MinIO@dmin123"
│   ├── apisix/
│   │   └── admin-key            → [généré]
│   ├── partners/
│   │   ├── partner-001-key      → [généré]
│   │   └── partner-002-key      → [généré]
│   └── openmetadata/
│       └── admin-password       → "Admin1234"
```

### Récupération des secrets (exemple NiFi)

```bash
# Via CLI OpenBao
export VAULT_ADDR=http://openbao.ipaas.local
export VAULT_TOKEN=root-token-local

bao kv get secret/ipaas/kafka/bootstrap-servers
bao kv get secret/ipaas/minio/access-key

# Via API REST
curl -H "X-Vault-Token: $VAULT_TOKEN" \
  $VAULT_ADDR/v1/secret/data/ipaas/minio | jq .data.data
```

## RBAC Kubernetes

Chaque composant dispose d'un ServiceAccount avec les permissions minimales requises :

```yaml
# Exemple : NiFi ServiceAccount
apiVersion: v1
kind: ServiceAccount
metadata:
  name: nifi-sa
  namespace: ipaas-orchestration
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: nifi-role
  namespace: ipaas-orchestration
rules:
  - apiGroups: [""]
    resources: ["secrets", "configmaps"]
    verbs: ["get", "list"]
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch"]
```

## Chiffrement des données

| Couche | Mécanisme | Standard |
|--------|-----------|---------|
| **Transit** (inter-services) | TLS 1.3 / mTLS | TLS 1.3 minimum |
| **Kafka** (producers/consumers) | mTLS (Strimzi cert-manager) | X.509 |
| **MinIO** (S3 API) | TLS 1.3 | AES-256 |
| **Repos** (MinIO buckets) | SSE-S3 (MinIO KMS) | AES-256-GCM |
| **Secrets** (OpenBao) | AES-256-GCM | Shamir Secret Sharing |
| **Kubernetes Secrets** | etcd encryption at rest | AES-CBC |

## Audit et traçabilité

```mermaid
flowchart LR
    A[Requête HTTP] -->|Access log| B[APISIX Logger]
    B --> C[Kafka Topic\naudit.access.log]
    D[Kafka produce/consume] -->|Broker log| E[Kafka Audit Log]
    E --> C
    F[OpenBao accès secrets] -->|Audit log| G[OpenBao Audit Backend]
    G --> H[MinIO\naudit-logs/openbao/]
    C --> I[OpenMetadata\nData Lineage]
    H --> I
```

Tous les accès aux données (APISIX, Kafka, OpenBao) sont journalisés et envoyés dans MinIO pour rétention 90 jours minimum.
