#!/bin/bash
# =============================================================================
# iPaaS Local — Déploiement des composants iPaaS sur k3d existant
# =============================================================================
# Usage : ./scripts/install.sh [--component <name>]
# Composants disponibles : kafka, schema-registry, kafka-ui, minio,
#                          nifi, flink, apisix, openbao, openmetadata, all
# =============================================================================
set -euo pipefail

COMPONENT="${1:-all}"
CLUSTER_NAME="${CLUSTER_NAME:-ipaas-local}"
KAFKA_VERSION="${KAFKA_VERSION:-4.1.0}"
MINIO_USER="${MINIO_USER:-minioadmin}"
MINIO_PASS="${MINIO_PASS:-MinIO@dmin123}"
OPENBAO_TOKEN="${OPENBAO_TOKEN:-root-token-local}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; BOLD='\033[1m'; NC='\033[0m'

log()  { echo -e "  ${CYAN}ℹ️ ${NC} $*"; }
ok()   { echo -e "  ${GREEN}✅${NC} $*"; }
warn() { echo -e "  ${YELLOW}⚠️ ${NC} $*"; }
step() { echo -e "\n${MAGENTA}${BOLD}🔷 $*${NC}"; }
die()  { echo -e "  ${RED}❌${NC} $*"; exit 1; }

# ============================================================
# Vérifications préalables
# ============================================================
check_prerequisites() {
    step "Vérification des prérequis"

    for tool in kubectl helm k3d; do
        if command -v "$tool" &>/dev/null; then
            ok "$tool disponible"
        else
            die "$tool non trouvé. Lancez d'abord: ./scripts/install-linux.sh"
        fi
    done

    # Vérifier la connexion au cluster
    if ! kubectl cluster-info &>/dev/null; then
        log "Tentative de connexion au cluster $CLUSTER_NAME..."
        k3d kubeconfig merge "$CLUSTER_NAME" --kubeconfig-switch-context 2>/dev/null || \
            die "Cluster $CLUSTER_NAME non accessible. Lancez: k3d cluster start $CLUSTER_NAME"
    fi
    ok "Connexion cluster OK"
}

# ============================================================
# Fonctions d'installation par composant
# ============================================================

install_namespaces() {
    step "Création des namespaces"
    for ns in ipaas-transport ipaas-monitoring ipaas-storage ipaas-processing \
               ipaas-orchestration ipaas-gateway ipaas-security ipaas-governance; do
        kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null
        ok "Namespace: $ns"
    done
}

install_ingress() {
    step "Nginx Ingress Controller"
    if kubectl get deployment -n ingress-nginx ingress-nginx-controller &>/dev/null; then
        ok "Nginx Ingress déjà installé"
        return 0
    fi
    helm upgrade --install ingress-nginx ingress-nginx \
        --repo https://kubernetes.github.io/ingress-nginx \
        --namespace ingress-nginx --create-namespace \
        --set controller.service.type=NodePort \
        --set controller.hostNetwork=true \
        --set controller.kind=DaemonSet \
        --wait --timeout=5m
    ok "Nginx Ingress installé"
}

install_certmanager() {
    step "cert-manager"
    if kubectl get namespace cert-manager &>/dev/null; then
        ok "cert-manager déjà installé"
        return 0
    fi
    helm upgrade --install cert-manager cert-manager \
        --repo https://charts.jetstack.io \
        --namespace cert-manager --create-namespace \
        --set installCRDs=true \
        --wait --timeout=5m
    ok "cert-manager installé"
}

install_kafka() {
    step "Kafka KRaft $KAFKA_VERSION (Strimzi)"
    # Strimzi operator
    if ! kubectl get deployment strimzi-cluster-operator -n ipaas-transport &>/dev/null; then
        helm upgrade --install strimzi-operator \
            oci://quay.io/strimzi-helm-charts/strimzi-kafka-operator \
            --namespace ipaas-transport \
            --set "watchNamespaces={ipaas-transport}" \
            --wait --timeout=5m
        ok "Strimzi Operator installé"
    else
        ok "Strimzi Operator déjà présent"
    fi

    # Kafka cluster
    if kubectl get kafka ipaas-kafka -n ipaas-transport &>/dev/null; then
        ok "Kafka cluster déjà déployé"
        return 0
    fi

    kubectl apply -n ipaas-transport -f - <<'EOF'
apiVersion: kafka.strimzi.io/v1beta2
kind: Kafka
metadata:
  name: ipaas-kafka
spec:
  kafka:
    version: 4.1.0
    replicas: 3
    listeners:
      - name: plain
        port: 9092
        type: internal
        tls: false
    config:
      offsets.topic.replication.factor: 3
      transaction.state.log.replication.factor: 3
      transaction.state.log.min.isr: 2
      default.replication.factor: 3
      min.insync.replicas: 2
    storage:
      type: ephemeral
  zookeeper:
    replicas: 0
  entityOperator:
    topicOperator: {}
    userOperator: {}
EOF

    log "Attente Kafka Ready (3-5 min)..."
    kubectl wait kafka/ipaas-kafka -n ipaas-transport \
        --for=condition=Ready --timeout=600s || \
        warn "Kafka pas encore Ready"

    # Topics
    for topic_safe in "exchange-erp-finance" "exchange-iot-telemetrie" "exchange-partenaire-commandes"; do
        topic_dot="${topic_safe//-/.}"
        kubectl apply -n ipaas-transport -f - <<EOF
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaTopic
metadata:
  name: ${topic_safe}
  labels:
    strimzi.io/cluster: ipaas-kafka
spec:
  partitions: 3
  replicas: 3
  config:
    retention.ms: "604800000"
    cleanup.policy: delete
EOF
        ok "Topic: ${topic_dot}"
    done
}

