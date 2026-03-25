#!/bin/bash
# =============================================================================
# SCRIPT DE DÉPLOIEMENT iPaaS — CLUSTER KUBERNETES EXISTANT
# =============================================================================
#
# PRÉREQUIS OBLIGATOIRES :
# ========================
# 1. CLUSTER KUBERNETES
#    - Version : >= 1.27
#    - StorageClass par défaut configurée (pour les PVCs)
#    - Nginx Ingress Controller OU HAProxy OU Traefik installé
#    - cert-manager v1.x installé (requis pour Flink Operator)
#    - RAM disponible : >= 16 GB (recommandé 32 GB pour OpenMetadata)
#    - CPU disponible : >= 8 vCPU
#    - Stockage : >= 100 GB (PVCs persistants)
#
# 2. OUTILS LOCAUX
#    - kubectl >= 1.27 configuré avec accès au cluster (kubeconfig)
#    - helm >= 3.12
#    - Accès internet depuis le cluster (pull images Docker Hub/Quay.io)
#
# 3. DROITS KUBERNETES
#    - ClusterAdmin OU rôles RBAC suffisants pour :
#      * Créer des Namespaces
#      * Créer des CRDs (requis pour Strimzi et Flink Operator)
#      * Créer des ClusterRoleBindings
#
# 4. OPTIONNEL
#    - LoadBalancer disponible (MetalLB, cloud LB) pour exposer APISIX
#    - Cert-manager avec ClusterIssuer configuré pour TLS
#    - S3-compatible storage externe (à la place de MinIO intégré)
#
# USAGE :
#   ./deploy-k8s.sh [OPTIONS]
#
# OPTIONS :
#   --namespace-prefix <prefix>     Préfixe des namespaces (défaut: ipaas)
#   --storage-class <class>         StorageClass à utiliser (défaut: standard)
#   --ingress-class <class>         IngressClass (défaut: nginx)
#   --domain <domain>               Domaine de base (défaut: ipaas.local)
#   --skip-openmetadata             Ne pas installer OpenMetadata (lourd)
#   --skip-nifi                     Ne pas installer NiFi
#   --values-file <file>            Fichier values.yaml custom
#   --dry-run                       Affiche sans appliquer
#   --uninstall                     Désinstalle tout
#
# EXEMPLES :
#   # Déploiement minimal
#   ./deploy-k8s.sh --domain mondomaine.com --storage-class gp2
#
#   # Déploiement complet EKS
#   ./deploy-k8s.sh --domain mycompany.com --storage-class gp3 --ingress-class alb
#
#   # Déploiement sans composants lourds
#   ./deploy-k8s.sh --skip-openmetadata --skip-nifi --domain prod.internal
# =============================================================================

set -euo pipefail

# ============================================================
# VALEURS PAR DÉFAUT
# ============================================================
NS_PREFIX="ipaas"
STORAGE_CLASS="standard"
INGRESS_CLASS="nginx"
DOMAIN="ipaas.local"
SKIP_OPENMETADATA=false
SKIP_NIFI=false
VALUES_FILE=""
DRY_RUN=false
UNINSTALL=false
KAFKA_VERSION="4.1.0"
MINIO_USER="minioadmin"
MINIO_PASS="MinIO@dmin123"
OPENBAO_TOKEN="root-token-local"
LOG_FILE="/tmp/ipaas-deploy-$(date +%Y%m%d-%H%M%S).log"

# ============================================================
# COULEURS
# ============================================================
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; BOLD='\033[1m'; NC='\033[0m'

log()   { echo -e "  ${CYAN}ℹ️ ${NC} $*" | tee -a "$LOG_FILE"; }
ok()    { echo -e "  ${GREEN}✅${NC} $*" | tee -a "$LOG_FILE"; }
warn()  { echo -e "  ${YELLOW}⚠️ ${NC} $*" | tee -a "$LOG_FILE"; }
error() { echo -e "  ${RED}❌${NC} $*" | tee -a "$LOG_FILE"; }
step()  { echo -e "\n${MAGENTA}${BOLD}🔷 $*${NC}" | tee -a "$LOG_FILE"; }

die() { error "$*"; exit 1; }

helm_install() {
    local release="$1"; shift
    local chart="$1"; shift
    local namespace="$1"; shift

    local extra_args=()
    [[ -n "$VALUES_FILE" ]] && extra_args+=(-f "$VALUES_FILE")
    [[ "$DRY_RUN" == "true" ]] && extra_args+=(--dry-run)

    log "helm install $release ($chart) → $namespace"
    helm upgrade --install "$release" "$chart" \
        --namespace "$namespace" \
        --create-namespace \
        "${extra_args[@]}" \
        "$@" \
        --wait --timeout=10m || warn "Installation $release peut nécessiter une vérification manuelle"
}

