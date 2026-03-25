# 🚀 iPaaS Local — Integration Platform as a Service

[![Build Status](https://github.com/your-org/ipaas-local/actions/workflows/validate.yml/badge.svg)](https://github.com/your-org/ipaas-local/actions)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)
[![Kafka](https://img.shields.io/badge/Kafka-4.1.0_KRaft-231F20?logo=apachekafka)](https://kafka.apache.org/)
[![NiFi](https://img.shields.io/badge/NiFi-1.23.2-728E9B)](https://nifi.apache.org/)
[![Flink](https://img.shields.io/badge/Flink-1.18-E6526F?logo=apacheflink)](https://flink.apache.org/)
[![k3d](https://img.shields.io/badge/k3d-5.x-FCA121)](https://k3d.io/)

> **Plateforme d'intégration locale** pour le développement et la validation d'architectures iPaaS — déployée sur k3d (Kubernetes in Docker) dans WSL2 Ubuntu 24.04. Simule un environnement production complet avec Kafka, NiFi, Flink, APISIX, MinIO, OpenBao et OpenMetadata.

---

## 📋 Table des matières

- [Description](#-description)
- [Architecture](#️-architecture)
- [Prérequis](#-prérequis)
- [Quick Start](#-quick-start)
- [Installation détaillée](#️-installation-détaillée)
  - [Windows (PowerShell)](#windows-powershell)
  - [Linux / WSL2 (Bash)](#linux--wsl2-bash)
- [Services et URLs](#-services-et-urls)
- [Applications simulées](#-applications-simulées)
- [Lancer les tests](#-lancer-les-tests)
- [Structure du projet](#-structure-du-projet)
- [Documentation](#-documentation)
- [Contribution](#-contribution)
- [Licence](#-licence)

---

## 📖 Description

Ce projet fournit une **plateforme d'intégration complète** (iPaaS) déployée localement, conçue pour :

- **Développer et tester** des flux d'intégration entre systèmes hétérogènes (ERP, Finance, IoT, Partenaires)
- **Valider les architectures** avant déploiement sur OpenShift/Kubernetes en production
- **Former les équipes** aux patterns d'intégration modernes (Event-Driven, API-First, Data Mesh)
- **Prototyper** des pipelines de données complexes avec traitement en flux

### Stack technique

| Composant | Technologie | Version | Rôle |
|-----------|-------------|---------|------|
| **Messagerie** | Apache Kafka (Strimzi KRaft) | 4.1.0 | Bus d'événements central |
| **Schema Registry** | Confluent Schema Registry | 7.6 | Gouvernance des schémas Avro/JSON |
| **Monitoring Kafka** | Kafka UI | Latest | Interface de supervision Kafka |
| **Object Storage** | MinIO | Latest | Stockage S3-compatible |
| **Orchestration** | Apache NiFi | 1.23.2 | Routage et transformation de données |
| **Stream Processing** | Apache Flink | 1.18 | Traitement en flux temps réel |
| **API Gateway** | APISIX | 3.x | Gateway, rate limiting, authentification |
| **Secrets Manager** | OpenBao | 2.5 | Gestion des secrets et certificats |
| **Data Catalog** | OpenMetadata | 1.12 | Gouvernance et lignage des données |
| **Infrastructure** | k3d (k3s in Docker) | 5.x | Cluster Kubernetes local |

---

## 🏛️ Architecture

```mermaid
graph TB
    subgraph Sources["📥 Sources de données"]
        ERP[app-erp\n:7001]
        FIN[app-finance\n:7002]
        IOT[app-iot\n:7003]
        EXT[app-partenaire\n:7004]
    end
    subgraph Gateway["🔐 Gateway & Sécurité"]
        APISIX[APISIX Gateway\nRate limiting / Auth]
        BAO[OpenBao\nSecrets Manager]
    end
    subgraph Messaging["📨 Messagerie"]
        KAFKA[Apache Kafka KRaft 4.1.0]
        SR[Schema Registry]
    end
    subgraph Processing["⚙️ Traitement"]
        NIFI[Apache NiFi]
        FLINK[Apache Flink]
    end
    subgraph Storage["💾 Stockage"]
        MINIO[MinIO S3]
    end
    ERP & FIN & IOT & EXT -->|REST| APISIX
    APISIX --> KAFKA
    KAFKA <--> SR
    KAFKA --> NIFI & FLINK
    NIFI & FLINK --> MINIO
    BAO -.->|Secrets| APISIX & NIFI & FLINK
```

> 📄 Architecture détaillée : [docs/architecture/global.md](docs/architecture/global.md)

---

## ✅ Prérequis

### Prérequis minimaux

| Ressource | Minimum | Recommandé |
|-----------|---------|------------|
| RAM | 12 GB | 16 GB |
| CPU | 4 cœurs | 8 cœurs |
| Disque | 50 GB | 100 GB |
| OS | Windows 10 21H2 / Ubuntu 22.04 | Windows 11 / Ubuntu 24.04 |

### Outils requis (installés automatiquement par les scripts)

- **Docker** (Docker Desktop sur Windows, Docker Engine sur Linux)
- **kubectl** >= 1.27
- **Helm** >= 3.12
- **k3d** >= 5.6
- **git** >= 2.40

---

## ⚡ Quick Start

### Windows (< 5 minutes après installation)

```powershell
# 1. Cloner le repo
git clone https://github.com/your-org/ipaas-local.git
cd ipaas-local

# 2. Installation complète automatisée (PowerShell en tant qu'Admin)
.\scripts\install-windows.ps1 -GitHubRepoUrl "https://github.com/your-org/ipaas-local"

# 3. Vérifier le statut
.\scripts\status.sh   # (depuis WSL2)
```

### Linux / WSL2

```bash
# 1. Cloner le repo
git clone https://github.com/your-org/ipaas-local.git
cd ipaas-local

# 2. Installation complète
chmod +x scripts/install-linux.sh
./scripts/install-linux.sh

# 3. Vérifier le statut
./scripts/status.sh
```

---

## 🛠️ Installation détaillée

### Windows (PowerShell)

```powershell
# Lancer PowerShell en tant qu'Administrateur
# Puis exécuter :

.\scripts\install-windows.ps1 `
  -GitHubRepoUrl "https://github.com/your-org/ipaas-local" `
  -GitUserName "Votre Nom" `
  -GitUserEmail "votre@email.com"

# Options disponibles :
#   -SkipDockerDesktop    Ne pas installer Docker Desktop
#   -DryRun               Simuler sans exécuter
```

Le script installe automatiquement : WSL2, Ubuntu 24.04, Docker Desktop, kubectl, Helm, k3d, Scoop et tous les outils nécessaires.

> 📄 Guide complet : [docs/deployment/local-dev.md](docs/deployment/local-dev.md)

### Linux / WSL2 (Bash)

```bash
# Ubuntu 22.04 ou 24.04 requis
./scripts/install-linux.sh

# Variables personnalisables (en tête du script) :
# CLUSTER_NAME="ipaas-local"
# MINIO_USER="minioadmin"
# MINIO_PASS="MinIO@dmin123"
# OPENBAO_TOKEN="root-token-local"
```

---

## 🌐 Services et URLs

Après déploiement, les services sont accessibles via :

| Service | URL locale | Credentials |
|---------|-----------|-------------|
| **Kafka UI** | http://kafka-ui.ipaas.local | — |
| **MinIO Console** | http://minio.ipaas.local | minioadmin / MinIO@dmin123 |
| **NiFi UI** | http://nifi.ipaas.local/nifi | admin / NiFiAdmin123 |
| **Flink Dashboard** | http://flink.ipaas.local | — |
| **APISIX Dashboard** | http://apisix.ipaas.local | admin / apisix-admin |
| **OpenBao UI** | http://openbao.ipaas.local | Token: root-token-local |
| **OpenMetadata** | http://openmetadata.ipaas.local | admin@openmetadata.org / Admin1234 |
| **Schema Registry** | http://schema-registry.ipaas.local | — |

### Ports directs (kubectl port-forward)

```bash
# Kafka bootstrap
kubectl port-forward svc/ipaas-kafka-kafka-bootstrap 9092:9092 -n ipaas-transport

# Schema Registry
kubectl port-forward svc/schema-registry 8081:8081 -n ipaas-monitoring

# MinIO API
kubectl port-forward svc/minio 9000:9000 -n ipaas-storage
```

---

## 🤖 Applications simulées

Quatre applications FastAPI simulent des systèmes d'entreprise réels :

| Application | Port | Endpoints principaux |
|-------------|------|---------------------|
| **app-erp** | 7001 | `POST /commandes`, `GET /produits`, `GET /health` |
| **app-finance** | 7002 | `POST /factures`, `GET /paiements`, `GET /health` |
| **app-iot** | 7003 | `POST /telemetrie`, `GET /capteurs`, `GET /health` |
| **app-partenaire** | 7004 | `POST /commandes-ext`, `GET /catalogue`, `GET /health` |

```bash
# Tester une application
curl http://localhost:7001/health
curl -X POST http://localhost:7001/commandes \
  -H "Content-Type: application/json" \
  -d '{"produit": "SKU-001", "quantite": 5}'
```

---

## 🧪 Lancer les tests

```bash
# Tests end-to-end complets
./scripts/test-e2e.sh

# Tests Playwright (UI)
cd tests/
npm install
npx playwright test

# Vérification du statut des services
./scripts/status.sh

# Test de connectivité Kafka
kubectl run kafka-test --rm -it --restart=Never \
  --image=confluentinc/cp-kafka:7.6.0 -n ipaas-transport \
  -- kafka-topics.sh --bootstrap-server ipaas-kafka-kafka-bootstrap:9092 --list
```

> 📄 Guide tests : [docs/testing/playwright.md](docs/testing/playwright.md)

---

## 📁 Structure du projet

```
ipaas-local/
├── README.md                          # Ce fichier
├── .gitignore                         # Fichiers ignorés par git
├── .github/
│   └── workflows/
│       └── validate.yml               # CI : validation des scripts et charts
├── docs/
│   ├── overview.md                    # Vue d'ensemble iPaaS
│   ├── architecture/
│   │   ├── global.md                  # Architecture globale + diagrammes Mermaid
│   │   ├── data-flow.md               # Flux de données end-to-end
│   │   └── security.md                # Modèle de sécurité
│   ├── components/
│   │   ├── kafka.md                   # Kafka KRaft + Strimzi
│   │   ├── schema-registry.md         # Confluent Schema Registry
│   │   ├── kafka-ui.md                # Interface de monitoring Kafka
│   │   ├── minio.md                   # Object Storage S3-compatible
│   │   ├── nifi.md                    # Apache NiFi — Data Routing
│   │   ├── flink.md                   # Apache Flink — Stream Processing
│   │   ├── apisix.md                  # APISIX API Gateway
│   │   ├── openbao.md                 # OpenBao Secrets Manager
│   │   └── openmetadata.md            # OpenMetadata Data Catalog
│   ├── deployment/
│   │   ├── local-dev.md               # Guide k3d WSL2 complet
│   │   ├── kubernetes.md              # Déploiement k8s existant
│   │   └── openshift.md               # Migration OpenShift
│   ├── testing/
│   │   ├── qa-results.md              # Résultats des tests QA
│   │   └── playwright.md              # Guide tests Playwright
│   └── troubleshooting.md             # Problèmes connus + fixes
├── helm/                              # Helm chart umbrella
│   ├── Chart.yaml
│   ├── values.yaml
│   └── templates/
├── terraform/                         # Modules Terraform
│   ├── main.tf
│   └── variables.tf
└── scripts/
    ├── install-windows.ps1            # Installation complète Windows
    ├── install-linux.sh               # Installation complète Linux/WSL2
    ├── deploy-k8s.sh                  # Déploiement k8s existant
    ├── install.sh                     # Déploiement des composants iPaaS
    ├── status.sh                      # Vérification du statut
    ├── test-e2e.sh                    # Tests end-to-end
    ├── start.sh                       # Démarrer le cluster
    ├── stop.sh                        # Arrêter le cluster
    └── reset.sh                       # Reset complet
```

---

## 📚 Documentation

| Document | Description |
|----------|-------------|
| [Vue d'ensemble iPaaS](docs/overview.md) | Qu'est-ce qu'un iPaaS, pourquoi cette stack, cas d'usage |
| [Architecture globale](docs/architecture/global.md) | Diagrammes Mermaid de l'architecture complète |
| [Flux de données](docs/architecture/data-flow.md) | Parcours des données de A à Z |
| [Sécurité](docs/architecture/security.md) | Modèle de sécurité Zero Trust |
| [Kafka](docs/components/kafka.md) | Configuration Kafka KRaft + Strimzi |
| [Schema Registry](docs/components/schema-registry.md) | Gestion des schémas Avro |
| [MinIO](docs/components/minio.md) | Object Storage S3-compatible |
| [NiFi](docs/components/nifi.md) | Orchestration des flux de données |
| [Flink](docs/components/flink.md) | Traitement en flux temps réel |
| [APISIX](docs/components/apisix.md) | API Gateway et rate limiting |
| [OpenBao](docs/components/openbao.md) | Gestion des secrets |
| [OpenMetadata](docs/components/openmetadata.md) | Gouvernance des données |
| [Guide local dev](docs/deployment/local-dev.md) | Setup k3d + WSL2 pas à pas |
| [Déploiement k8s](docs/deployment/kubernetes.md) | Déploiement sur cluster existant |
| [Migration OpenShift](docs/deployment/openshift.md) | Passage en production OCP |
| [Troubleshooting](docs/troubleshooting.md) | Problèmes connus et solutions |

---

## 🤝 Contribution

1. Forker le repo
2. Créer une branche : `git checkout -b feature/ma-feature`
3. Valider localement : `shellcheck scripts/*.sh && helm lint helm/`
4. Commiter : `git commit -m "feat: description de la feature"`
5. Pusher : `git push origin feature/ma-feature`
6. Ouvrir une Pull Request

### Convention de commits

```
feat:     Nouvelle fonctionnalité
fix:      Correction de bug
docs:     Documentation uniquement
chore:    Maintenance, dépendances
test:     Ajout ou modification de tests
refactor: Refactoring sans changement fonctionnel
```

---

## 📄 Licence

Ce projet est sous licence [Apache 2.0](LICENSE).

---

*Généré pour le projet iPaaS Local — k3d WSL2 Ubuntu 24.04*
*Stack: Kafka 4.1.0 KRaft · NiFi 1.23.2 · Flink 1.18 · APISIX 3.x · OpenBao 2.5 · OpenMetadata 1.12*