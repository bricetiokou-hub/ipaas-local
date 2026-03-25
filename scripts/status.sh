#!/bin/bash
# =============================================================================
# iPaaS Local — Script de vérification du statut
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

check() {
    local name="$1"
    local cmd="$2"
    if eval "$cmd" &>/dev/null; then
        echo -e "  ${GREEN}✅${NC} $name"
    else
        echo -e "  ${RED}❌${NC} $name"
    fi
}

echo -e "\n${CYAN}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║         iPaaS Local — Statut du cluster          ║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════╝${NC}\n"

echo -e "${CYAN}🔷 Outils locaux${NC}"
check "docker"     "docker info"
check "kubectl"    "kubectl version --client"
check "helm"       "helm version"
check "k3d"        "k3d version"

echo -e "\n${CYAN}🔷 Cluster k3d${NC}"
check "cluster ipaas-local" "k3d cluster list | grep -q ipaas-local"
echo -e "\n  Nœuds:"
kubectl get nodes --no-headers 2>/dev/null | while read -r line; do
    status=$(echo "$line" | awk '{print $2}')
    name=$(echo "$line" | awk '{print $1}')
    if [[ "$status" == "Ready" ]]; then
        echo -e "    ${GREEN}✅${NC} $name ($status)"
    else
        echo -e "    ${RED}❌${NC} $name ($status)"
    fi
done

echo -e "\n${CYAN}🔷 Pods par namespace${NC}"
namespaces=(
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
    total=$(kubectl get pods -n "$ns" --no-headers 2>/dev/null | wc -l)
    running=$(kubectl get pods -n "$ns" --no-headers 2>/dev/null | grep -c "Running" || true)
    if [[ "$total" -eq 0 ]]; then
        echo -e "  ${YELLOW}⚠️${NC}  $ns — aucun pod"
    elif [[ "$running" -eq "$total" ]]; then
        echo -e "  ${GREEN}✅${NC} $ns — ${running}/${total} Running"
    else
        echo -e "  ${RED}❌${NC} $ns — ${running}/${total} Running"
    fi
done

echo -e "\n${CYAN}🔷 Services HTTP${NC}"
services=(
    "kafka-ui.ipaas.local"
    "minio.ipaas.local"
    "nifi.ipaas.local"
    "flink.ipaas.local"
    "apisix.ipaas.local"
    "openbao.ipaas.local"
    "openmetadata.ipaas.local"
)

for svc in "${services[@]}"; do
    if curl -sf --max-time 3 "http://${svc}" &>/dev/null || \
       curl -sf --max-time 3 "http://${svc}/health" &>/dev/null; then
        echo -e "  ${GREEN}✅${NC} http://$svc"
    else
        echo -e "  ${RED}❌${NC} http://$svc (non joignable)"
    fi
done

echo -e "\n${CYAN}🔷 Applications simulées${NC}"
for port in 7001 7002 7003 7004; do
    app_names=([7001]="app-erp" [7002]="app-finance" [7003]="app-iot" [7004]="app-partenaire")
    if curl -sf --max-time 2 "http://localhost:${port}/health" &>/dev/null; then
        echo -e "  ${GREEN}✅${NC} ${app_names[$port]} (:$port)"
    else
        echo -e "  ${YELLOW}⚠️${NC}  ${app_names[$port]} (:$port) — non démarré"
    fi
done

echo -e "\n${CYAN}🔷 Ressources${NC}"
kubectl top nodes 2>/dev/null || echo -e "  ${YELLOW}⚠️${NC}  metrics-server non disponible"
echo ""