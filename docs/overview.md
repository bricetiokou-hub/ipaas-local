# Vue d'ensemble iPaaS — Integration Platform as a Service

## Qu'est-ce qu'un iPaaS ?

Un **iPaaS (Integration Platform as a Service)** est une plateforme qui fournit des capacités d'intégration entre applications, systèmes, services et sources de données disparates. Contrairement à une approche point-à-point qui crée un réseau de connexions spaghetti ingérable, un iPaaS centralise les intégrations autour d'un **bus d'événements**, d'une **couche d'orchestration** et d'une **API Gateway**.

Les fonctions clés d'un iPaaS sont :
- **Connectivité** : Connecteurs prêts à l'emploi pour les systèmes d'entreprise (ERP, CRM, bases de données, SaaS)
- **Transformation** : Conversion des formats de données (JSON↔XML↔Avro, mapping de champs)
- **Orchestration** : Workflows visuels pour chaîner les opérations
- **Gouvernance** : Traçabilité, audit, lignage des données
- **Sécurité** : Authentification, autorisation, chiffrement des données en transit

## Pourquoi cette stack ?

### Problème résolu

Les entreprises modernes jonglent avec des dizaines d'applications métier (ERP, CRM, Finance, IoT, partenaires) qui doivent échanger des données en temps réel ou en batch. Sans plateforme d'intégration, chaque connexion point-à-point devient un point de défaillance et une dette technique.

### Justification des choix technologiques