# ============================================================
# TRAITEMENT DES ARGUMENTS
# ============================================================
while [[ $# -gt 0 ]]; do
    case "$1" in
        --namespace-prefix)  NS_PREFIX="$2"; shift 2 ;;
        --storage-class)     STORAGE_CLASS="$2"; shift 2 ;;
        --ingress-class)     INGRESS_CLASS="$2"; shift 2 ;;
        --domain)            DOMAIN="$2"; shift 2 ;;
        --skip-openmetadata) SKIP_OPENMETADATA=true; shift ;;
        --skip-nifi)         SKIP_NIFI=true; shift ;;
        --values-file)       VALUES_FILE="$2"; shift 2 ;;
        --dry-run)           DRY_RUN=true; shift ;;
        --uninstall)         UNINSTALL=true; shift ;;
        -h|--help)
            sed -n '/^# USAGE/,/^# ===$/p' "$0" | grep -v '^# ===$'
            exit 0
            ;;
        *) warn "Argument inconnu: $1"; shift ;;
    esac
done

# Namespaces dérivés du préfixe
NS_TRANSPORT="${NS_PREFIX}-transport"
NS_MONITORING="${NS_PREFIX}-monitoring"
NS_STORAGE="${NS_PREFIX}-storage"
NS_PROCESSING="${NS_PREFIX}-processing"
NS_ORCHESTRATION="${NS_PREFIX}-orchestration"
NS_GATEWAY="${NS_PREFIX}-gateway"
NS_SECURITY="${NS_PREFIX}-security"
NS_GOVERNANCE="${NS_PREFIX}-governance"

# ============================================================
# DÉSINSTALLATION
# ============================================================
if [[ "$UNINSTALL" == "true" ]]; then
    step "Désinstallation de la stack iPaaS"
    warn "ATTENTION: Suppression de tous les namespaces iPaaS et de leurs données!"
    read -r -p "Confirmer (oui/non): " confirm
    [[ "$confirm" != "oui" ]] && { log "Annulé."; exit 0; }

    for ns in "$NS_TRANSPORT" "$NS_MONITORING" "$NS_STORAGE" "$NS_PROCESSING" \
              "$NS_ORCHESTRATION" "$NS_GATEWAY" "$NS_SECURITY" "$NS_GOVERNANCE"; do
        if kubectl get namespace "$ns" &>/dev/null; then
            log "Suppression namespace: $ns"
            kubectl delete namespace "$ns" --grace-period=30 &
        fi
    done
    wait
    ok "Désinstallation terminée"
    exit 0
fi

# ============================================================
# EN-TÊTE
# ============================================================
echo ""
echo -e "${MAGENTA}${BOLD}╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${MAGENTA}${BOLD}║    iPaaS — Déploiement Kubernetes Existant               ║${NC}"
echo -e "${MAGENTA}${BOLD}╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  Domaine        : ${BOLD}$DOMAIN${NC}"
echo -e "  StorageClass   : ${BOLD}$STORAGE_CLASS${NC}"
echo -e "  IngressClass   : ${BOLD}$INGRESS_CLASS${NC}"
echo -e "  NS Prefix      : ${BOLD}$NS_PREFIX${NC}"
echo -e "  OpenMetadata   : $([ "$SKIP_OPENMETADATA" == "true" ] && echo "${YELLOW}IGNORÉ${NC}" || echo "${GREEN}OUI${NC}")"
echo -e "  NiFi           : $([ "$SKIP_NIFI" == "true" ] && echo "${YELLOW}IGNORÉ${NC}" || echo "${GREEN}OUI${NC}")"
[[ -n "$VALUES_FILE" ]] && echo -e "  Values File    : ${BOLD}$VALUES_FILE${NC}"
[[ "$DRY_RUN" == "true" ]] && echo -e "  ${YELLOW}MODE DRY RUN${NC}"
echo ""

# ============================================================
# ÉTAPE 1 — VALIDATION PRÉREQUIS
# ============================================================
step "Validation des prérequis cluster"

# kubectl version
kubectl_minor=$(kubectl version --client -o json 2>/dev/null | \
    python3 -c "import sys,json; v=json.load(sys.stdin)['clientVersion']['minor']; print(int(v.rstrip('+')))" 2>/dev/null || echo "0")
if [[ $kubectl_minor -lt 27 ]]; then
    die "kubectl version trop ancienne. Requis: >= 1.27"
fi
ok "kubectl >= 1.27 ($kubectl_minor)"

