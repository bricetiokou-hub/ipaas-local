#!/usr/bin/env bash
# =============================================================================
# install-openshift.sh — Déploiement iPaaS sur OpenShift
# Usage: ./install-openshift.sh --cluster-domain apps.cluster.example.com
# =============================================================================
set -euo pipefail

BOLD='\033[1m'; GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
OK="${GREEN}✅${NC}"; FAIL="${RED}❌${NC}"; WARN="${YELLOW}⚠️ ${NC}"

CLUSTER_DOMAIN="${CLUSTER_DOMAIN:-apps.cluster.example.com}"
NS_PREFIX="ipaas"
HELM_VALUES="$(dirname "$0")/../helm/values.openshift.yaml"

# Parse args
while [[ $# -gt 0 ]]; do
  case $1 in
    --cluster-domain) CLUSTER_DOMAIN="$2"; shift 2 ;;
    *) shift ;;
  esac
done

log() { echo -e "${BOLD}[$(date +'%H:%M:%S')]${NC} $*"; }

# ─── Vérifications OpenShift ──────────────────────────────────────────────────
check_openshift() {
  log "Vérification de la connexion OpenShift..."
  if ! oc whoami &>/dev/null; then
    echo -e "${FAIL} Non connecté à OpenShift. Faites 'oc login' d'abord."
    exit 1
  fi
  local user
  user=$(oc whoami)
  echo -e "${OK} Connecté comme : $user"

  # Vérifier droits cluster-admin
  if oc auth can-i create clusterrole --all-namespaces &>/dev/null; then
    echo -e "${OK} Droits cluster-admin confirmés"
  else
    echo -e "${WARN} Droits cluster-admin non détectés — certaines opérations peuvent échouer"
  fi
}

# ─── SCC pour les namespaces ──────────────────────────────────────────────────
setup_scc() {
  log "Configuration des SCC OpenShift..."

  for ns in ipaas-transport ipaas-orchestration ipaas-processing ipaas-storage \
            ipaas-gateway ipaas-security ipaas-governance ipaas-monitoring; do
    oc create namespace "$ns" --dry-run=client -o yaml | oc apply -f - &>/dev/null
    # Strimzi nécessite des SCC spécifiques
    oc adm policy add-scc-to-group anyuid "system:serviceaccounts:$ns" &>/dev/null || true
    echo -e "${OK} Namespace $ns configuré"
  done

  # Strimzi SCC
  oc adm policy add-scc-to-user anyuid \
    "system:serviceaccount:ipaas-transport:strimzi-kafka-operator" 2>/dev/null || true
}

# ─── Installation composants ──────────────────────────────────────────────────
install_components() {
  log "Installation des composants avec overrides OpenShift..."

  # Kafka
  helm upgrade --install strimzi-kafka-operator strimzi/strimzi-kafka-operator \
    -n ipaas-transport \
    -f "$HELM_VALUES" \
    --set "watchNamespaces={ipaas-transport}" \
    --wait --timeout 300s
  echo -e "${OK} Strimzi Operator"

  # Appliquer le Kafka CR
  CLUSTER_DOMAIN="$CLUSTER_DOMAIN" \
    envsubst < "$(dirname "$0")/../k8s/kafka/kafka-kraft-cluster.yaml" | \
    oc apply -f -
  echo -e "${OK} Kafka KRaft CR"

  # Autres composants
  for comp in schema-registry kafka-ui nifi minio flink apisix openbao openmetadata; do
    log "Installation $comp..."
    helm upgrade --install "$comp" \
      -f "$(dirname "$0")/../helm/values.yaml" \
      -f "$HELM_VALUES" \
      -n "ipaas-${comp%%-*}" \
      --create-namespace \
      --timeout 600s 2>/dev/null || echo -e "${WARN} $comp : vérifier manuellement"
  done
}

# ─── Routes OpenShift ─────────────────────────────────────────────────────────
create_routes() {
  log "Création des Routes OpenShift (domaine: $CLUSTER_DOMAIN)..."

  declare -A SVC_ROUTES=(
    ["kafka-ui"]="ipaas-monitoring:80"
    ["nifi"]="ipaas-orchestration:8080"
    ["minio-console"]="ipaas-storage:9001"
    ["flink-jobmanager-rest"]="ipaas-processing:8081"
    ["apisix-dashboard"]="ipaas-gateway:80"
    ["openbao"]="ipaas-security:8200"
    ["openmetadata"]="ipaas-governance:8585"
  )

  for name in "${!SVC_ROUTES[@]}"; do
    local ns_port="${SVC_ROUTES[$name]}"
    local ns="${ns_port%%:*}"
    local port="${ns_port##*:}"
    oc create route edge "$name" \
      --service="$name" \
      --port="$port" \
      --hostname="${name}.${CLUSTER_DOMAIN}" \
      -n "$ns" \
      --dry-run=client -o yaml | oc apply -f - &>/dev/null && \
      echo -e "${OK} Route : https://${name}.${CLUSTER_DOMAIN}" || \
      echo -e "${WARN} Route $name : à créer manuellement"
  done
}

main() {
  echo -e "${BOLD}iPaaS OpenShift — Déploiement (domaine: $CLUSTER_DOMAIN)${NC}"
  echo ""
  check_openshift
  setup_scc
  install_components
  create_routes
  log "Déploiement terminé. Vérifier avec : oc get pods -A -l ipaas/managed=true"
}

main "$@"
