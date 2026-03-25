#!/bin/bash
# =============================================================================
# iPaaS Local — Démarrer le cluster
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-ipaas-local}"

echo "🚀 Démarrage du cluster k3d: $CLUSTER_NAME"

if ! docker info &>/dev/null; then
    echo "Démarrage de Docker..."
    sudo systemctl start docker 2>/dev/null || sudo service docker start
    sleep 5
fi

if k3d cluster list | grep -q "$CLUSTER_NAME"; then
    k3d cluster start "$CLUSTER_NAME"
    k3d kubeconfig merge "$CLUSTER_NAME" --kubeconfig-switch-context
    kubectl config use-context "k3d-$CLUSTER_NAME"
    echo "✅ Cluster $CLUSTER_NAME démarré"
    kubectl get nodes
else
    echo "❌ Cluster $CLUSTER_NAME non trouvé. Lancez d'abord ./scripts/install.sh"
    exit 1
fi