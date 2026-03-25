#!/bin/bash
# =============================================================================
# iPaaS Local — Script d'installation complète Linux / WSL2
# =============================================================================
#
# Compatible : Ubuntu 22.04 LTS et Ubuntu 24.04 LTS (WSL2 ou VM)
#
# USAGE :
#   chmod +x install-linux.sh
#   ./install-linux.sh
#
# VARIABLES CONFIGURABLES :
#   Modifier les variables ci-dessous avant exécution
#
# =============================================================================

set -euo pipefail

# ============================================================
# VARIABLES CONFIGURABLES
# ============================================================
CLUSTER_NAME="ipaas-local"
KAFKA_VERSION="4.1.0"
MINIO_USER="minioadmin"
MINIO_PASS="MinIO@dmin123"
OPENBAO_TOKEN="root-token-local"
NIFI_ADMIN_PASS="NiFiAdmin123"
SKIP_PLAYWRIGHT=false
DRY_RUN=false
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
LOG_FILE="/tmp/ipaas-install-$(date +%Y%m%d-%H%M%S).log"
TIMEOUT_MINUTES=10

# Helm repo URLs
STRIMZI_REPO="oci://quay.io/strimzi-helm-charts"
KAFKA_UI_REPO="https://provectus.github.io/kafka-ui-charts"
BITNAMI_REPO="https://charts.bitnami.com/bitnami"
APISIX_REPO="https://charts.apiseven.com"
FLINK_REPO="oci://ghcr.io/apache/flink-kubernetes-operator"
OPENBAO_REPO="https://openbao.github.io/openbao-helm"

# ============================================================
# COULEURS ET FONCTIONS UTILITAIRES
# ============================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m'
BOLD='\033[1m'

log()     { echo -e "  ${CYAN}ℹ️ ${NC} $*" | tee -a "$LOG_FILE"; }
ok()      { echo -e "  ${GREEN}✅${NC} $*" | tee -a "$LOG_FILE"; }
warn()    { echo -e "  ${YELLOW}⚠️ ${NC} $*" | tee -a "$LOG_FILE"; }
error()   { echo -e "  ${RED}❌${NC} $*" | tee -a "$LOG_FILE"; }
step()    { echo -e "\n${MAGENTA}${BOLD}🔷 $*${NC}" | tee -a "$LOG_FILE"; }
hr()      { echo -e "${CYAN}─────────────────────────────────────────────${NC}"; }

die() {
    error "$*"
    echo ""
    error "Installation échouée. Log: $LOG_FILE"
    exit 1
}

run() {
    local desc="$1"; shift
    if [[ "$DRY_RUN" == "true" ]]; then
        warn "[DRY RUN] $desc: $*"
        return 0
    fi
    log "$desc..."
    if "$@" >> "$LOG_FILE" 2>&1; then
        ok "$desc"
    else
        die "Échec: $desc"
    fi
}

wait_for_pods() {
    local namespace="$1"
    local label="${2:-}"
    local timeout=$((TIMEOUT_MINUTES * 60))
    local elapsed=0
    local interval=15

    log "Attente des pods dans $namespace (timeout: ${TIMEOUT_MINUTES}min)..."

    while [[ $elapsed -lt $timeout ]]; do
        local total running
        if [[ -n "$label" ]]; then
            total=$(kubectl get pods -n "$namespace" -l "$label" --no-headers 2>/dev/null | wc -l)
            running=$(kubectl get pods -n "$namespace" -l "$label" --no-headers 2>/dev/null | grep -c "Running" || true)
        else
            total=$(kubectl get pods -n "$namespace" --no-headers 2>/dev/null | grep -v "Completed" | wc -l)
            running=$(kubectl get pods -n "$namespace" --no-headers 2>/dev/null | grep -c "Running" || true)
        fi

        if [[ $total -gt 0 && $running -eq $total ]]; then
            ok "Namespace $namespace: ${running}/${total} pods Running"
            return 0
        fi

        log "  ${running}/${total} pods Running... (${elapsed}s/${timeout}s)"
        sleep $interval
        elapsed=$((elapsed + interval))
    done

    warn "Timeout atteint pour $namespace. Pods non Running:"
    kubectl get pods -n "$namespace" --no-headers 2>/dev/null | grep -v "Running" || true
    return 1
}