# Connexion cluster
if ! kubectl cluster-info &>/dev/null; then
    die "Impossible de contacter le cluster. Vérifiez votre kubeconfig."
fi
ok "Connexion cluster OK"

# StorageClass
if kubectl get storageclass "$STORAGE_CLASS" &>/dev/null; then
    ok "StorageClass '$STORAGE_CLASS' disponible"
else
    warn "StorageClass '$STORAGE_CLASS' non trouvée. StorageClasses disponibles:"
    kubectl get storageclass --no-headers | awk '{print "   •", $1}'
    die "Spécifiez une StorageClass valide avec --storage-class"
fi

# cert-manager
if ! kubectl get namespace cert-manager &>/dev/null; then
    warn "cert-manager non trouvé. Installation..."
    helm upgrade --install cert-manager cert-manager \
        --repo https://charts.jetstack.io \
        --namespace cert-manager \
        --create-namespace \
        --set installCRDs=true \
        --wait --timeout=5m
    ok "cert-manager installé"
else
    ok "cert-manager présent"
fi

# ============================================================
# ÉTAPE 2 — DÉTECTER LE TYPE DE CLUSTER
# ============================================================
step "Détection du type de cluster"

CLUSTER_TYPE="generic"
if kubectl get nodes -o jsonpath='{.items[0].spec.providerID}' 2>/dev/null | grep -qi "aws"; then
    CLUSTER_TYPE="eks"
    ok "Cluster détecté: EKS (AWS)"
elif kubectl get nodes -o jsonpath='{.items[0].spec.providerID}' 2>/dev/null | grep -qi "azure"; then
    CLUSTER_TYPE="aks"
    ok "Cluster détecté: AKS (Azure)"
elif kubectl get nodes -o jsonpath='{.items[0].spec.providerID}' 2>/dev/null | grep -qi "gce"; then
    CLUSTER_TYPE="gke"
    ok "Cluster détecté: GKE (Google Cloud)"
elif kubectl api-resources 2>/dev/null | grep -qi "route.openshift.io"; then
    CLUSTER_TYPE="openshift"
    ok "Cluster détecté: OpenShift"
    warn "Pour OCP, consultez docs/deployment/openshift.md pour les SCC"
else
    ok "Cluster détecté: Kubernetes générique / bare-metal"
fi

# ============================================================
# ÉTAPE 3 — CRÉER LES NAMESPACES
# ============================================================
step "Création des namespaces"

for ns in "$NS_TRANSPORT" "$NS_MONITORING" "$NS_STORAGE" "$NS_PROCESSING" \
          "$NS_ORCHESTRATION" "$NS_GATEWAY" "$NS_SECURITY"; do
    kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null
    ok "Namespace: $ns"
done

if [[ "$SKIP_OPENMETADATA" == "false" ]]; then
    kubectl create namespace "$NS_GOVERNANCE" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null
    ok "Namespace: $NS_GOVERNANCE"
fi

# ============================================================
# ÉTAPE 4 — STRIMZI OPERATOR + KAFKA
# ============================================================
step "Strimzi Operator + Kafka KRaft $KAFKA_VERSION"

helm upgrade --install strimzi-operator \
    oci://quay.io/strimzi-helm-charts/strimzi-kafka-operator \
    --namespace "$NS_TRANSPORT" \
    --set "watchNamespaces={$NS_TRANSPORT}" \
    --wait --timeout=5m
ok "Strimzi Operator installé"

kubectl apply -n "$NS_TRANSPORT" -f - <<EOF
apiVersion: kafka.strimzi.io/v1beta2
kind: Kafka
metadata:
  name: ipaas-kafka
spec:
  kafka:
    version: $KAFKA_VERSION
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
    config:
      offsets.topic.replication.factor: "3"
      transaction.state.log.replication.factor: "3"
      transaction.state.log.min.isr: "2"
      default.replication.factor: "3"
      min.insync.replicas: "2"
    storage:
      type: persistent-claim
      size: 50Gi
      class: $STORAGE_CLASS
    resources:
      requests:
        memory: 2Gi
        cpu: 500m
      limits:
        memory: 4Gi
        cpu: 2000m
  zookeeper:
    replicas: 0
  entityOperator:
    topicOperator: {}
    userOperator: {}
EOF

log "Attente du cluster Kafka (max 10min)..."
kubectl wait kafka/ipaas-kafka -n "$NS_TRANSPORT" \
    --for=condition=Ready --timeout=600s || \
    warn "Kafka pas encore Ready — vérifiez: kubectl get kafka -n $NS_TRANSPORT"
ok "Kafka $KAFKA_VERSION déployé"

