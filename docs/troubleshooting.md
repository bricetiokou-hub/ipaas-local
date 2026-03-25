# Troubleshooting — Problèmes connus et solutions

## Index des problèmes

1. [Cluster k3d ne démarre pas](#1-cluster-k3d-ne-démarre-pas)
2. [Pods en CrashLoopBackOff](#2-pods-en-crashloopbackoff)
3. [PVC en Pending (stockage)](#3-pvc-en-pending)
4. [Kafka non joignable depuis l'extérieur](#4-kafka-non-joignable-depuis-lextérieur)
5. [NiFi OOM / Timeout](#5-nifi-oom--timeout)
6. [OpenMetadata — démarrage lent](#6-openmetadata--démarrage-lent)
7. [APISIX — 502 Bad Gateway](#7-apisix--502-bad-gateway)
8. [OpenBao sealed après redémarrage](#8-openbao-sealed-après-redémarrage)
9. [WSL2 — mémoire insuffisante](#9-wsl2--mémoire-insuffisante)
10. [Ingress — 404 Not Found](#10-ingress--404-not-found)

---

## 1. Cluster k3d ne démarre pas

**Symptôme** : `k3d cluster create` échoue ou les nœuds restent en NotReady.

```bash
# Diagnostic
k3d cluster list
docker ps -a | grep k3d
docker logs k3d-ipaas-local-server-0

# Causes fréquentes
docker info | grep -E "memory|cpu|disk"  # Ressources insuffisantes
```

**Fix** : Vérifier que Docker Desktop a au moins 12 GB RAM et 4 CPU assignés.

```bash
# Supprimer et recréer le cluster
k3d cluster delete ipaas-local
k3d cluster create ipaas-local --servers 1 --agents 2 --wait
```

---

## 2. Pods en CrashLoopBackOff

**Diagnostic général** :

```bash
# Voir les logs du pod crashé
kubectl logs <pod-name> -n <namespace> --previous

# Voir les événements du pod
kubectl describe pod <pod-name> -n <namespace> | tail -30

# Vérifier les limites de ressources
kubectl top pod <pod-name> -n <namespace>
```

**Kafka CrashLoopBackOff** :
```bash
kubectl logs ipaas-kafka-kafka-0 -n ipaas-transport | grep -i "error\|exception\|fatal"
# Cause fréquente : JVM heap trop petit
# Fix : augmenter la RAM dans les values Helm
```

**NiFi CrashLoopBackOff** :
```bash
kubectl logs -n ipaas-orchestration deploy/nifi | grep "Error\|Exception"
# Cause fréquente : bootstrap.conf mal configuré ou JAVA_OPTS insuffisant
```

**Flink CrashLoopBackOff** :
```bash
kubectl logs -n ipaas-processing -l component=jobmanager
# Cause : cert-manager non installé (requis pour Flink Operator)
kubectl get pods -n cert-manager
```

---

## 3. PVC en Pending

**Symptôme** : Les pods restent en Pending car les PersistentVolumeClaims ne peuvent pas être satisfaits.

```bash
# Lister les PVCs en attente
kubectl get pvc -A | grep Pending

# Voir pourquoi le PVC est Pending
kubectl describe pvc <pvc-name> -n <namespace>
# Message typique: "no persistent volumes available for this claim"

# Vérifier les StorageClasses disponibles
kubectl get storageclass
```

**Fix pour k3d** : Le provisioner `local-path` est disponible par défaut.

```bash
# Vérifier que local-path est le default
kubectl get sc local-path
# Si pas de (default), le définir :
kubectl patch storageclass local-path \
  -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

---

## 4. Kafka non joignable depuis l'extérieur

**Symptôme** : `kafka-console-producer.sh --bootstrap-server localhost:9092` échoue depuis Windows.

```bash
# Vérifier le port-forward
kubectl port-forward svc/ipaas-kafka-kafka-bootstrap 9092:9092 -n ipaas-transport &

# Tester la connexion
nc -z localhost 9092 && echo "Port ouvert" || echo "Port fermé"

# Problème DNS spécifique à Kafka :
# Kafka retourne son hostname interne (ipaas-kafka-kafka-0.ipaas-kafka-kafka-brokers)
# que le client ne peut pas résoudre depuis l'extérieur

# Fix : ajouter advertised.listeners dans la config Kafka
kubectl edit kafka ipaas-kafka -n ipaas-transport
# Ajouter dans spec.kafka.listeners:
#   - name: external
#     port: 9094
#     type: nodeport
#     tls: false
```

---

## 5. NiFi OOM / Timeout

**Symptôme** : NiFi redémarre fréquemment ou l'interface est très lente.

```bash
kubectl logs -n ipaas-orchestration deploy/nifi | grep -i "OutOfMemoryError\|GC overhead"
kubectl top pod -n ipaas-orchestration
```

**Fix** :
```yaml
# Dans les values Helm NiFi
nifi:
  env:
    JAVA_OPTS: "-Xms2g -Xmx4g -XX:+UseG1GC -XX:MaxGCPauseMillis=200"
  resources:
    requests:
      memory: 4Gi
    limits:
      memory: 6Gi
```

---

## 6. OpenMetadata — démarrage lent

**Symptôme** : OpenMetadata met 10-15 minutes à démarrer (normal) mais reste bloqué (anormal).

```bash
# Vérifier l'ordre de démarrage (MySQL doit démarrer avant OpenMetadata)
kubectl get pods -n ipaas-governance -w

# OpenMetadata exécute des migrations MySQL au premier démarrage
kubectl logs -n ipaas-governance deploy/openmetadata | grep -i "migration\|error"

# Elasticsearch doit être green avant OpenMetadata
kubectl exec -n ipaas-governance deploy/elasticsearch -- \
  curl -s http://localhost:9200/_cluster/health | python3 -m json.tool
# Vérifier que "status" = "green" ou "yellow"
```

**Fix** : Patience — le premier démarrage prend 5-15 minutes. Si bloqué après 20 minutes :

```bash
kubectl rollout restart deploy/openmetadata -n ipaas-governance
```

---

## 7. APISIX — 502 Bad Gateway

**Symptôme** : Les requêtes via APISIX retournent 502.

```bash
# Vérifier les logs APISIX
kubectl logs -n ipaas-gateway deploy/apisix | grep "error\|502"

# Vérifier que l'upstream est joignable
kubectl exec -n ipaas-gateway deploy/apisix -- \
  curl -I http://app-erp.default.svc.cluster.local:7001/health

# Vérifier la configuration de l'upstream dans APISIX
curl http://apisix.ipaas.local:9180/apisix/admin/upstreams \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1"
```

**Fix** : L'upstream doit pointer vers le service Kubernetes correct avec le namespace :

```bash
# Format correct: service.namespace.svc.cluster.local:port
# Exemple: app-erp.default.svc.cluster.local:7001

# Mettre à jour l'upstream
curl -X PUT http://apisix.ipaas.local:9180/apisix/admin/upstreams/1 \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -d '{"nodes": {"app-erp.default.svc.cluster.local:7001": 1}, "type": "roundrobin"}'
```

---

## 8. OpenBao sealed après redémarrage

**Symptôme** : `bao status` retourne `Sealed: true`.

```bash
export VAULT_ADDR=http://localhost:8200
bao status | grep Sealed

# En mode dev (local), OpenBao ne devrait pas être sealed
# Si oui, vérifier que le démarrage est bien en mode dev :
kubectl describe deploy openbao -n ipaas-security | grep "BAO_DEV\|dev-mode"
```

**Fix pour environnement de dev** :

```bash
# Redémarrer en mode dev
kubectl set env deploy/openbao BAO_DEV=true BAO_DEV_ROOT_TOKEN_ID=root-token-local \
  -n ipaas-security
kubectl rollout restart deploy/openbao -n ipaas-security
```

---

## 9. WSL2 — mémoire insuffisante

**Symptôme** : Les pods sont OOMKilled, WSL2 consomme toute la RAM Windows.

```powershell
# Vérifier la consommation WSL2 depuis PowerShell
Get-Process -Name "vmmem" | Select-Object WorkingSet

# Créer ou modifier C:\Users\<user>\.wslconfig
@"
[wsl2]
memory=12GB
processors=4
swap=4GB
"@ | Out-File -FilePath "$env:USERPROFILE\.wslconfig" -Encoding UTF8

# Appliquer
wsl --shutdown
# Relancer WSL2
```

---

## 10. Ingress — 404 Not Found

**Symptôme** : http://kafka-ui.ipaas.local retourne 404.

```bash
# Vérifier les Ingress créés
kubectl get ingress -A | grep ipaas

# Vérifier la classe Ingress
kubectl get ingress kafka-ui -n ipaas-monitoring -o yaml | grep ingressClassName

# Vérifier que nginx ingress est Running
kubectl get pods -n ingress-nginx

# Vérifier les annotations Ingress
kubectl describe ingress kafka-ui -n ipaas-monitoring | grep -A5 "Annotations\|Rules"
```

**Fix** : S'assurer que l'IngressClass "nginx" est bien utilisée :

```yaml
# Dans les values Helm
kafkaUi:
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - host: kafka-ui.ipaas.local
        paths:
          - path: /
            pathType: Prefix
```

```bash
# Vérifier les /etc/hosts WSL2 (pas Windows)
cat /etc/hosts | grep ipaas

# Si manquant, ajouter :
echo "127.0.0.1 kafka-ui.ipaas.local" | sudo tee -a /etc/hosts
```

---

## Commandes de diagnostic rapide

```bash
#!/bin/bash
# Script de diagnostic global iPaaS
echo "=== NODES ==="
kubectl get nodes

echo "=== PODS ALL NAMESPACES ==="
kubectl get pods -A | grep -v Running | grep -v Completed

echo "=== PVC PENDING ==="
kubectl get pvc -A | grep -v Bound

echo "=== EVENTS (recent errors) ==="
kubectl get events -A --sort-by='.lastTimestamp' | grep -i "error\|failed\|backoff" | tail -20

echo "=== RESOURCE USAGE ==="
kubectl top nodes 2>/dev/null || echo "metrics-server not available"

echo "=== KAFKA STATUS ==="
kubectl get kafka -A

echo "=== FLINK STATUS ==="
kubectl get flinkdeployment -A 2>/dev/null || echo "Flink operator not installed"
```