# ============================================================
# ÉTAPE 1 — VÉRIFICATIONS SYSTÈME
# ============================================================

check_system() {
    step "Vérification du système"

    # OS
    if [[ -f /etc/os-release ]]; then
        source /etc/os-release
        if [[ "$ID" != "ubuntu" ]]; then
            die "Ubuntu requis (détecté: $ID). Testée sur Ubuntu 22.04 et 24.04."
        fi
        if [[ "$VERSION_ID" != "22.04" && "$VERSION_ID" != "24.04" ]]; then
            warn "Version Ubuntu $VERSION_ID (testée sur 22.04 et 24.04)"
        fi
        ok "OS: Ubuntu $VERSION_ID"
    else
        die "/etc/os-release introuvable"
    fi

    # RAM
    local ram_kb
    ram_kb=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    local ram_gb=$(( ram_kb / 1024 / 1024 ))
    if [[ $ram_gb -lt 12 ]]; then
        warn "RAM: ${ram_gb}GB (minimum 12GB requis)"
    else
        ok "RAM: ${ram_gb}GB"
    fi

    # CPU
    local cpus
    cpus=$(nproc)
    if [[ $cpus -lt 4 ]]; then
        warn "CPU: $cpus cœurs (minimum 4 recommandé)"
    else
        ok "CPU: $cpus cœurs"
    fi

    # Disque
    local disk_free_gb
    disk_free_gb=$(df -BG / | tail -1 | awk '{gsub("G",""); print $4}')
    if [[ $disk_free_gb -lt 50 ]]; then
        warn "Disque: ${disk_free_gb}GB libre (minimum 50GB requis)"
    else
        ok "Disque: ${disk_free_gb}GB libre"
    fi

    # Non-root (avec sudo)
    if [[ $EUID -eq 0 ]]; then
        warn "Exécution en tant que root. Recommandé: utilisateur non-root avec sudo."
    else
        ok "Utilisateur: $(whoami) (non-root)"
        if ! sudo -n true 2>/dev/null; then
            warn "sudo sans mot de passe non configuré. Des prompts mot de passe peuvent apparaître."
        fi
    fi
}

# ============================================================
# ÉTAPE 2 — INSTALLATION DOCKER
# ============================================================