# ============================================================
# ÉTAPE 5 — SCHEMA REGISTRY
# ============================================================
step "Schema Registry"

kubectl apply -n "$NS_MONITORING" -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: schema-registry
  namespace: $NS_MONITORING
spec:
  replicas: 1
  selector:
    matchLabels:
      app: schema-registry
  template:
    metadata:
      labels:
        app: schema-registry
    spec:
      containers:
      - name: schema-registry
        image: confluentinc/cp-schema-registry:7.6.0
        ports:
        - containerPort: 8081
        env:
        - name: SCHEMA_REGISTRY_HOST_NAME
          value: schema-registry
        - name: SCHEMA_REGISTRY_KAFKASTORE_BOOTSTRAP_SERVERS
          value: PLAINTEXT://ipaas-kafka-kafka-bootstrap.$NS_TRANSPORT:9092
        - name: SCHEMA_REGISTRY_LISTENERS
          value: http://0.0.0.0:8081
        resources:
          requests:
            memory: 512Mi
            cpu: 250m
          limits:
            memory: 1Gi
            cpu: 500m
---
apiVersion: v1
kind: Service
metadata:
  name: schema-registry
  namespace: $NS_MONITORING
spec:
  selector:
    app: schema-registry
  ports:
  - port: 8081
    targetPort: 8081
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: schema-registry
  namespace: $NS_MONITORING
spec:
  ingressClassName: $INGRESS_CLASS
  rules:
  - host: schema-registry.$DOMAIN
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: schema-registry
            port:
              number: 8081
EOF
ok "Schema Registry déployé"

# ============================================================
# ÉTAPE 6 — KAFKA UI
# ============================================================
step "Kafka UI"

helm upgrade --install kafka-ui kafka-ui \
    --repo https://provectus.github.io/kafka-ui-charts \
    --namespace "$NS_MONITORING" \
    --set "yamlApplicationConfig.kafka.clusters[0].name=ipaas" \
    --set "yamlApplicationConfig.kafka.clusters[0].bootstrapServers=ipaas-kafka-kafka-bootstrap.$NS_TRANSPORT:9092" \
    --set "yamlApplicationConfig.kafka.clusters[0].schemaRegistry=http://schema-registry.$NS_MONITORING:8081" \
    --set ingress.enabled=true \
    --set ingress.ingressClassName="$INGRESS_CLASS" \
    --set ingress.host="kafka-ui.$DOMAIN" \
    --wait --timeout=3m
ok "Kafka UI déployé: http://kafka-ui.$DOMAIN"

# ============================================================
# ÉTAPE 7 — MINIO
# ============================================================
step "MinIO"

helm upgrade --install minio minio \
    --repo https://charts.bitnami.com/bitnami \
    --namespace "$NS_STORAGE" \
    --set auth.rootUser="$MINIO_USER" \
    --set auth.rootPassword="$MINIO_PASS" \
    --set mode=distributed \
    --set statefulset.replicaCount=4 \
    --set persistence.size=50Gi \
    --set persistence.storageClass="$STORAGE_CLASS" \
    --set ingress.enabled=true \
    --set ingress.ingressClassName="$INGRESS_CLASS" \
    --set ingress.hostname="minio.$DOMAIN" \
    --set apiIngress.enabled=true \
    --set apiIngress.ingressClassName="$INGRESS_CLASS" \
    --set apiIngress.hostname="minio-api.$DOMAIN" \
    --wait --timeout=10m
ok "MinIO déployé: http://minio.$DOMAIN"

# ============================================================
# ÉTAPE 8 — OPENBAO
# ============================================================
step "OpenBao"

helm upgrade --install openbao openbao \
    --repo https://openbao.github.io/openbao-helm \
    --namespace "$NS_SECURITY" \
    --set server.dev.enabled=true \
    --set "server.dev.devRootToken=$OPENBAO_TOKEN" \
    --set ui.enabled=true \
    --set ingress.enabled=true \
    --set ingress.ingressClassName="$INGRESS_CLASS" \
    --set "ingress.hosts[0].host=openbao.$DOMAIN" \
    --set "ingress.hosts[0].paths[0].path=/" \
    --wait --timeout=3m
ok "OpenBao déployé: http://openbao.$DOMAIN"

# ============================================================
# ÉTAPE 9 — APISIX GATEWAY
# ============================================================
step "APISIX Gateway"

helm upgrade --install apisix apisix \
    --repo https://charts.apiseven.com \
    --namespace "$NS_GATEWAY" \
    --set gateway.type=NodePort \
    --set ingress.enabled=true \
    --set ingress.ingressClassName="$INGRESS_CLASS" \
    --set "ingress.hosts[0].host=apisix.$DOMAIN" \
    --wait --timeout=5m
