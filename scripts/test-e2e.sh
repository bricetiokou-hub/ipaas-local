#!/bin/bash
# =============================================================================
# iPaaS Local — Tests end-to-end
# =============================================================================
set -euo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS=0
FAIL=0
SKIP=0

test_http() {
    local name="$1"
    local url="$2"
    local expected_code="${3:-200}"

    if curl -sf --max-time 10 -o /dev/null -w "%{http_code}" "$url" | grep -q "$expected_code"; then
        echo -e "  ${GREEN}✅${NC} $name"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}❌${NC} $name ($url → attendu $expected_code)"
        FAIL=$((FAIL + 1))
    fi
}

test_kafka_topic() {
    local topic="$1"
    if kubectl run kafka-test-$RANDOM --rm -it --restart=Never \
        --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
        --timeout=30s \
        -- kafka-topics.sh --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 \
        --list 2>/dev/null | grep -q "$topic"; then
        echo -e "  ${GREEN}✅${NC} Kafka topic: $topic"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}❌${NC} Kafka topic manquant: $topic"
        FAIL=$((FAIL + 1))
    fi
}

echo -e "\n${YELLOW}╔══════════════════════════════════════════╗${NC}"
echo -e "${YELLOW}║     iPaaS Local — Tests E2E              ║${NC}"
echo -e "${YELLOW}╚══════════════════════════════════════════╝${NC}\n"

echo -e "${YELLOW}🔷 Tests Services HTTP${NC}"
test_http "Kafka UI"        "http://kafka-ui.ipaas.local" "200"
test_http "MinIO API"       "http://minio-api.ipaas.local/minio/health/live" "200"
test_http "NiFi"            "http://nifi.ipaas.local/nifi" "200"
test_http "Flink"           "http://flink.ipaas.local/overview" "200"
test_http "APISIX (401)"    "http://apisix.ipaas.local/api/erp/health" "401"
test_http "OpenBao"         "http://openbao.ipaas.local/v1/sys/health" "200"
test_http "OpenMetadata"    "http://openmetadata.ipaas.local/api/v1/system/version" "200"
test_http "Schema Registry" "http://schema-registry.ipaas.local/subjects" "200"

echo -e "\n${YELLOW}🔷 Tests Apps simulées${NC}"
test_http "app-erp health"        "http://localhost:7001/health" "200"
test_http "app-finance health"    "http://localhost:7002/health" "200"
test_http "app-iot health"        "http://localhost:7003/health" "200"
test_http "app-partenaire health" "http://localhost:7004/health" "200"

echo -e "\n${YELLOW}🔷 Tests Kafka Topics${NC}"
test_kafka_topic "exchange.erp.finance"
test_kafka_topic "exchange.iot.telemetrie"
test_kafka_topic "exchange.partenaire.commandes"

echo -e "\n${YELLOW}═══════════════════════════════════════════${NC}"
echo -e "Résultats: ${GREEN}✅ $PASS passés${NC} | ${RED}❌ $FAIL échoués${NC} | ⏭️  $SKIP ignorés"
echo ""

if [[ $FAIL -gt 0 ]]; then
    echo -e "${RED}Tests échoués. Consultez docs/troubleshooting.md${NC}"
    exit 1
else
    echo -e "${GREEN}Tous les tests sont passés!${NC}"
    exit 0
fi