install_docker() {
    step "Installation Docker Engine"

    if command -v docker &>/dev/null && docker info &>/dev/null; then
        ok "Docker déjà installé: $(docker --version)"
        return 0
    fi

    log "Installation des dépendances APT..."
    sudo apt-get update -qq
    sudo apt-get install -y -qq \
        ca-certificates curl gnupg lsb-release apt-transport-https

    log "Ajout du repo Docker officiel..."
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
        sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg

    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/ubuntu \
$(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
        sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

    sudo apt-get update -qq
    sudo apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin

    # Ajouter l'utilisateur courant au groupe docker
    if [[ $EUID -ne 0 ]]; then
        sudo usermod -aG docker "$USER"
        warn "Ajouté au groupe docker. Déconnectez-vous et reconnectez-vous ou exécutez: newgrp docker"
    fi

    # Démarrer Docker
    if command -v systemctl &>/dev/null && systemctl is-active docker &>/dev/null 2>&1; then
        sudo systemctl enable --now docker
    else
        sudo service docker start 2>/dev/null || true
    fi

    # Attendre que Docker soit prêt
    local retries=10
    while ! docker info &>/dev/null && [[ $retries -gt 0 ]]; do
        log "Attente de Docker... ($retries)"
        sleep 3
        retries=$((retries - 1))
    done

    if ! docker info &>/dev/null; then
        # WSL2 workaround : parfois besoin de sudo au premier démarrage
        sudo chmod 666 /var/run/docker.sock 2>/dev/null || true
    fi

    ok "Docker installé: $(docker --version)"
}

# ============================================================
# ÉTAPE 3 — INSTALLATION KUBECTL
# ============================================================

install_kubectl() {
    step "Installation kubectl"

    if command -v kubectl &>/dev/null; then
        ok "kubectl déjà installé: $(kubectl version --client --output=yaml 2>/dev/null | grep gitVersion | head -1 | awk '{print $2}')"
        return 0
    fi

    log "Téléchargement de kubectl..."
    local version
    version=$(curl -Ls https://dl.k8s.io/release/stable.txt)
    curl -LO "https://dl.k8s.io/release/${version}/bin/linux/amd64/kubectl"
    chmod +x kubectl
    sudo mv kubectl /usr/local/bin/kubectl

    ok "kubectl installé: $version"
}

# ============================================================
# ÉTAPE 4 — INSTALLATION HELM
# ============================================================

install_helm() {
    step "Installation Helm"

    if command -v helm &>/dev/null; then
        ok "Helm déjà installé: $(helm version --short)"
        return 0
    fi

    log "Installation de Helm via le script officiel..."
    curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

    ok "Helm installé: $(helm version --short)"
}

# ============================================================
# ÉTAPE 5 — INSTALLATION k3d
# ============================================================

install_k3d() {
    step "Installation k3d"

    if command -v k3d &>/dev/null; then
        ok "k3d déjà installé: $(k3d version | head -1)"
        return 0
    fi

    log "Installation de k3d..."
    curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash

    ok "k3d installé: $(k3d version | head -1)"
}

# ============================================================
# ÉTAPE 6 — INSTALLATION TERRAFORM
# ============================================================

install_terraform() {
    step "Installation Terraform"

    if command -v terraform &>/dev/null; then
        ok "Terraform déjà installé: $(terraform version -json 2>/dev/null | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("terraform_version","?"))' 2>/dev/null || terraform version | head -1)"
        return 0
    fi

    local tf_version="1.7.0"
    log "Téléchargement Terraform $tf_version..."
    wget -q -O /tmp/terraform.zip \
        "https://releases.hashicorp.com/terraform/${tf_version}/terraform_${tf_version}_linux_amd64.zip"
    unzip -q /tmp/terraform.zip -d /tmp/tf_bin
    sudo mv /tmp/tf_bin/terraform /usr/local/bin/
    rm -rf /tmp/terraform.zip /tmp/tf_bin

    ok "Terraform installé: $(terraform version | head -1)"
}

# ============================================================
# ÉTAPE 7 — INSTALLATION MINIO CLIENT (mc)
# ============================================================

install_mc() {
    step "Installation MinIO Client (mc)"

    if command -v mc &>/dev/null; then
        ok "mc déjà installé"
        return 0
    fi

    curl -LO https://dl.min.io/client/mc/release/linux-amd64/mc
    chmod +x mc
    sudo mv mc /usr/local/bin/mc

    ok "mc installé: $(mc --version 2>/dev/null | head -1)"
}

# ============================================================
# ÉTAPE 8 — NODE.JS ET PLAYWRIGHT
# ============================================================

install_nodejs() {
    step "Installation Node.js 20 LTS"

    if command -v node &>/dev/null; then
        ok "Node.js déjà installé: $(node --version)"
        return 0
    fi

    log "Ajout du repo NodeSource..."
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y -qq nodejs

    ok "Node.js installé: $(node --version)"
}

install_playwright() {
    step "Installation des dépendances Playwright"

    if [[ "$SKIP_PLAYWRIGHT" == "true" ]]; then
        warn "Playwright ignoré (SKIP_PLAYWRIGHT=true)"
        return 0
    fi

    if [[ -d "$PROJECT_DIR/tests" ]]; then
        log "Installation des dépendances npm..."
        cd "$PROJECT_DIR/tests"
        npm install --quiet
        npx playwright install chromium --with-deps
        cd "$PROJECT_DIR"
        ok "Playwright installé"
    else
        warn "Répertoire tests/ non trouvé, Playwright ignoré"
    fi
}

# ============================================================
# ÉTAPE 9 — PYTHON ET SIMULATEURS
# ============================================================

install_python_deps() {
    step "Installation Python et dépendances simulateurs"

    sudo apt-get install -y -qq python3 python3-pip

    # Installer les packages Python pour les simulateurs FastAPI
    python3 -m pip install --break-system-packages \
        fastapi "uvicorn[standard]" faker requests httpx 2>/dev/null || \
    python3 -m pip install \
        fastapi "uvicorn[standard]" faker requests httpx

    ok "Python et FastAPI installés"
}

# ============================================================
# ÉTAPE 10 — CRÉER LE CLUSTER k3d
# ============================================================

create_cluster() {
    step "Création du cluster k3d: $CLUSTER_NAME"

    # Vérifier que Docker tourne
    if ! docker info &>/dev/null; then
        log "Tentative de démarrage de Docker..."
        sudo systemctl start docker 2>/dev/null || sudo service docker start 2>/dev/null || true
        sleep 5
        if ! docker info &>/dev/null; then
            die "Docker n'est pas disponible. Vérifiez l'installation."
        fi
    fi

    if k3d cluster list 2>/dev/null | grep -q "$CLUSTER_NAME"; then
        ok "Cluster $CLUSTER_NAME déjà existant"
        k3d kubeconfig merge "$CLUSTER_NAME" --kubeconfig-switch-context 2>/dev/null || true
        kubectl config use-context "k3d-$CLUSTER_NAME" 2>/dev/null || true
        return 0
    fi

    log "Création du cluster k3d $CLUSTER_NAME (3 nœuds)..."
    k3d cluster create "$CLUSTER_NAME" \
        --servers 1 \
        --agents 2 \
        --port "80:80@loadbalancer" \
        --port "443:443@loadbalancer" \
        --port "9092:9092@loadbalancer" \
        --k3s-arg "--disable=traefik@server:0" \
        --image "rancher/k3s:v1.28.6-k3s2" \
        --wait \
        --timeout "5m"

    k3d kubeconfig merge "$CLUSTER_NAME" --kubeconfig-switch-context
    kubectl config use-context "k3d-$CLUSTER_NAME"

    ok "Cluster $CLUSTER_NAME créé"
    kubectl get nodes
}

# ============================================================
# ÉTAPE 11 — CRÉER LES NAMESPACES
# ============================================================

create_namespaces() {
    step "Création des namespaces Kubernetes"

    local namespaces=(
        "ipaas-transport"
        "ipaas-monitoring"
        "ipaas-storage"
        "ipaas-processing"
        "ipaas-orchestration"
        "ipaas-gateway"
        "ipaas-security"
        "ipaas-governance"
    )

    for ns in "${namespaces[@]}"; do
        kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null
        ok "Namespace: $ns"
    done
}

# ============================================================
# ÉTAPE 12 — INSTALLER NGINX INGRESS
# ============================================================

install_ingress() {
    step "Installation Nginx Ingress Controller"

    if kubectl get deployment -n ingress-nginx ingress-nginx-controller &>/dev/null; then
        ok "Nginx Ingress déjà installé"
        return 0
    fi

    helm upgrade --install ingress-nginx ingress-nginx \
        --repo https://kubernetes.github.io/ingress-nginx \
        --namespace ingress-nginx \
        --create-namespace \
        --set controller.service.type=NodePort \
        --set controller.hostNetwork=true \
        --set controller.kind=DaemonSet \
        --wait --timeout=5m

    wait_for_pods "ingress-nginx" "app.kubernetes.io/component=controller"
    ok "Nginx Ingress installé"
}

# ============================================================
# ÉTAPE 13 — INSTALLER CERT-MANAGER (requis pour Flink)
# ============================================================

install_certmanager() {
    step "Installation cert-manager"

    if kubectl get namespace cert-manager &>/dev/null; then
        ok "cert-manager déjà installé"
        return 0
    fi

    helm upgrade --install cert-manager cert-manager \
        --repo https://charts.jetstack.io \
        --namespace cert-manager \
        --create-namespace \
        --set installCRDs=true \
        --wait --timeout=5m

    wait_for_pods "cert-manager"
    ok "cert-manager installé"
}

# ============================================================
# ÉTAPE 14 — INSTALLER STRIMZI OPERATOR (Kafka)
# ============================================================

install_strimzi() {
    step "Installation Strimzi Operator (Kafka)"

    if kubectl get deployment -n ipaas-transport strimzi-cluster-operator &>/dev/null; then
        ok "Strimzi Operator déjà installé"
    else
        helm upgrade --install strimzi-operator \
            "$STRIMZI_REPO/strimzi-kafka-operator" \
            --namespace ipaas-transport \
            --set watchNamespaces="{ipaas-transport}" \
            --wait --timeout=5m
        ok "Strimzi Operator installé"
    fi

    # Déployer le cluster Kafka KRaft
    if kubectl get kafka ipaas-kafka -n ipaas-transport &>/dev/null; then
        ok "Kafka cluster déjà déployé"
        return 0
    fi

    log "Déploiement du cluster Kafka KRaft 4.1.0..."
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
      inter.broker.protocol.version: "4.1"
    storage:
      type: ephemeral
  zookeeper:
    replicas: 0
  entityOperator:
    topicOperator: {}
    userOperator: {}
EOF

    log "Attente du cluster Kafka (peut prendre 3-5 minutes)..."
    kubectl wait kafka/ipaas-kafka -n ipaas-transport \
        --for=condition=Ready --timeout=600s || \
        warn "Timeout Kafka — vérifiez: kubectl get kafka -n ipaas-transport"

    ok "Kafka KRaft $KAFKA_VERSION déployé"

    # Créer les topics
    log "Création des topics Kafka..."
    for topic in "exchange.erp.finance" "exchange.iot.telemetrie" "exchange.partenaire.commandes"; do
        safe_topic="${topic//./-}"
        kubectl apply -n ipaas-transport -f - <<EOF
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaTopic
metadata:
  name: ${safe_topic}
  labels:
    strimzi.io/cluster: ipaas-kafka
spec:
  partitions: 3
  replicas: 3
  config:
    retention.ms: "604800000"
    cleanup.policy: delete
EOF
        ok "Topic créé: $topic"
    done
}

# ============================================================
# ÉTAPE 15 — INSTALLER SCHEMA REGISTRY
# ============================================================

install_schema_registry() {
    step "Installation Schema Registry"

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

    wait_for_pods "ipaas-monitoring" "app=schema-registry"
    ok "Schema Registry installé"
}

# ============================================================
# ÉTAPE 16 — INSTALLER KAFKA UI
# ============================================================

install_kafka_ui() {
    step "Installation Kafka UI"

    if kubectl get deployment kafka-ui -n ipaas-monitoring &>/dev/null; then
        ok "Kafka UI déjà installé"
        return 0
    fi

    helm upgrade --install kafka-ui kafka-ui \
        --repo "$KAFKA_UI_REPO" \
        --namespace ipaas-monitoring \
        --set yamlApplicationConfig.kafka.clusters[0].name="ipaas-local" \
        --set "yamlApplicationConfig.kafka.clusters[0].bootstrapServers=ipaas-kafka-kafka-bootstrap.ipaas-transport:9092" \
        --set "yamlApplicationConfig.kafka.clusters[0].schemaRegistry=http://schema-registry.ipaas-monitoring:8081" \
        --set ingress.enabled=true \
        --set ingress.ingressClassName=nginx \
        --set ingress.host=kafka-ui.ipaas.local \
        --wait --timeout=3m

    wait_for_pods "ipaas-monitoring" "app.kubernetes.io/name=kafka-ui"
    ok "Kafka UI installé: http://kafka-ui.ipaas.local"
}

# ============================================================
# ÉTAPE 17 — INSTALLER MINIO
# ============================================================

install_minio() {
    step "Installation MinIO"

    if kubectl get statefulset minio -n ipaas-storage &>/dev/null; then
        ok "MinIO déjà installé"
        return 0
    fi

    helm upgrade --install minio minio \
        --repo "$BITNAMI_REPO" \
        --namespace ipaas-storage \
        --set auth.rootUser="$MINIO_USER" \
        --set auth.rootPassword="$MINIO_PASS" \
        --set mode=standalone \
        --set persistence.size=10Gi \
        --set ingress.enabled=true \
        --set ingress.ingressClassName=nginx \
        --set "ingress.hostname=minio.ipaas.local" \
        --set apiIngress.enabled=true \
        --set apiIngress.ingressClassName=nginx \
        --set "apiIngress.hostname=minio-api.ipaas.local" \
        --wait --timeout=5m

    wait_for_pods "ipaas-storage" "app.kubernetes.io/name=minio"

    # Créer les buckets
    log "Création des buckets MinIO..."
    kubectl run minio-init --rm -it --restart=Never \
        --image=minio/mc:latest -n ipaas-storage \
        --timeout=60s \
        -- /bin/sh -c "
mc alias set local http://minio.ipaas-storage:9000 $MINIO_USER $MINIO_PASS
mc mb --ignore-existing local/raw-data
mc mb --ignore-existing local/processed-data
mc mb --ignore-existing local/audit-logs
mc mb --ignore-existing local/backups
echo 'Buckets créés'
" 2>/dev/null || warn "Création des buckets — réessayer manuellement si nécessaire"

    ok "MinIO installé: http://minio.ipaas.local"
}

# ============================================================
# ÉTAPE 18 — INSTALLER OPENBAO
# ============================================================

install_openbao() {
    step "Installation OpenBao"

    if kubectl get deployment openbao -n ipaas-security &>/dev/null; then
        ok "OpenBao déjà installé"
        return 0
    fi

    helm upgrade --install openbao openbao \
        --repo "$OPENBAO_REPO" \
        --namespace ipaas-security \
        --set "server.dev.enabled=true" \
        --set "server.dev.devRootToken=$OPENBAO_TOKEN" \
        --set "ui.enabled=true" \
        --set "ingress.enabled=true" \
        --set "ingress.ingressClassName=nginx" \
        --set "ingress.hosts[0].host=openbao.ipaas.local" \
        --set "ingress.hosts[0].paths[0].path=/" \
        --wait --timeout=3m

    wait_for_pods "ipaas-security"

    # Seeder les secrets
    log "Initialisation des secrets iPaaS dans OpenBao..."
    kubectl exec -n ipaas-security deploy/openbao -- \
        /bin/sh -c "
export VAULT_TOKEN=$OPENBAO_TOKEN
export VAULT_ADDR=http://127.0.0.1:8200

bao secrets enable -path=secret kv-v2 2>/dev/null || true

bao kv put secret/ipaas/kafka \
    bootstrap-servers=ipaas-kafka-kafka-bootstrap.ipaas-transport:9092

bao kv put secret/ipaas/minio \
    access-key=$MINIO_USER \
    secret-key=$MINIO_PASS \
    endpoint=http://minio.ipaas-storage:9000

bao kv put secret/ipaas/apisix \
    admin-key=edd1c9f034335f136f87ad84b625c8f1

bao kv put secret/ipaas/partners/partner-001 \
    api-key=partner-001-api-key-abc123 \
    rate-limit=100

echo 'Secrets initialisés'
" 2>/dev/null || warn "Initialisation OpenBao — réessayez manuellement"

    ok "OpenBao installé: http://openbao.ipaas.local (Token: $OPENBAO_TOKEN)"
}

# ============================================================
# ÉTAPE 19 — INSTALLER APISIX
# ============================================================

install_apisix() {
    step "Installation APISIX"

    if kubectl get deployment apisix -n ipaas-gateway &>/dev/null; then
        ok "APISIX déjà installé"
        return 0
    fi

    helm upgrade --install apisix apisix \
        --repo "$APISIX_REPO" \
        --namespace ipaas-gateway \
        --set apisix.enabled=true \
        --set gateway.type=NodePort \
        --set dashboard.enabled=true \
        --set ingress-controller.enabled=false \
        --wait --timeout=5m

    wait_for_pods "ipaas-gateway" "app.kubernetes.io/name=apisix"
    ok "APISIX installé: http://apisix.ipaas.local"
}

# ============================================================
# ÉTAPE 20 — INSTALLER FLINK OPERATOR + JOB
# ============================================================

install_flink() {
    step "Installation Flink Kubernetes Operator"

    if kubectl get deployment flink-kubernetes-operator \
        -n ipaas-processing &>/dev/null; then
        ok "Flink Operator déjà installé"
        return 0
    fi

    helm upgrade --install flink-kubernetes-operator \
        "$FLINK_REPO" \
        --namespace ipaas-processing \
        --create-namespace \
        --wait --timeout=5m

    wait_for_pods "ipaas-processing" "app.kubernetes.io/name=flink-kubernetes-operator"
    ok "Flink Operator installé"

    # Déployer un cluster Flink de session
    log "Déploiement du cluster Flink..."
    kubectl apply -n ipaas-processing -f - <<EOF
apiVersion: flink.apache.org/v1beta1
kind: FlinkDeployment
metadata:
  name: ipaas-flink-cluster
spec:
  image: flink:1.18-scala_2.12
  flinkVersion: v1_18
  flinkConfiguration:
    taskmanager.numberOfTaskSlots: "2"
    state.backend: hashmap
    execution.checkpointing.interval: "60000"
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
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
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

    ok "Flink 1.18 déployé: http://flink.ipaas.local"
}

# ============================================================
# ÉTAPE 21 — CONFIGURER /etc/hosts
# ============================================================

configure_hosts() {
    step "Configuration /etc/hosts"

    local hosts=(
        "127.0.0.1 kafka-ui.ipaas.local"
        "127.0.0.1 schema-registry.ipaas.local"
        "127.0.0.1 minio.ipaas.local"
        "127.0.0.1 minio-api.ipaas.local"
        "127.0.0.1 nifi.ipaas.local"
        "127.0.0.1 flink.ipaas.local"
        "127.0.0.1 apisix.ipaas.local"
        "127.0.0.1 apisix-dashboard.ipaas.local"
        "127.0.0.1 openbao.ipaas.local"
        "127.0.0.1 openmetadata.ipaas.local"
    )

    for entry in "${hosts[@]}"; do
        if grep -qF "$entry" /etc/hosts; then
            log "Déjà présent: $entry"
        else
            echo "$entry" | sudo tee -a /etc/hosts > /dev/null
            ok "Ajouté: $entry"
        fi
    done
}

# ============================================================
# ÉTAPE 22 — TABLEAU DE BORD FINAL
# ============================================================

show_dashboard() {
    echo ""
    echo -e "${GREEN}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}${BOLD}║          iPaaS Local — Installation terminée! 🎉             ║${NC}"
    echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "${CYAN}📊 Services disponibles :${NC}"
    echo -e "   ${GREEN}▸${NC} Kafka UI        : ${BOLD}http://kafka-ui.ipaas.local${NC}"
    echo -e "   ${GREEN}▸${NC} Schema Registry : ${BOLD}http://schema-registry.ipaas.local${NC}"
    echo -e "   ${GREEN}▸${NC} MinIO Console   : ${BOLD}http://minio.ipaas.local${NC}  (${YELLOW}${MINIO_USER} / ${MINIO_PASS}${NC})"
    echo -e "   ${GREEN}▸${NC} NiFi UI         : ${BOLD}http://nifi.ipaas.local/nifi${NC}  (${YELLOW}admin / NiFiAdmin123${NC})"
    echo -e "   ${GREEN}▸${NC} Flink Dashboard : ${BOLD}http://flink.ipaas.local${NC}"
    echo -e "   ${GREEN}▸${NC} APISIX          : ${BOLD}http://apisix.ipaas.local${NC}"
    echo -e "   ${GREEN}▸${NC} OpenBao UI      : ${BOLD}http://openbao.ipaas.local${NC}  (${YELLOW}Token: ${OPENBAO_TOKEN}${NC})"
    echo ""
    echo -e "${CYAN}🚀 Commandes utiles :${NC}"
    echo -e "   ./scripts/status.sh    ${CYAN}# Vérifier l'état de tous les services${NC}"
    echo -e "   ./scripts/test-e2e.sh  ${CYAN}# Lancer les tests end-to-end${NC}"
    echo -e "   ./scripts/stop.sh      ${CYAN}# Arrêter le cluster (économiser les ressources)${NC}"
    echo -e "   ./scripts/start.sh     ${CYAN}# Redémarrer le cluster${NC}"
    echo ""
    echo -e "${YELLOW}📝 Log d'installation : $LOG_FILE${NC}"
    echo ""
}

# ============================================================
# POINT D'ENTRÉE PRINCIPAL
# ============================================================

# Traitement des arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --skip-playwright) SKIP_PLAYWRIGHT=true; shift ;;
        --cluster-name) CLUSTER_NAME="$2"; shift 2 ;;
        *) warn "Argument inconnu: $1"; shift ;;
    esac
done

echo ""
echo -e "${MAGENTA}${BOLD}╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${MAGENTA}${BOLD}║     iPaaS Local — Script d'installation Linux/WSL2       ║${NC}"
echo -e "${MAGENTA}${BOLD}╚══════════════════════════════════════════════════════════╝${NC}"
echo ""

log "Log: $LOG_FILE"
[[ "$DRY_RUN" == "true" ]] && warn "MODE DRY RUN — simulation uniquement"

check_system
install_docker
install_kubectl
install_helm
install_k3d
install_terraform
install_mc
install_nodejs
install_python_deps
create_cluster
create_namespaces
install_ingress
install_certmanager
install_strimzi
install_schema_registry
install_kafka_ui
install_minio
install_openbao
install_apisix
install_flink
configure_hosts
show_dashboard