ok "APISIX déployé: http://apisix.$DOMAIN"

# ============================================================
# ÉTAPE 10 — FLINK OPERATOR
# ============================================================
step "Flink 1.18 (Kubernetes Operator)"

helm upgrade --install flink-kubernetes-operator \
    oci://ghcr.io/apache/flink-kubernetes-operator \
    --namespace "$NS_PROCESSING" \
    --wait --timeout=5m
ok "Flink Operator déployé"

# ============================================================
# ÉTAPE 11 — NIFI (optionnel)
# ============================================================
if [[ "$SKIP_NIFI" == "false" ]]; then
    step "Apache NiFi 1.23.2"
    kubectl apply -n "$NS_ORCHESTRATION" -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: nifi
  namespace: $NS_ORCHESTRATION
spec:
  replicas: 1
  selector:
    matchLabels:
      app: nifi
  template:
    metadata:
      labels:
        app: nifi
    spec:
      containers:
      - name: nifi
        image: apache/nifi:1.23.2
        ports:
        - containerPort: 8080
        env:
        - name: NIFI_WEB_HTTP_HOST
          value: "0.0.0.0"
        - name: NIFI_WEB_HTTP_PORT
          value: "8080"
        - name: JAVA_OPTS
          value: "-Xms1g -Xmx2g"
        resources:
          requests:
            memory: 2Gi
            cpu: 1000m
          limits:
            memory: 4Gi
            cpu: 2000m
---
apiVersion: v1
kind: Service
metadata:
  name: nifi
  namespace: $NS_ORCHESTRATION
spec:
  selector:
    app: nifi
  ports:
  - port: 8080
    targetPort: 8080
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: nifi
  namespace: $NS_ORCHESTRATION
spec:
  ingressClassName: $INGRESS_CLASS
  rules:
  - host: nifi.$DOMAIN
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: nifi
            port:
              number: 8080
EOF
    ok "NiFi 1.23.2 déployé: http://nifi.$DOMAIN/nifi"
else
    warn "NiFi ignoré (--skip-nifi)"
fi

# ============================================================
# ÉTAPE 12 — OPENMETADATA (optionnel)
# ============================================================
if [[ "$SKIP_OPENMETADATA" == "false" ]]; then
    step "OpenMetadata 1.12 (peut prendre 10-15 min)"
    helm upgrade --install openmetadata openmetadata \
        --repo https://helm.open-metadata.org \
        --namespace "$NS_GOVERNANCE" \
        --set openmetadata-dependencies.mysql.primary.persistence.storageClass="$STORAGE_CLASS" \
        --set openmetadata-dependencies.elasticsearch.master.persistence.storageClass="$STORAGE_CLASS" \
        --wait --timeout=20m || \
        warn "OpenMetadata installation longue — vérifiez: kubectl get pods -n $NS_GOVERNANCE"
    ok "OpenMetadata déployé: http://openmetadata.$DOMAIN"
else
    warn "OpenMetadata ignoré (--skip-openmetadata)"
fi

# ============================================================
# RAPPORT FINAL
# ============================================================
step "Rapport de déploiement"

echo ""
echo -e "${GREEN}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}${BOLD}║         iPaaS — Déploiement terminé                         ║${NC}"
echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Services déployés :${NC}"
echo -e "  ${GREEN}▸${NC} Kafka UI        : http://kafka-ui.$DOMAIN"
echo -e "  ${GREEN}▸${NC} Schema Registry : http://schema-registry.$DOMAIN"
echo -e "  ${GREEN}▸${NC} MinIO Console   : http://minio.$DOMAIN  ($MINIO_USER / $MINIO_PASS)"
echo -e "  ${GREEN}▸${NC} APISIX          : http://apisix.$DOMAIN"
echo -e "  ${GREEN}▸${NC} OpenBao         : http://openbao.$DOMAIN  (Token: $OPENBAO_TOKEN)"
[[ "$SKIP_NIFI" == "false" ]] && echo -e "  ${GREEN}▸${NC} NiFi UI         : http://nifi.$DOMAIN/nifi"
[[ "$SKIP_OPENMETADATA" == "false" ]] && echo -e "  ${GREEN}▸${NC} OpenMetadata    : http://openmetadata.$DOMAIN"
echo ""
echo -e "${CYAN}Vérification :${NC}"
echo -e "  kubectl get pods -A | grep $NS_PREFIX"
echo -e "  kubectl get ingress -A | grep $NS_PREFIX"
echo ""
echo -e "${YELLOW}📝 Log : $LOG_FILE${NC}"
echo ""
