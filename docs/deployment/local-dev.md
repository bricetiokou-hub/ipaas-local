# Déploiement local — k3d WSL2 Ubuntu 24.04

## Vue d'ensemble

Ce guide explique comment déployer l'iPaaS complet sur votre machine locale en utilisant k3d (k3s in Docker) dans WSL2. L'ensemble du stack peut être opérationnel en moins de 30 minutes.

```mermaid
flowchart TD
    A[Windows 11 / 10] --> B[WSL2 Ubuntu 24.04]
    B --> C[Docker Engine]
    C --> D[k3d cluster: ipaas-local]
    D --> E[8 namespaces K8s]
    E --> F1[ipaas-transport\nKafka KRaft]
    E --> F2[ipaas-monitoring\nSchema Registry + Kafka UI]
    E --> F3[ipaas-storage\nMinIO]
    E --> F4[ipaas-processing\nFlink]
    E --> F5[ipaas-orchestration\nNiFi]
    E --> F6[ipaas-gateway\nAPISIX]
    E --> F7[ipaas-security\nOpenBao]
    E --> F8[ipaas-governance\nOpenMetadata]
```

## Prérequis

### Windows
- Windows 10 build 19041+ ou Windows 11
- WSL2 activé (voir section Installation)
- Docker Desktop ou Docker Engine dans WSL2
- 16 GB RAM recommandé (12 GB minimum)
- 50 GB disque libre

### WSL2 Ubuntu 24.04
- Ubuntu 24.04 LTS depuis le Microsoft Store
- Utilisateur non-root avec accès sudo
- Internet depuis WSL2

## Installation pas à pas

### Étape 1 — Activer WSL2 (PowerShell Admin)

```powershell
# Activer WSL
dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart
dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart

# Redémarrer Windows
Restart-Computer

# Après redémarrage, définir WSL2 par défaut
wsl --set-default-version 2

# Installer Ubuntu 24.04
wsl --install -d Ubuntu-24.04
```

### Étape 2 — Configurer .wslconfig (optimisation)

Créer `C:\Users\<votre-user>\.wslconfig` :

```ini
[wsl2]
memory=12GB
processors=4
swap=4GB
localhostForwarding=true
nestedVirtualization=true

[experimental]
autoMemoryReclaim=gradual
```

```powershell
# Appliquer la configuration
wsl --shutdown
# Puis relancer Ubuntu depuis le menu Démarrer
```

### Étape 3 — Docker Engine dans WSL2

```bash
# Depuis WSL2 Ubuntu 24.04

# Ajouter le repo Docker officiel
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
  sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
  https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Ajouter votre user au groupe docker (évite sudo)
sudo usermod -aG docker $USER
newgrp docker

# Démarrer Docker (WSL2 n'a pas systemd par défaut sur Ubuntu 22.04)
# Sur Ubuntu 24.04 avec systemd activé :
sudo systemctl enable --now docker

# Test
docker run --rm hello-world
```

### Étape 4 — Installer kubectl, Helm, k3d

```bash
# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -Ls https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
chmod +x kubectl && sudo mv kubectl /usr/local/bin/

# Helm
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# k3d
curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash

# Vérification
kubectl version --client
helm version
k3d version
```

### Étape 5 — Créer le cluster k3d

```bash
# Créer le cluster ipaas-local avec 3 nœuds
k3d cluster create ipaas-local \
  --servers 1 \
  --agents 2 \
  --port "80:80@loadbalancer" \
  --port "443:443@loadbalancer" \
  --port "9092:9092@loadbalancer" \
  --k3s-arg "--disable=traefik@server:0" \
  --image rancher/k3s:v1.28.6-k3s2 \
  --wait

# Vérifier le cluster
kubectl get nodes
kubectl get pods -a

# Configurer le kubeconfig
k3d kubeconfig merge ipaas-local --kubeconfig-switch-context
kubectl config use-context k3d-ipaas-local
```

### Étape 6 — Créer les namespaces

```bash
for ns in ipaas-transport ipaas-monitoring ipaas-storage ipaas-processing \
           ipaas-orchestration ipaas-gateway ipaas-security ipaas-governance; do
  kubectl create namespace $ns --dry-run=client -o yaml | kubectl apply -f -
done

kubectl get namespaces | grep ipaas
```

### Étape 7 — Installer Nginx Ingress Controller

```bash
helm upgrade --install ingress-nginx ingress-nginx \
  --repo https://kubernetes.github.io/ingress-nginx \
  --namespace ingress-nginx \
  --create-namespace \
  --set controller.service.type=NodePort \
  --set controller.hostNetwork=true \
  --set controller.kind=DaemonSet \
  --wait --timeout=5m

kubectl get pods -n ingress-nginx
```

### Étape 8 — Ajouter les entrées /etc/hosts

```bash
sudo tee -a /etc/hosts << 'EOF'
# iPaaS Local — k3d
127.0.0.1  kafka-ui.ipaas.local
127.0.0.1  schema-registry.ipaas.local
127.0.0.1  minio.ipaas.local
127.0.0.1  minio-api.ipaas.local
127.0.0.1  nifi.ipaas.local
127.0.0.1  flink.ipaas.local
127.0.0.1  apisix.ipaas.local
127.0.0.1  apisix-dashboard.ipaas.local
127.0.0.1  openbao.ipaas.local
127.0.0.1  openmetadata.ipaas.local
EOF
```

### Étape 9 — Déployer la stack iPaaS

```bash
# Depuis le répertoire racine du projet
./scripts/install.sh

# Ou manuellement composant par composant :
./scripts/install.sh --component kafka
./scripts/install.sh --component schema-registry
./scripts/install.sh --component kafka-ui
./scripts/install.sh --component minio
./scripts/install.sh --component nifi
./scripts/install.sh --component flink
./scripts/install.sh --component apisix
./scripts/install.sh --component openbao
./scripts/install.sh --component openmetadata
```

### Étape 10 — Vérifier le déploiement

```bash
# Statut global
./scripts/status.sh

# Attendre que tout soit Running (peut prendre 10-15 min pour OpenMetadata)
watch kubectl get pods -A | grep -v Running | grep -v Completed

# Tester les URLs
curl -I http://kafka-ui.ipaas.local
curl -I http://minio.ipaas.local
curl -I http://nifi.ipaas.local/nifi
```

## Commandes utiles du quotidien

```bash
# Démarrer le cluster (après arrêt)
./scripts/start.sh

# Arrêter le cluster (économiser les ressources)
./scripts/stop.sh

# Statut complet
./scripts/status.sh

# Reset complet (supprime et recrée tout)
./scripts/reset.sh

# Logs d'un composant
kubectl logs -n ipaas-transport -l app=strimzi-cluster-operator -f

# Ressources consommées
kubectl top nodes
kubectl top pods -A | sort -k4 -rn | head -20
```

## Troubleshooting WSL2

### WSL2 ne démarre pas

```powershell
# Mettre à jour le kernel WSL2
wsl --update
wsl --shutdown
# Relancer Ubuntu
```

### Docker ne démarre pas dans WSL2

```bash
# Sur Ubuntu 24.04 avec systemd
sudo systemctl status docker
sudo systemctl start docker

# Si systemd n'est pas activé (Ubuntu 22.04 sans mise à jour)
sudo service docker start
# Ajouter dans ~/.bashrc :
echo "sudo service docker start" >> ~/.bashrc
```

### k3d : nodes NotReady

```bash
kubectl describe node | grep -A5 "Conditions:"
k3d node list

# Redémarrer le cluster
k3d cluster stop ipaas-local
k3d cluster start ipaas-local
```