install_schema_registry() {
    step "Schema Registry"
    if kubectl get deployment schema-registry -n ipaas-monitoring &>/dev/null; then
        ok "Schema Registry déjà installé"
        return 0
    fi
    kubectl apply -n ipaas-monitoring -f - <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: schema-registry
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
          value: PLAINTEXT://ipaas-kafka-kafka-bootstrap.ipaas-transport:9092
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
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  ingressClassName: nginx
  rules:
  - host: schema-registry.ipaas.local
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
}

install_kafka_ui() {
    step "Kafka UI"
    if kubectl get deployment -n ipaas-monitoring -l app.kubernetes.io/name=kafka-ui &>/dev/null; then
        ok "Kafka UI déjà installé"
        return 0
    fi
    helm upgrade --install kafka-ui kafka-ui \
        --repo https://provectus.github.io/kafka-ui-charts \
        --namespace ipaas-monitoring \
        --set "yamlApplicationConfig.kafka.clusters[0].name=ipaas-local" \
        --set "yamlApplicationConfig.kafka.clusters[0].bootstrapServers=ipaas-kafka-kafka-bootstrap.ipaas-transport:9092" \
        --set "yamlApplicationConfig.kafka.clusters[0].schemaRegistry=http://schema-registry.ipaas-monitoring:8081" \
        --set ingress.enabled=true \
        --set ingress.ingressClassName=nginx \
        --set ingress.host=kafka-ui.ipaas.local \
        --wait --timeout=3m
    ok "Kafka UI: http://kafka-ui.ipaas.local"
}

install_minio() {
    step "MinIO"
    if kubectl get statefulset minio -n ipaas-storage &>/dev/null; then
        ok "MinIO déjà installé"
        return 0
    fi
    helm upgrade --install minio minio \
        --repo https://charts.bitnami.com/bitnami \
        --namespace ipaas-storage \
        --set "auth.rootUser=$MINIO_USER" \
        --set "auth.rootPassword=$MINIO_PASS" \
        --set mode=standalone \
        --set persistence.size=10Gi \
        --set ingress.enabled=true \
        --set ingress.ingressClassName=nginx \
        --set "ingress.hostname=minio.ipaas.local" \
        --set apiIngress.enabled=true \
        --set apiIngress.ingressClassName=nginx \
        --set "apiIngress.hostname=minio-api.ipaas.local" \
        --wait --timeout=5m
    ok "MinIO: http://minio.ipaas.local  ($MINIO_USER/$MINIO_PASS)"
}

install_nifi() {
    step "Apache NiFi 1.23.2"
    if kubectl get deployment nifi -n ipaas-orchestration &>/dev/null; then
        ok "NiFi déjà installé"
        return 0
    fi
    kubectl apply -n ipaas-orchestration -f - <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: nifi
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
spec:
  ingressClassName: nginx
  rules:
  - host: nifi.ipaas.local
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
    ok "NiFi: http://nifi.ipaas.local/nifi"
}

install_flink() {
    step "Apache Flink 1.18 (Kubernetes Operator)"
    if kubectl get deployment flink-kubernetes-operator -n ipaas-processing &>/dev/null; then
        ok "Flink Operator déjà installé"
        return 0
    fi
    helm upgrade --install flink-kubernetes-operator \
        oci://ghcr.io/apache/flink-kubernetes-operator \
        --namespace ipaas-processing \
        --create-namespace \
        --wait --timeout=5m
    kubectl apply -n ipaas-processing -f - <<'EOF'
apiVersion: flink.apache.org/v1beta1
kind: FlinkDeployment
metadata:
  name: ipaas-flink-cluster
spec:
  image: flink:1.18-scala_2.12
  flinkVersion: v1_18
  flinkConfiguration:
    taskmanager.numberOfTaskSlots: "2"
  serviceAccount: default
  jobManager:
    resource:
      memory: "1024m"
      cpu: 0.5
  taskManager:
    replicas: 2
    resource:
      memory: "1536m"
      cpu: 0.5
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: flink-ingress
spec:
  ingressClassName: nginx
  rules:
  - host: flink.ipaas.local
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: ipaas-flink-cluster-rest
            port:
              number: 8081
EOF
    ok "Flink: http://flink.ipaas.local"
}

