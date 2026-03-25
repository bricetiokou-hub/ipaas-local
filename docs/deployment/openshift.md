# Migration vers OpenShift (OCP)

## Différences clés OCP vs Kubernetes standard

OpenShift impose des contraintes de sécurité supplémentaires via les **Security Context Constraints (SCC)** qui remplacent les PodSecurityPolicies Kubernetes. Chaque pod doit respecter les contraintes de l'UID, du filesystem, des capabilities réseau définies dans la SCC assignée.

```mermaid
graph TD
    A[Manifest K8s standard] --> B{OCP SCC Check}
    B -->|UID root 0| C[Rejeté — restricted-v2]
    B -->|UID arbitraire| D[Accepté — restricted-v2]
    C --> E[Fix: runAsUser non root\nou SCC anyuid]
    D --> F[Pod démarré]
    E --> F
```

## Adaptations requises par composant

### Kafka (Strimzi)

Strimzi supporte OpenShift nativement. L'opérateur Strimzi gère automatiquement les SCCs.

```bash
# Installer Strimzi avec support OCP
helm install strimzi-operator oci://quay.io/strimzi-helm-charts/strimzi-kafka-operator \
  --namespace ipaas-transport \
  --set watchNamespaces="{ipaas-transport}" \
  --set securityContext.runAsNonRoot=true

# Le CR Kafka ne nécessite pas de modification pour OCP
# Strimzi s'adapte automatiquement
```

### NiFi — SCC anyuid requise

NiFi requiert de tourner en tant qu'UID spécifique (1000).

```bash
# Créer une SCC personnalisée ou utiliser anyuid
oc adm policy add-scc-to-serviceaccount anyuid \
  system:serviceaccount:ipaas-orchestration:nifi-sa
```

```yaml
# Ajout dans le values NiFi pour OCP
nifi:
  securityContext:
    runAsUser: 1000
    runAsGroup: 1000
    fsGroup: 1000
  podSecurityContext:
    runAsNonRoot: true
```

### MinIO — Ajustement UID

```yaml
minio:
  securityContext:
    runAsUser: 1000
    runAsNonRoot: true
  containerSecurityContext:
    runAsUser: 1000
    allowPrivilegeEscalation: false
    capabilities:
      drop: ["ALL"]
```

### APISIX — Routes vs Ingress

OpenShift utilise des **Routes** au lieu des **Ingress** (bien que les deux soient supportés depuis OCP 4.x).

```yaml
# Utiliser l'Ingress standard (recommandé)
apisix:
  ingress:
    enabled: true
    ingressClassName: openshift-default
    annotations:
      route.openshift.io/termination: edge
```

## Script de déploiement OCP

```bash
# Se connecter à OCP
oc login --token=<token> --server=https://api.cluster.company.com:6443

# Créer les projets (namespaces OCP)
for ns in ipaas-transport ipaas-monitoring ipaas-storage ipaas-processing \
           ipaas-orchestration ipaas-gateway ipaas-security ipaas-governance; do
  oc new-project $ns --description="iPaaS - $ns" || oc project $ns
done

# Appliquer les SCC nécessaires
oc adm policy add-scc-to-serviceaccount anyuid \
  system:serviceaccount:ipaas-orchestration:nifi-sa
oc adm policy add-scc-to-serviceaccount anyuid \
  system:serviceaccount:ipaas-storage:minio-sa

# Déployer avec le values OCP
./scripts/deploy-k8s.sh \
  --domain apps.cluster.company.com \
  --storage-class ocs-storagecluster-ceph-rbd \
  --ingress-class openshift-default \
  --values-file helm/values-openshift.yaml
```

## Gestion des images (ImageStreams)

OpenShift peut nécessiter de pousser les images dans le registry interne pour les environnements air-gap.

```bash
# Login au registry OCP
oc registry login

# Tag et push des images
docker pull confluentinc/cp-kafka:7.6.0
docker tag confluentinc/cp-kafka:7.6.0 \
  image-registry.openshift-image-registry.svc:5000/ipaas-transport/cp-kafka:7.6.0
docker push image-registry.openshift-image-registry.svc:5000/ipaas-transport/cp-kafka:7.6.0
```

## GitOps avec ArgoCD sur OCP

```yaml
# Application ArgoCD pour le déploiement GitOps
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: ipaas-production
  namespace: openshift-gitops
spec:
  project: default
  source:
    repoURL: https://github.com/your-org/ipaas-local
    targetRevision: main
    path: helm
    helm:
      valueFiles:
        - values-openshift.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: ipaas-system
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```
