#!/bin/bash
# =============================================================================
# iPaaS Local — Arrêter le cluster (économiser les ressources)
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-ipaas-local}"

echo "⏹️  Arrêt du cluster k3d: $CLUSTER_NAME"

if k3d cluster list | grep -q "$CLUSTER_NAME"; then
    k3d cluster stop "$CLUSTER_NAME"
    echo "✅ Cluster $CLUSTER_NAME arrêté"
    echo "   Ressources libérées. Pour redémarrer: ./scripts/start.sh"
else
    echo "⚠️  Cluster $CLUSTER_NAME non trouvé ou déjà arrêté"
fi