**Apache Kafka (KRaft 4.1.0)** a été retenu comme bus d'événements central pour sa fiabilité éprouvée à l'échelle (LinkedIn, Uber traitent des milliards d'événements/jour), son modèle de persistance durable et sa compatibilité avec l'écosystème streaming. Le mode KRaft (sans ZooKeeper) simplifie l'opérationnel en supprimant une dépendance critique.

**Strimzi** (opérateur Kubernetes pour Kafka) permet de déployer et opérer Kafka nativement sur Kubernetes avec des CRDs, du scaling automatique et une gestion simplifiée des certificats TLS.

**Apache NiFi 1.23.2** a été choisi pour l'orchestration visuelle des flux de données. Son interface drag-and-drop permet aux équipes non-développeurs de configurer des pipelines, avec une traçabilité native (provenance des données) et plus de 300 processeurs prêts à l'emploi.

**Apache Flink 1.18** couvre le traitement en flux temps réel — calculs de fenêtres temporelles, agrégations, enrichissement de données à la volée. Il complémente NiFi qui est orienté routage/transformation plutôt que calcul.

**APISIX 3.x** a été retenu comme API Gateway pour ses performances (basé sur NGINX + OpenResty), sa compatibilité avec les plugins Lua, le support natif de l'authentification (JWT, API Key, OAuth2) et la gestion des routes dynamiques via etcd.

**OpenBao 2.5** (fork open-source de HashiCorp Vault post-BSL) gère tous les secrets de la plateforme : credentials des bases de données, tokens d'API, certificats TLS. Il évite d'avoir des secrets en clair dans les manifests Kubernetes.

**OpenMetadata 1.12** centralise la gouvernance des données : catalogue des assets, lignage de bout en bout, classification de la sensibilité des données, qualité des données. Il se connecte nativement à Kafka, MinIO et les bases de données.

**MinIO** fournit un stockage objet S3-compatible pour persister les données brutes et traitées, les backups et les artefacts de pipeline.

## Cas d'usage typiques

### 1. Flux ERP ↔ Finance

```
app-erp (commandes) → APISIX (auth) → Kafka (exchange.erp.finance)
→ NiFi (transformation format) → app-finance (facturation)
→ MinIO (archivage) → OpenMetadata (lignage)
```

Scénario : Chaque nouvelle commande créée dans l'ERP déclenche automatiquement la création d'une facture dans le système Finance, avec transformation du format de données et archivage de la transaction pour audit.

### 2. Pipeline IoT Data

```
app-iot (télémétrie capteurs) → APISIX (rate limiting 10k req/s)
→ Kafka (iot.telemetrie.raw) → Flink (agrégation par fenêtre 5min)
→ Kafka (iot.telemetrie.aggregated) → MinIO (parquet)
→ OpenMetadata (qualité des données)
```

Scénario : Des milliers de capteurs envoient des métriques toutes les secondes. Flink agrège les données par fenêtre temporelle de 5 minutes, filtre les anomalies et stocke les résultats en format Parquet dans MinIO pour analyse ultérieure.

### 3. API Gateway Partenaires

```
app-partenaire (HTTP + API Key) → APISIX (vérification API Key via OpenBao)
→ Rate limiting (100 req/min par partenaire) → Kafka (exchange.partenaire.commandes)
→ NiFi (validation schéma + enrichissement) → app-erp (intégration)
```

Scénario : Des partenaires externes accèdent à l'API via des clés API stockées dans OpenBao. APISIX valide la clé, applique le rate limiting par partenaire et route la requête vers le Kafka approprié.

## Comparaison avec les alternatives du marché

| Critère | **Notre stack** | MuleSoft Anypoint | Azure Integration Services | Boomi |
|---------|----------------|-------------------|---------------------------|-------|
| **Coût** | Open source (0€) | 150k€+/an | Pay-as-you-go (~50k€/an) | 50k€+/an |
| **Self-hosted** | ✅ Oui | ✅ Partiel (Runtime) | ❌ Cloud uniquement | ❌ Cloud uniquement |
| **Contrôle données** | ✅ Total | ⚠️ Partiel | ❌ Azure | ❌ Boomi Cloud |
| **Performance** | ✅ Kafka scale-out | ⚠️ Limité par licence | ✅ Azure scale | ⚠️ Limité |
| **Courbe apprentissage** | ⚠️ Élevée | ⚠️ Élevée | 🟢 Moyenne | 🟢 Basse |
| **Lock-in** | ✅ Aucun | ❌ Fort (MuleSoft/SF) | ❌ Fort (Azure) | ❌ Fort (Boomi) |
| **Streaming temps réel** | ✅ Kafka + Flink | ⚠️ Limité | ✅ Event Hub | ❌ Batch-first |
| **OpenShift/OCP** | ✅ Natif | ✅ Oui | ❌ | ❌ |
| **Gouvernance données** | ✅ OpenMetadata | ⚠️ Basique | ⚠️ Purview | ⚠️ Basique |
| **Secrets management** | ✅ OpenBao | ❌ Externe requis | ✅ Key Vault | ❌ Externe requis |

**Conclusion** : La stack open source choisie offre un contrôle total des données, aucun lock-in vendor, des performances supérieures pour les workloads streaming, et un coût opérationnel réduit à l'infrastructure seule.

## Roadmap : Local Dev → OpenShift Production

```mermaid
gantt
    title Roadmap iPaaS — Local vers Production
    dateFormat  YYYY-MM
    section Phase 1 - Local
    Setup k3d WSL2           :done, p1a, 2024-01, 2024-02
    Déploiement stack base   :done, p1b, 2024-02, 2024-03
    Tests intégration E2E    :done, p1c, 2024-03, 2024-04
    section Phase 2 - Staging
    Adaptation Helm charts   :active, p2a, 2024-04, 2024-05
    Déploiement EKS/AKS      :p2b, 2024-05, 2024-06
    Tests de charge          :p2c, 2024-06, 2024-07
    section Phase 3 - Production
    Migration OpenShift OCP  :p3a, 2024-07, 2024-09
    SCC et RBAC OCP          :p3b, 2024-08, 2024-09
    GitOps ArgoCD            :p3c, 2024-09, 2024-10
    DR et backup             :p3d, 2024-10, 2024-11
```

### Phase 1 — Local Development (actuelle)
- ✅ Cluster k3d sur WSL2 Ubuntu 24.04
- ✅ Stack complète déployée via Helm
- ✅ Applications simulées (FastAPI)
- ✅ Tests end-to-end Playwright
- ✅ Documentation complète

### Phase 2 — Staging Kubernetes
- Adaptation des Helm values pour EKS/AKS/GKE
- StorageClass cloud (gp3 AWS, Premium SSD Azure)
- Ingress avec certificats TLS Let's Encrypt
- Tests de charge (10k events/sec)
- Monitoring Prometheus + Grafana

### Phase 3 — Production OpenShift
- SecurityContextConstraints (SCC) pour OCP
- RBAC granulaire par namespace
- GitOps avec ArgoCD
- Disaster Recovery multi-zone
- Intégration SSO (LDAP/OIDC)
- Alerting PagerDuty/OpsGenie

> 📄 Guide migration OpenShift : [docs/deployment/openshift.md](../deployment/openshift.md)
