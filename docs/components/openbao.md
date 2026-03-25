# OpenBao 2.5 — Secrets Manager

## Pourquoi ce choix ?

OpenBao est un fork open source de HashiCorp Vault créé après le changement de licence de Vault en BUSL (Business Source License) en 2023. Il maintient la compatibilité API complète avec Vault tout en restant sous licence Mozilla Public License 2.0. Pour un iPaaS, centraliser les secrets (credentials Kafka, MinIO, API keys, certificats TLS) dans un vault est indispensable pour éviter les secrets en clair dans les manifests Kubernetes ou les dépôts git.

OpenBao gère les secrets de façon dynamique : les credentials de base de données peuvent être générés à la volée avec une durée de vie limitée, les certificats TLS sont émis via un moteur PKI intégré, et les secrets sont automatiquement révoqués à l'expiration du lease.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **OpenBao 2.5** | Fork Vault, MPL-2.0, API compatible, Dynamic secrets, PKI intégré | Nouveau projet (fork 2024), petite communauté relative | ✅ **Retenu** |
| HashiCorp Vault | Mature, large communauté, enterprise features | BUSL depuis 2023 (restrictions commerciales) | ❌ Licence |
| Kubernetes Secrets | Natif K8s, simple | En clair en base64, pas de rotation, pas d'audit | ❌ Insuffisant |
| AWS Secrets Manager | Managé, rotation automatique | Lock-in AWS, coût | ❌ |
| Sealed Secrets (Bitnami) | Chiffrement K8s natif | Pas de rotation dynamique, pas de PKI | ❌ |
| External Secrets Operator | Synchronise secrets cloud → K8s | Dépend d'un backend externe | ❌ Complexité |

## Architecture — Modèle de secrets

```mermaid
graph TB
    subgraph OpenBao["OpenBao 2.5"]
        subgraph Engines["Secret Engines"]
            KV[KV v2\n/secret/ipaas/*\nSecrets statiques]
            PKI[PKI Engine\n/pki/*\nCertificats TLS]
            DYNAMIC[Database Engine\n/database/*\nCredentials dynamiques]
            TRANSIT[Transit Engine\n/transit/*\nChiffrement à la volée]
        end
        subgraph Auth["Auth Methods"]
            TOKEN[Token Auth\nDev local]
            K8S_AUTH[Kubernetes Auth\nServiceAccount JWT]
            APPROLE[AppRole Auth\nServices externes]
        end
        subgraph Policies["Policies RBAC"]
            POL_KAFKA[kafka-policy\nread: secret/ipaas/kafka]
            POL_MINIO[minio-policy\nread: secret/ipaas/minio]
            POL_NIFI[nifi-policy\nread: secret/ipaas/*]
            POL_ADMIN[admin-policy\nread+write: secret/*]
        end
        AUDIT[Audit Backend\n→ MinIO audit-logs/openbao/]
    end

    subgraph Consumers["Consommateurs de secrets"]
        APISIX_C[APISIX\nK8s Auth → kafka-policy]
        NIFI_C[NiFi\nK8s Auth → nifi-policy]
        FLINK_C[Flink\nK8s Auth → kafka-policy + minio-policy]
        ADMIN_C[Admin\nToken Auth → admin-policy]
    end

    APISIX_C -->|GET /secret/data/ipaas/kafka| KV
    NIFI_C -->|GET /secret/data/ipaas/*| KV
    FLINK_C -->|GET /secret/data/ipaas/minio| KV
    PKI -->|Émet certificats| APISIX_C & NIFI_C & FLINK_C
    K8S_AUTH -.->|Valide ServiceAccount| APISIX_C & NIFI_C & FLINK_C
    TOKEN -.->|Valide token| ADMIN_C
    ALL -->|Log accès| AUDIT
```

## Configuration dans ce projet

### Initialisation et unsealing

```bash
# En dev local, OpenBao démarre en mode "dev" (auto-unseal, token=root-token-local)
# En production, utiliser le mode production avec unsealing manuel ou auto-unseal KMS

# Port-forward pour accès local
kubectl port-forward svc/openbao 8200:8200 -n ipaas-security

export VAULT_ADDR=http://localhost:8200
export VAULT_TOKEN=root-token-local  # Token de développement uniquement

# Vérifier le statut
bao status
```

