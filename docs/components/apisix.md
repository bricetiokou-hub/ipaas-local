# APISIX 3.x — API Gateway

## Pourquoi ce choix ?

APISIX est l'API Gateway le plus performant de sa catégorie : basé sur NGINX + OpenResty (LuaJIT), il atteint jusqu'à 140 000 req/s par nœud avec une latence P99 inférieure à 5ms. Pour l'iPaaS, il joue le rôle de point d'entrée unique pour toutes les applications (ERP, Finance, IoT, Partenaires), appliquant l'authentification, le rate limiting et le routage vers Kafka.

APISIX est Apache Software Foundation Top Level Project (depuis 2021), ce qui garantit la pérennité open source. Sa compatibilité avec les plugins Kong (via la bibliothèque de plugins) et son control plane via etcd permettent une configuration entièrement dynamique sans redémarrage.

## Comparatif des alternatives

| Solution | Avantages | Inconvénients | Choix |
|----------|-----------|---------------|-------|
| **APISIX 3.x** | Ultra-performant, plugins Lua natifs, etcd, Apache License | Configuration etcd (complexité) | ✅ **Retenu** |
| Kong Gateway | Écosystème mature, nombreux plugins, entreprise option | Moins performant qu'APISIX, PostgreSQL requis | ❌ |
| Traefik | Simple, auto-discovery K8s, Let's Encrypt natif | Moins de plugins, API management limité | ❌ Trop simple |
| NGINX Ingress | Ultra-stable, Kubernetes natif | Pas d'API management, configuration statique | ❌ |
| AWS API Gateway | Managé, intégration AWS | Lock-in AWS, coût élevé | ❌ |
| Envoy / Istio | Service mesh, mTLS natif | Complexité opérationnelle élevée | ❌ Sur-dimensionné |

## Architecture — Routes et plugins

```mermaid
graph TB
    subgraph Clients["Clients"]
        INT[Applications internes\napp-erp, app-finance, app-iot]
        EXT[Partenaires externes\napp-partenaire]
    end

    subgraph APISIX_GW["APISIX Gateway"]
        subgraph Routes["Routes configurées"]
            R1["/api/erp/*\nUpstream: app-erp:7001"]
            R2["/api/finance/*\nUpstream: app-finance:7002"]
            R3["/api/iot/*\nUpstream: app-iot:7003"]
            R4["/api/partenaire/*\nUpstream: Kafka Producer"]
        end
        subgraph Plugins["Plugins actifs"]
            P1[jwt-auth\nAuthentification JWT]
            P2[key-auth\nAPI Key partenaires]
            P3[limit-count\nRate limiting]
            P4[kafka-logger\nAudit log → Kafka]
            P5[proxy-rewrite\nRewrite headers]
            P6[response-rewrite\nStandardise réponses]
        end
        ETCD[(etcd\nConfiguration store)]
        ADMIN[Admin API\n:9180]
    end

    subgraph Upstream["Upstreams"]
        KAFKA_UP[Kafka Bootstrap\nipaas-transport:9092]
        ERP_UP[app-erp\n:7001]
        FIN_UP[app-finance\n:7002]
        IOT_UP[app-iot\n:7003]
    end

    INT -->|JWT Bearer| P1
    EXT -->|X-API-Key| P2
    P1 & P2 --> P3
    P3 --> P4
    P4 --> Routes

    R1 --> ERP_UP
    R2 --> FIN_UP
    R3 --> IOT_UP
    R4 --> KAFKA_UP

    ADMIN -.->|Configurer| ETCD
    ETCD -.->|Routes dynamiques| Routes
    ETCD -.->|Plugins config| Plugins
```

## Configuration dans ce projet

### Route ERP avec JWT auth et rate limiting

```bash
# Créer une route pour app-erp avec JWT + rate limiting
curl -X POST http://apisix.ipaas.local:9180/apisix/admin/routes \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -d '{
    "name": "route-erp",
    "uri": "/api/erp/*",
    "methods": ["GET", "POST", "PUT", "DELETE"],
    "plugins": {
      "jwt-auth": {},
      "limit-count": {
        "count": 100,
        "time_window": 60,
        "rejected_code": 429,
        "key": "consumer_name"
      },
      "kafka-logger": {
        "broker_list": {
          "ipaas-kafka-kafka-bootstrap.ipaas-transport": 9092
        },
        "kafka_topic": "audit.access.log"
      }
    },
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "app-erp.default.svc.cluster.local:7001": 1
      }
    }
  }'

# Créer un consumer avec JWT
curl -X POST http://apisix.ipaas.local:9180/apisix/admin/consumers \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -d '{
    "username": "erp-service",
    "plugins": {
      "jwt-auth": {
        "key": "erp-service-key",
        "secret": "my-secret-for-erp"
      }
    }
  }'
```

### Route partenaire avec API Key

```bash
curl -X POST http://apisix.ipaas.local:9180/apisix/admin/consumers \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -d '{
    "username": "partner-001",
    "plugins": {
      "key-auth": {
        "key": "partner-001-api-key-abc123"
      },
      "limit-count": {
        "count": 100,
        "time_window": 60
      }
    }
  }'
```

## URLs et accès

| Endpoint | URL | Credentials |
|----------|-----|-------------|
| APISIX Proxy | http://apisix.ipaas.local | — |
| Admin API | http://apisix.ipaas.local:9180 | X-API-KEY header |
| Dashboard | http://apisix-dashboard.ipaas.local | admin / apisix-admin |

```bash
kubectl port-forward svc/apisix 9080:9080 9180:9180 -n ipaas-gateway
```

## Vérification du fonctionnement

```bash
# 1. Lister toutes les routes
curl http://apisix.ipaas.local:9180/apisix/admin/routes \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" | python3 -m json.tool

# 2. Lister les upstreams
curl http://apisix.ipaas.local:9180/apisix/admin/upstreams \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1"

# 3. Tester une route (sans auth)
curl -I http://apisix.ipaas.local/api/erp/health
# Attendu: 401 Unauthorized

# 4. Générer un token JWT pour test
curl -G http://apisix.ipaas.local/apisix/plugin/jwt/sign \
  --data-urlencode "key=erp-service-key"

# 5. Tester avec JWT
TOKEN=$(curl -G http://apisix.ipaas.local/apisix/plugin/jwt/sign \
  --data-urlencode "key=erp-service-key" | jq -r .token)
curl -H "Authorization: Bearer $TOKEN" \
  http://apisix.ipaas.local/api/erp/health
```

## Troubleshooting connu

### Problème 1 : etcd non accessible

```bash
kubectl logs -n ipaas-gateway deploy/apisix | grep -i etcd
kubectl get pods -n ipaas-gateway -l app=etcd

# Vérifier la connexion etcd
kubectl exec -n ipaas-gateway deploy/apisix -- \
  curl -s http://etcd.ipaas-gateway:2379/health
```

### Problème 2 : Route 404 alors qu'elle est configurée

```bash
# APISIX ne recharge pas les routes en temps réel sans etcd
kubectl rollout restart deploy/apisix -n ipaas-gateway

# Vérifier que la route est dans etcd
kubectl exec -n ipaas-gateway deploy/etcd -- \
  etcdctl get /apisix/routes --prefix
```

### Problème 3 : Rate limiting trop agressif

```bash
# Modifier la limite en temps réel via Admin API
curl -X PATCH http://apisix.ipaas.local:9180/apisix/admin/routes/<route-id> \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -d '{"plugins": {"limit-count": {"count": 1000, "time_window": 60}}}'
```
