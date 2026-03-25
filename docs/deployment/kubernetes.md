# Déploiement sur Kubernetes existant

Ce guide couvre le déploiement de la stack iPaaS sur un cluster Kubernetes existant (EKS, AKS, GKE, bare-metal).

## Prérequis cluster

| Ressource | Minimum | Recommandé |
|-----------|---------|------------|
| Kubernetes | >= 1.27 | >= 1.29 |
| RAM disponible | 16 GB | 32 GB |
| CPU disponible | 8 vCPU | 16 vCPU |
| Stockage | 100 GB | 250 GB |
| StorageClass par défaut | Requis | — |
| Ingress Controller | Requis (nginx/HAProxy/ALB) | — |
| cert-manager | Requis v1.x | — |

## Déploiement rapide

```bash
# Cloner le repo
git clone https://github.com/your-org/ipaas-local.git
cd ipaas-local

# Déployer sur le cluster courant (context kubectl configuré)
./scripts/deploy-k8s.sh \
  --domain mondomaine.com \
  --storage-class gp3 \
  --ingress-class nginx

# Déploiement minimal (sans OpenMetadata et NiFi)
./scripts/deploy-k8s.sh \
  --domain prod.internal \
  --skip-openmetadata \
  --skip-nifi
```

## Adaptation par type de cluster

### AWS EKS

```bash
./scripts/deploy-k8s.sh \
  --domain mycompany.com \
  --storage-class gp3 \
  --ingress-class alb \
  --values-file helm/values-eks.yaml
```

```yaml
# helm/values-eks.yaml
kafka:
  storage:
    class: gp3
minio:
  persistence:
    storageClass: gp3
apisix:
  service:
    type: LoadBalancer
    annotations:
      service.beta.kubernetes.io/aws-load-balancer-type: "external"
      service.beta.kubernetes.io/aws-load-balancer-nlb-target-type: "ip"
```

### Azure AKS

```bash
./scripts/deploy-k8s.sh \
  --domain mycompany.azure.com \
  --storage-class managed-premium \
  --ingress-class azure/application-gateway
```

### GKE

```bash
./scripts/deploy-k8s.sh \
  --domain mycompany.gcp.com \
  --storage-class premium-rwo \
  --ingress-class gce
```

### Bare-metal / On-premises

```bash
# Installer MetalLB pour LoadBalancer support
helm upgrade --install metallb metallb/metallb \
  --namespace metallb-system --create-namespace

# Configurer une plage d'IPs
kubectl apply -f - <<EOF
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: ipaas-pool
  namespace: metallb-system
spec:
  addresses:
  - 192.168.1.200-192.168.1.220
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: ipaas-l2
  namespace: metallb-system
EOF

./scripts/deploy-k8s.sh \
  --domain prod.local \
  --storage-class longhorn
```

## Helm values par environnement

```bash
# Créer un fichier values personnalisé
cat > my-values.yaml << 'EOF'
global:
  domain: mycompany.com
  storageClass: gp3
  ingressClass: nginx
  tlsEnabled: true

kafka:
  replicas: 3
  storage:
    size: 100Gi

minio:
  mode: distributed
  replicas: 4
  persistence:
    size: 100Gi

openmetadata:
  enabled: true
  elasticsearch:
    resources:
      limits:
        memory: 4Gi
EOF

helm upgrade --install ipaas helm/ \
  --namespace ipaas-system \
  --create-namespace \
  -f my-values.yaml
```

## Vérification post-déploiement

```bash
# Vérifier tous les pods
kubectl get pods -A | grep ipaas

# Vérifier les Ingress
kubectl get ingress -A | grep ipaas

# Tester la connectivité
curl -I https://kafka-ui.mycompany.com
curl -I https://minio.mycompany.com

# Vérifier Kafka
kubectl run kafka-test --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 \
  -n ipaas-transport \
  -- kafka-topics.sh \
  --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
  --list
```