### Seeding initial des secrets

```bash
# Activer le moteur KV v2
bao secrets enable -path=secret kv-v2

# Créer les secrets iPaaS
bao kv put secret/ipaas/kafka \
  bootstrap-servers="ipaas-kafka-kafka-bootstrap.ipaas-transport:9092" \
  bootstrap-servers-tls="ipaas-kafka-kafka-bootstrap.ipaas-transport:9093"

bao kv put secret/ipaas/minio \
  access-key="minioadmin" \
  secret-key="MinIO@dmin123" \
  endpoint="http://minio.ipaas-storage:9000"

bao kv put secret/ipaas/apisix \
  admin-key="edd1c9f034335f136f87ad84b625c8f1"

bao kv put secret/ipaas/partners/partner-001 \
  api-key="partner-001-api-key-abc123" \
  rate-limit="100"

# Activer le moteur PKI
bao secrets enable pki
bao secrets tune -max-lease-ttl=87600h pki
bao write pki/root/generate/internal \
  common_name="ipaas.local" ttl=87600h
```

### Politique pour NiFi

```hcl
# nifi-policy.hcl
path "secret/data/ipaas/*" {
  capabilities = ["read", "list"]
}

path "secret/metadata/ipaas/*" {
  capabilities = ["read", "list"]
}

path "pki/issue/ipaas-services" {
  capabilities = ["create", "update"]
}
```

```bash
bao policy write nifi-policy nifi-policy.hcl
```

## URLs et accès

| Endpoint | URL | Credentials |
|----------|-----|-------------|
| OpenBao UI | http://openbao.ipaas.local | Token: root-token-local |
| API REST | http://openbao.ipaas.local/v1 | X-Vault-Token header |
| Via port-forward | http://localhost:8200 | — |

```bash
kubectl port-forward svc/openbao 8200:8200 -n ipaas-security
```

## Vérification du fonctionnement

```bash
export VAULT_ADDR=http://localhost:8200
export VAULT_TOKEN=root-token-local

# 1. Statut général
bao status

# 2. Lister les secret engines
bao secrets list

# 3. Lister les secrets iPaaS
bao kv list secret/ipaas/

# 4. Lire un secret spécifique
bao kv get secret/ipaas/kafka

# 5. Vérifier les politiques
bao policy list
bao policy read nifi-policy

# 6. Tester l'auth Kubernetes
bao auth list

# 7. Vérifier les leases actifs
bao list sys/leases/lookup/secret/data/ipaas/

# 8. Audit log
bao audit list
```

## Troubleshooting connu

### Problème 1 : OpenBao sealed après redémarrage

```bash
# En mode production (pas dev), OpenBao nécessite unseal au démarrage
kubectl logs -n ipaas-security deploy/openbao | grep "Vault is sealed"

# Unseal avec les clés (générées à l'initialisation)
export VAULT_ADDR=http://localhost:8200
bao operator unseal <clé-1>
bao operator unseal <clé-2>
bao operator unseal <clé-3>

# Pour le dev local, redémarrer en mode dev (auto-unseal)
kubectl set env deploy/openbao BAO_DEV=true -n ipaas-security
```

### Problème 2 : Permission denied pour un service

```bash
# Vérifier quelle politique s'applique
bao token lookup

# Vérifier si le ServiceAccount K8s est bien configuré
kubectl get serviceaccount -n ipaas-orchestration nifi-sa

# Re-configurer l'auth K8s
bao write auth/kubernetes/role/nifi-role \
  bound_service_account_names=nifi-sa \
  bound_service_account_namespaces=ipaas-orchestration \
  policies=nifi-policy \
  ttl=1h
```

### Problème 3 : Secret non trouvé (path incorrect)

```bash
# En KV v2, le path inclut "data"
bao kv get secret/ipaas/kafka  # Correct
# Équivaut à GET /v1/secret/data/ipaas/kafka via API REST

# Lister pour trouver le bon path
bao kv list secret/ipaas/
bao kv list secret/ipaas/partners/
```
