#!/bin/bash
# =============================================================================
# iPaaS Local — Reset complet (supprime et recrée le cluster)
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-ipaas-local}"

echo "⚠️  ATTENTION: Cette opération va SUPPRIMER le cluster $CLUSTER_NAME"
echo "   Toutes les données non persistées seront perdues!"
echo ""
read -r -p "Confirmer la suppression? (oui/non): " confirm

if [[ "$confirm" != "oui" ]]; then
    echo "Opération annulée."
    exit 0
fi

echo "🗑️  Suppression du cluster $CLUSTER_NAME..."
k3d cluster delete "$CLUSTER_NAME" 2>/dev/null || true

echo "🚀 Recréation du cluster..."
./scripts/install.sh

echo "✅ Reset terminé"