install_apisix() {
    step "APISIX 3.x"
    if kubectl get deployment apisix -n ipaas-gateway &>/dev/null; then
        ok "APISIX déjà installé"
        return 0
    fi
    helm upgrade --install apisix apisix \
        --repo https://charts.apiseven.com \
        --namespace ipaas-gateway \
        --set gateway.type=NodePort \
        --wait --timeout=5m
    ok "APISIX: http://apisix.ipaas.local"
}

install_openbao() {
    step "OpenBao 2.5"
    if kubectl get deployment openbao -n ipaas-security &>/dev/null; then
        ok "OpenBao déjà installé"
        return 0
    fi
    helm upgrade --install openbao openbao \
        --repo https://openbao.github.io/openbao-helm \
        --namespace ipaas-security \
        --set server.dev.enabled=true \
        --set "server.dev.devRootToken=$OPENBAO_TOKEN" \
        --set ui.enabled=true \
        --wait --timeout=3m
    ok "OpenBao: http://openbao.ipaas.local  (Token: $OPENBAO_TOKEN)"
}

install_openmetadata() {
    step "OpenMetadata 1.12"
    warn "OpenMetadata est lourd (MySQL + Elasticsearch + Airflow). Peut prendre 10-15 min."
    if kubectl get deployment openmetadata -n ipaas-governance &>/dev/null; then
        ok "OpenMetadata déjà installé"
        return 0
    fi
    helm upgrade --install openmetadata openmetadata \
        --repo https://helm.open-metadata.org \
        --namespace ipaas-governance \
        --wait --timeout=20m || \
        warn "OpenMetadata installation longue — vérifiez: kubectl get pods -n ipaas-governance"
    ok "OpenMetadata: http://openmetadata.ipaas.local"
}

configure_hosts() {
    step "Configuration /etc/hosts"
    local entries=(
        "127.0.0.1 kafka-ui.ipaas.local"
        "127.0.0.1 schema-registry.ipaas.local"
        "127.0.0.1 minio.ipaas.local"
        "127.0.0.1 minio-api.ipaas.local"
        "127.0.0.1 nifi.ipaas.local"
        "127.0.0.1 flink.ipaas.local"
        "127.0.0.1 apisix.ipaas.local"
        "127.0.0.1 openbao.ipaas.local"
        "127.0.0.1 openmetadata.ipaas.local"
    )
    for entry in "${entries[@]}"; do
        if ! grep -qF "$entry" /etc/hosts; then
            echo "$entry" | sudo tee -a /etc/hosts > /dev/null
            ok "Ajouté: $entry"
        else
            log "Déjà présent: $entry"
        fi
    done
}

# ============================================================
# POINT D'ENTRÉE
# ============================================================

echo ""
echo -e "${CYAN}${BOLD}╔══════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}${BOLD}║  iPaaS Local — Déploiement des composants    ║${NC}"
echo -e "${CYAN}${BOLD}╚══════════════════════════════════════════════╝${NC}"
echo ""

# Parser l'argument --component
if [[ "$COMPONENT" == "--component" && $# -ge 2 ]]; then
    COMPONENT="$2"
fi

check_prerequisites

case "$COMPONENT" in
    all)
        install_namespaces
        install_ingress
        install_certmanager
        install_kafka
        install_schema_registry
        install_kafka_ui
        install_minio
        install_nifi
        install_flink
        install_apisix
        install_openbao
        configure_hosts
        echo ""
        echo -e "${GREEN}${BOLD}✅ Stack iPaaS déployée! Lancez ./scripts/status.sh pour vérifier.${NC}"
        echo ""
        warn "OpenMetadata non installé par défaut (trop lourd). Pour l'installer:"
        log "  ./scripts/install.sh --component openmetadata"
        ;;
    kafka)           install_kafka ;;
    schema-registry) install_schema_registry ;;
    kafka-ui)        install_kafka_ui ;;
    minio)           install_minio ;;
    nifi)            install_nifi ;;
    flink)           install_flink ;;
    apisix)          install_apisix ;;
    openbao)         install_openbao ;;
    openmetadata)    install_openmetadata ;;
    namespaces)      install_namespaces ;;
    ingress)         install_ingress ;;
    certmanager)     install_certmanager ;;
    hosts)           configure_hosts ;;
    *)
        die "Composant inconnu: $COMPONENT
Composants valides: all, kafka, schema-registry, kafka-ui, minio, nifi, flink, apisix, openbao, openmetadata"
        ;;
esac
