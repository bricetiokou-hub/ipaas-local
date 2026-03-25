#Requires -Version 5.1
<#
.SYNOPSIS
    Installation complète de l'iPaaS Local sur Windows avec WSL2.
.DESCRIPTION
    Ce script installe et configure automatiquement l'environnement complet :
    WSL2, Ubuntu 24.04, Docker Desktop, kubectl, Helm, k3d et déploie
    la stack iPaaS complète (Kafka, NiFi, Flink, APISIX, MinIO, OpenBao, OpenMetadata).
.PARAMETER GitHubRepoUrl
    URL du repo GitHub à cloner. Optionnel si déjà dans le répertoire du projet.
.PARAMETER GitUserName
    Nom de l'utilisateur Git pour la configuration globale.
.PARAMETER GitUserEmail
    Email de l'utilisateur Git pour la configuration globale.
.PARAMETER SkipDockerDesktop
    Ne pas installer Docker Desktop (si Docker Engine est déjà présent dans WSL2).
.PARAMETER DryRun
    Affiche toutes les actions qui seraient effectuées sans les exécuter.
.EXAMPLE
    .\install-windows.ps1 -GitHubRepoUrl "https://github.com/your-org/ipaas-local" -GitUserName "John Doe" -GitUserEmail "john@example.com"
.EXAMPLE
    .\install-windows.ps1 -DryRun
.NOTES
    Prérequis : Windows 10 build 19041+ ou Windows 11
    Doit être exécuté en tant qu'Administrateur.
    Version : 1.0.0
    Auteur  : iPaaS Team
#>

[CmdletBinding()]
param(
    [string]$GitHubRepoUrl = "",
    [string]$GitUserName = "",
    [string]$GitUserEmail = "",
    [switch]$SkipDockerDesktop,
    [switch]$DryRun
)

# ============================================================
# CONFIGURATION GLOBALE
# ============================================================
$Script:Version    = "1.0.0"
$Script:ClusterName = "ipaas-local"
$Script:WslDistro  = "Ubuntu-24.04"
$Script:WslConfig  = "$env:USERPROFILE\.wslconfig"
$Script:LogFile    = "$env:TEMP\ipaas-install-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
$Script:Errors     = @()

# Couleurs pour les messages
$Colors = @{
    OK      = "Green"
    ERROR   = "Red"
    WARNING = "Yellow"
    INFO    = "Cyan"
    STEP    = "Magenta"
}

# ============================================================
# FONCTIONS UTILITAIRES
# ============================================================

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    Add-Content -Path $Script:LogFile -Value $logEntry -ErrorAction SilentlyContinue
    
    switch ($Level) {
        "OK"      { Write-Host "  ✅ $Message" -ForegroundColor $Colors.OK }
        "ERROR"   { Write-Host "  ❌ $Message" -ForegroundColor $Colors.ERROR }
        "WARNING" { Write-Host "  ⚠️  $Message" -ForegroundColor $Colors.WARNING }
        "STEP"    { Write-Host "`n🔷 $Message" -ForegroundColor $Colors.STEP }
        default   { Write-Host "  ℹ️  $Message" -ForegroundColor $Colors.INFO }
    }
}

function Test-Administrator {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-CommandSafe {
    param([string]$Command, [string]$Description, [switch]$Critical)
    
    Write-Log "Exécution: $Description" "INFO"
    
    if ($DryRun) {
        Write-Log "[DRY RUN] $Command" "WARNING"
        return $true
    }
    
    try {
        $result = Invoke-Expression $Command 2>&1
        if ($LASTEXITCODE -ne $null -and $LASTEXITCODE -ne 0) {
            Write-Log "Erreur (code $LASTEXITCODE): $result" "ERROR"
            if ($Critical) { throw "Commande critique échouée: $Description" }
            return $false
        }
        return $true
    }
    catch {
        Write-Log "Exception: $_" "ERROR"
        $Script:Errors += "ERREUR: $Description - $_"
        if ($Critical) { throw }
        return $false
    }
}

function Get-WslCommand {
    param([string]$Command)
    return "wsl -d $Script:WslDistro -- bash -c '$Command'"
}

# ============================================================
# ÉTAPE 1 — VÉRIFICATION DES PRÉREQUIS
# ============================================================

function Test-Prerequisites {
    Write-Log "Vérification des prérequis système..." "STEP"
    $allOk = $true
    
    # Vérifier les droits Admin
    if (-not (Test-Administrator)) {
        Write-Log "Ce script doit être exécuté en tant qu'Administrateur!" "ERROR"
        Write-Log "Clic droit sur PowerShell → Exécuter en tant qu'administrateur" "INFO"
        exit 1
    }
    Write-Log "Droits Administrateur" "OK"
    
    # Vérifier la version Windows
    $build = [System.Environment]::OSVersion.Version.Build
    if ($build -lt 19041) {
        Write-Log "Windows build $build détecté. Minimum requis: 19041 (Windows 10 20H1)" "ERROR"
        $allOk = $false
    } else {
        Write-Log "Windows build $build (>= 19041)" "OK"
    }
    
    # Vérifier la RAM
    $ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    if ($ramGB -lt 12) {
        Write-Log "RAM: ${ramGB}GB — Minimum requis: 12GB" "ERROR"
        $allOk = $false
    } elseif ($ramGB -lt 16) {
        Write-Log "RAM: ${ramGB}GB (minimum atteint, 16GB recommandé)" "WARNING"
    } else {
        Write-Log "RAM: ${ramGB}GB" "OK"
    }
    
    # Vérifier le CPU
    $cpuCores = (Get-CimInstance Win32_Processor).NumberOfLogicalProcessors
    if ($cpuCores -lt 4) {
        Write-Log "CPU: $cpuCores cœurs — Minimum requis: 4" "ERROR"
        $allOk = $false
    } else {
        Write-Log "CPU: $cpuCores cœurs logiques" "OK"
    }
    
    # Vérifier l'espace disque (sur C:\)
    $diskFreeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
    if ($diskFreeGB -lt 50) {
        Write-Log "Disque libre: ${diskFreeGB}GB — Minimum requis: 50GB" "ERROR"
        $allOk = $false
    } else {
        Write-Log "Disque libre: ${diskFreeGB}GB" "OK"
    }
    
    # Vérifier la virtualisation
    $vmxFeature = (Get-CimInstance Win32_Processor).VirtualizationFirmwareEnabled
    if (-not $vmxFeature) {
        Write-Log "Virtualisation matérielle non activée dans le BIOS" "WARNING"
        Write-Log "Activer Intel VT-x / AMD-V dans le BIOS" "INFO"
    } else {
        Write-Log "Virtualisation matérielle activée" "OK"
    }
    
    if (-not $allOk) {
        Write-Log "Prérequis non satisfaits. Corriger les erreurs avant de continuer." "ERROR"
        if (-not $DryRun) { exit 1 }
    }
    
    Write-Log "Prérequis validés" "OK"
}

# ============================================================
# ÉTAPE 2 — ACTIVATION WSL2
# ============================================================

function Install-WSL2 {
    Write-Log "Installation/vérification de WSL2..." "STEP"
    
    # Vérifier si WSL2 est déjà actif
    $wslVersion = & wsl --version 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Log "WSL2 déjà installé" "OK"
        return
    }
    
    if ($DryRun) {
        Write-Log "[DRY RUN] Activation WSL + VirtualMachinePlatform via dism.exe" "WARNING"
        return
    }
    
    Write-Log "Activation de WSL..." "INFO"
    dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart | Out-Null
    
    Write-Log "Activation de VirtualMachinePlatform..." "INFO"
    dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart | Out-Null
    
    Write-Log "Mise à jour du kernel WSL2..." "INFO"
    wsl --update | Out-Null
    
    Write-Log "Définition de WSL2 comme version par défaut..." "INFO"
    wsl --set-default-version 2 | Out-Null
    
    Write-Log "WSL2 activé. Un redémarrage peut être nécessaire." "OK"
}

# ============================================================
# ÉTAPE 3 — INSTALLATION UBUNTU 24.04
# ============================================================

function Install-Ubuntu {
    Write-Log "Installation/vérification d'Ubuntu 24.04..." "STEP"
    
    # Vérifier si Ubuntu-24.04 est déjà installé
    $distros = & wsl --list --quiet 2>&1
    if ($distros -match "Ubuntu-24.04") {
        Write-Log "Ubuntu-24.04 déjà installée" "OK"
        return
    }
    
    Write-Log "Installation d'Ubuntu 24.04 via winget..." "INFO"
    
    if ($DryRun) {
        Write-Log "[DRY RUN] winget install Canonical.Ubuntu.2404" "WARNING"
        return
    }
    
    # Essayer winget d'abord
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        winget install --id Canonical.Ubuntu.2404 --silent --accept-package-agreements --accept-source-agreements
    } else {
        # Fallback : wsl --install
        Write-Log "winget non disponible, utilisation de wsl --install..." "WARNING"
        wsl --install -d Ubuntu-24.04 --no-launch
    }
    
    Write-Log "Ubuntu 24.04 installée" "OK"
    Write-Log "IMPORTANT: Lancez Ubuntu-24.04 manuellement pour créer l'utilisateur, puis relancez ce script." "WARNING"
}

# ============================================================
# ÉTAPE 4 — CONFIGURATION .WSLCONFIG
# ============================================================

function Configure-WSLConfig {
    Write-Log "Configuration de .wslconfig (RAM, CPU, Swap)..." "STEP"
    
    $wslConfigContent = @"
# iPaaS Local — Configuration WSL2
# Généré automatiquement par install-windows.ps1
[wsl2]
memory=12GB
processors=4
swap=4GB
localhostForwarding=true
nestedVirtualization=true

[experimental]
autoMemoryReclaim=gradual
"@
    
    if (Test-Path $Script:WslConfig) {
        Write-Log ".wslconfig existant trouvé : $Script:WslConfig" "INFO"
        $backup = "$Script:WslConfig.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item $Script:WslConfig $backup
        Write-Log "Backup créé : $backup" "INFO"
    }
    
    if ($DryRun) {
        Write-Log "[DRY RUN] Écriture de .wslconfig avec 12GB RAM, 4 CPU, 4GB swap" "WARNING"
        return
    }
    
    Set-Content -Path $Script:WslConfig -Value $wslConfigContent -Encoding UTF8
    Write-Log ".wslconfig configuré (12GB RAM, 4 CPU, 4GB swap)" "OK"
    
    # Redémarrer WSL pour appliquer
    Write-Log "Application de la configuration WSL..." "INFO"
    & wsl --shutdown
    Start-Sleep -Seconds 3
    Write-Log "WSL redémarré avec la nouvelle configuration" "OK"
}

# ============================================================
# ÉTAPE 5 — INSTALLATION SCOOP + OUTILS WINDOWS
# ============================================================

function Install-ScoopTools {
    Write-Log "Installation de Scoop et outils CLI Windows..." "STEP"
    
    # Vérifier si Scoop est installé
    $scoop = Get-Command scoop -ErrorAction SilentlyContinue
    if (-not $scoop) {
        Write-Log "Installation de Scoop..." "INFO"
        if (-not $DryRun) {
            Set-ExecutionPolicy RemoteSigned -Scope CurrentUser -Force
            Invoke-RestMethod -Uri https://get.scoop.sh | Invoke-Expression
        } else {
            Write-Log "[DRY RUN] Scoop serait installé" "WARNING"
        }
    } else {
        Write-Log "Scoop déjà installé" "OK"
    }
    
    # Liste des outils à installer via Scoop
    $scoopTools = @("git", "kubectl", "helm", "k3d", "terraform", "kind")
    
    foreach ($tool in $scoopTools) {
        $toolCmd = Get-Command $tool -ErrorAction SilentlyContinue
        if ($toolCmd) {
            Write-Log "$tool déjà installé ($($toolCmd.Source))" "OK"
        } else {
            Write-Log "Installation de $tool via Scoop..." "INFO"
            if (-not $DryRun) {
                scoop install $tool
            } else {
                Write-Log "[DRY RUN] scoop install $tool" "WARNING"
            }
        }
    }
}

# ============================================================
# ÉTAPE 6 — INSTALLATION DOCKER DESKTOP
# ============================================================

function Install-DockerDesktop {
    Write-Log "Installation/vérification de Docker Desktop..." "STEP"
    
    if ($SkipDockerDesktop) {
        Write-Log "Installation Docker Desktop ignorée (-SkipDockerDesktop)" "WARNING"
        return
    }
    
    # Vérifier si Docker est déjà disponible
    $docker = Get-Command docker -ErrorAction SilentlyContinue
    if ($docker) {
        $dockerVersion = & docker --version 2>&1
        Write-Log "Docker déjà installé: $dockerVersion" "OK"
        return
    }
    
    Write-Log "Installation de Docker Desktop via winget..." "INFO"
    
    if ($DryRun) {
        Write-Log "[DRY RUN] winget install Docker.DockerDesktop" "WARNING"
        return
    }
    
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        winget install --id Docker.DockerDesktop --silent --accept-package-agreements --accept-source-agreements
        Write-Log "Docker Desktop installé. Redémarrage requis avant de continuer." "WARNING"
        Write-Log "Après redémarrage, relancez ce script avec les mêmes paramètres." "INFO"
    } else {
        Write-Log "winget non disponible. Téléchargez Docker Desktop manuellement: https://www.docker.com/products/docker-desktop" "ERROR"
    }
}

# ============================================================
# ÉTAPE 7 — INSTALLATION DES OUTILS LINUX DANS WSL2
# ============================================================

function Install-LinuxTools {
    Write-Log "Installation des outils dans WSL2 Ubuntu 24.04..." "STEP"
    
    $linuxInstallScript = @'
#!/bin/bash
set -e

echo ">>> Mise à jour APT..."
sudo apt-get update -qq

echo ">>> Installation des dépendances de base..."
sudo apt-get install -y -qq \
    curl wget git ca-certificates gnupg lsb-release \
    apt-transport-https software-properties-common \
    python3 python3-pip python3-venv \
    jq unzip

echo ">>> Installation Docker Engine..."
if ! command -v docker &>/dev/null; then
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
        sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
        https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
        sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
    sudo apt-get update -qq
    sudo apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin
    sudo usermod -aG docker "$USER"
    echo "Docker installé"
else
    echo "Docker déjà installé: $(docker --version)"
fi

echo ">>> Installation kubectl..."
if ! command -v kubectl &>/dev/null; then
    KUBECTL_VERSION=$(curl -Ls https://dl.k8s.io/release/stable.txt)
    curl -LO "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
    chmod +x kubectl && sudo mv kubectl /usr/local/bin/
    echo "kubectl ${KUBECTL_VERSION} installé"
else
    echo "kubectl déjà installé: $(kubectl version --client --short 2>/dev/null)"
fi

echo ">>> Installation Helm..."
if ! command -v helm &>/dev/null; then
    curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
    echo "Helm installé: $(helm version --short)"
else
    echo "Helm déjà installé: $(helm version --short)"
fi

echo ">>> Installation k3d..."
if ! command -v k3d &>/dev/null; then
    curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
    echo "k3d installé: $(k3d version)"
else
    echo "k3d déjà installé: $(k3d version)"
fi

echo ">>> Installation Terraform..."
if ! command -v terraform &>/dev/null; then
    wget -q -O /tmp/terraform.zip \
        "https://releases.hashicorp.com/terraform/1.7.0/terraform_1.7.0_linux_amd64.zip"
    unzip -q /tmp/terraform.zip -d /tmp/terraform_bin
    sudo mv /tmp/terraform_bin/terraform /usr/local/bin/
    rm -rf /tmp/terraform.zip /tmp/terraform_bin
    echo "Terraform installé: $(terraform version -json | python3 -c 'import sys,json;print(json.load(sys.stdin)["terraform_version"])')"
else
    echo "Terraform déjà installé"
fi

echo ">>> Installation MinIO Client (mc)..."
if ! command -v mc &>/dev/null; then
    curl -LO https://dl.min.io/client/mc/release/linux-amd64/mc
    chmod +x mc && sudo mv mc /usr/local/bin/
    echo "mc installé: $(mc --version)"
else
    echo "mc déjà installé"
fi

echo ">>> Installation Node.js 20 LTS..."
if ! command -v node &>/dev/null; then
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y -qq nodejs
    echo "Node.js installé: $(node --version)"
else
    echo "Node.js déjà installé: $(node --version)"
fi

echo ">>> Installation FastAPI et dépendances Python..."
pip3 install --break-system-packages \
    fastapi uvicorn[standard] faker requests httpx 2>/dev/null || \
pip3 install fastapi uvicorn faker requests httpx

echo ""
echo "✅ Tous les outils Linux installés avec succès!"
docker --version
kubectl version --client
helm version --short
k3d version
'@
    
    if ($DryRun) {
        Write-Log "[DRY RUN] Installation des outils Linux dans WSL2" "WARNING"
        return
    }
    
    # Écrire le script dans un fichier temporaire WSL
    $tmpScript = "/tmp/ipaas-install-tools.sh"
    $linuxInstallScript | wsl -d $Script:WslDistro -- bash -c "cat > $tmpScript && chmod +x $tmpScript"
    
    # Exécuter le script dans WSL2
    Write-Log "Exécution du script d'installation dans WSL2..." "INFO"
    wsl -d $Script:WslDistro -- bash -c $tmpScript
    
    if ($LASTEXITCODE -eq 0) {
        Write-Log "Outils Linux installés avec succès" "OK"
    } else {
        Write-Log "Erreur lors de l'installation des outils Linux" "ERROR"
        $Script:Errors += "Erreur installation outils Linux"
    }
}

# ============================================================
# ÉTAPE 8 — CONFIGURATION GIT
# ============================================================

function Configure-Git {
    Write-Log "Configuration de Git..." "STEP"
    
    # Demander les infos Git si non fournies
    if ([string]::IsNullOrEmpty($GitUserName) -and -not $DryRun) {
        $GitUserName = Read-Host "Entrez votre nom Git (ex: John Doe)"
    }
    if ([string]::IsNullOrEmpty($GitUserEmail) -and -not $DryRun) {
        $GitUserEmail = Read-Host "Entrez votre email Git (ex: john@example.com)"
    }
    
    if ([string]::IsNullOrEmpty($GitUserName) -or [string]::IsNullOrEmpty($GitUserEmail)) {
        Write-Log "Nom ou email Git manquant, configuration Git ignorée" "WARNING"
        return
    }
    
    # Configurer Git dans WSL2
    $gitCmd = @"
git config --global user.name '$GitUserName'
git config --global user.email '$GitUserEmail'
git config --global init.defaultBranch main
git config --global core.autocrlf input
git config --global pull.rebase false
echo "Git configuré: $(git config --global user.name) <$(git config --global user.email)>"
"@
    
    if ($DryRun) {
        Write-Log "[DRY RUN] Configuration Git: $GitUserName <$GitUserEmail>" "WARNING"
        return
    }
    
    wsl -d $Script:WslDistro -- bash -c $gitCmd
    Write-Log "Git configuré: $GitUserName <$GitUserEmail>" "OK"
}

# ============================================================
# ÉTAPE 9 — CLONER LE PROJET
# ============================================================

function Clone-Project {
    Write-Log "Clonage du projet iPaaS..." "STEP"
    
    if ([string]::IsNullOrEmpty($GitHubRepoUrl)) {
        Write-Log "Aucune URL de repo fournie (-GitHubRepoUrl). Clonage ignoré." "WARNING"
        Write-Log "Assurez-vous que le projet est déjà présent dans WSL2." "INFO"
        return
    }
    
    $cloneCmd = @"
REPO_DIR=~/ipaas-local
if [ -d "\$REPO_DIR/.git" ]; then
    echo "Repo déjà cloné dans \$REPO_DIR, mise à jour..."
    cd "\$REPO_DIR" && git pull
else
    echo "Clonage de $GitHubRepoUrl..."
    git clone $GitHubRepoUrl "\$REPO_DIR"
fi
echo "Projet disponible dans: \$(realpath \$REPO_DIR)"
"@
    
    if ($DryRun) {
        Write-Log "[DRY RUN] git clone $GitHubRepoUrl ~/ipaas-local" "WARNING"
        return
    }
    
    wsl -d $Script:WslDistro -- bash -c $cloneCmd
    
    if ($LASTEXITCODE -eq 0) {
        Write-Log "Projet cloné avec succès" "OK"
    } else {
        Write-Log "Erreur lors du clonage" "ERROR"
    }
}

# ============================================================
# ÉTAPE 10 — DÉPLOIEMENT DE LA STACK
# ============================================================

function Deploy-Stack {
    Write-Log "Déploiement de la stack iPaaS sur k3d..." "STEP"
    
    $deployScript = @'
#!/bin/bash
set -e

REPO_DIR="${HOME}/ipaas-local"
CLUSTER_NAME="ipaas-local"

# Démarrer Docker si nécessaire
if ! docker info &>/dev/null; then
    echo "Démarrage de Docker..."
    sudo systemctl start docker 2>/dev/null || sudo service docker start
    sleep 5
fi

# Créer le cluster k3d si absent
if ! k3d cluster list | grep -q "$CLUSTER_NAME"; then
    echo "Création du cluster k3d $CLUSTER_NAME..."
    k3d cluster create "$CLUSTER_NAME" \
        --servers 1 \
        --agents 2 \
        --port "80:80@loadbalancer" \
        --port "443:443@loadbalancer" \
        --k3s-arg "--disable=traefik@server:0" \
        --image rancher/k3s:v1.28.6-k3s2 \
        --wait
    k3d kubeconfig merge "$CLUSTER_NAME" --kubeconfig-switch-context
    echo "Cluster créé avec succès"
else
    echo "Cluster $CLUSTER_NAME déjà existant"
    kubectl config use-context "k3d-$CLUSTER_NAME"
fi

# Vérifier les nœuds
echo "Nœuds du cluster:"
kubectl get nodes

# Déployer via le script install.sh si disponible
if [ -f "$REPO_DIR/scripts/install.sh" ]; then
    cd "$REPO_DIR"
    chmod +x scripts/install.sh
    echo "Lancement de scripts/install.sh..."
    ./scripts/install.sh
else
    echo "scripts/install.sh non trouvé dans $REPO_DIR"
    echo "Créez les namespaces manuellement et exécutez les charts Helm"
    
    # Créer les namespaces de base
    for ns in ipaas-transport ipaas-monitoring ipaas-storage ipaas-processing \
               ipaas-orchestration ipaas-gateway ipaas-security ipaas-governance; do
        kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
    done
fi
'@
    
    if ($DryRun) {
        Write-Log "[DRY RUN] Déploiement k3d + stack iPaaS dans WSL2" "WARNING"
        return
    }
    
    wsl -d $Script:WslDistro -- bash -c $deployScript
    
    if ($LASTEXITCODE -eq 0) {
        Write-Log "Stack iPaaS déployée avec succès" "OK"
    } else {
        Write-Log "Erreur lors du déploiement" "ERROR"
        $Script:Errors += "Erreur déploiement stack iPaaS"
    }
}

# ============================================================
# ÉTAPE 11 — RÉSUMÉ FINAL
# ============================================================

function Show-Summary {
    Write-Log "Résumé de l'installation" "STEP"
    
    Write-Host ""
    Write-Host "╔══════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "║           iPaaS Local — Installation terminée           ║" -ForegroundColor Cyan
    Write-Host "╚══════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
    Write-Host ""
    
    if ($Script:Errors.Count -gt 0) {
        Write-Host "⚠️  Erreurs rencontrées :" -ForegroundColor Yellow
        foreach ($err in $Script:Errors) {
            Write-Host "   • $err" -ForegroundColor Red
        }
        Write-Host ""
    }
    
    Write-Host "📊 Services disponibles (après déploiement complet) :" -ForegroundColor Green
    Write-Host "   • Kafka UI        : http://kafka-ui.ipaas.local" -ForegroundColor White
    Write-Host "   • MinIO Console   : http://minio.ipaas.local       (minioadmin / MinIO@dmin123)" -ForegroundColor White
    Write-Host "   • NiFi UI         : http://nifi.ipaas.local/nifi   (admin / NiFiAdmin123)" -ForegroundColor White
    Write-Host "   • Flink Dashboard : http://flink.ipaas.local" -ForegroundColor White
    Write-Host "   • APISIX          : http://apisix.ipaas.local" -ForegroundColor White
    Write-Host "   • OpenBao UI      : http://openbao.ipaas.local      (Token: root-token-local)" -ForegroundColor White
    Write-Host "   • OpenMetadata    : http://openmetadata.ipaas.local (admin@openmetadata.org / Admin1234)" -ForegroundColor White
    Write-Host ""
    Write-Host "🚀 Commandes utiles (depuis WSL2 Ubuntu 24.04) :" -ForegroundColor Green
    Write-Host "   • Statut    : ./scripts/status.sh" -ForegroundColor White
    Write-Host "   • Démarrer  : ./scripts/start.sh" -ForegroundColor White
    Write-Host "   • Arrêter   : ./scripts/stop.sh" -ForegroundColor White
    Write-Host "   • Tests E2E : ./scripts/test-e2e.sh" -ForegroundColor White
    Write-Host "   • Reset     : ./scripts/reset.sh" -ForegroundColor White
    Write-Host ""
    Write-Host "📝 Log d'installation : $Script:LogFile" -ForegroundColor Gray
    
    if ($DryRun) {
        Write-Host ""
        Write-Host "🔍 Mode DRY RUN — Aucune modification effectuée" -ForegroundColor Yellow
    }
}

# ============================================================
# POINT D'ENTRÉE PRINCIPAL
# ============================================================

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════╗" -ForegroundColor Magenta
Write-Host "║    iPaaS Local — Script d'installation Windows v$Script:Version    ║" -ForegroundColor Magenta
Write-Host "╚══════════════════════════════════════════════════════════╝" -ForegroundColor Magenta
Write-Host ""

if ($DryRun) {
    Write-Host "⚠️  MODE DRY RUN — Simulation uniquement, aucune modification" -ForegroundColor Yellow
    Write-Host ""
}

Write-Log "Démarrage de l'installation iPaaS Local" "INFO"
Write-Log "Log: $Script:LogFile" "INFO"

try {
    Test-Prerequisites
    Install-WSL2
    Install-Ubuntu
    Configure-WSLConfig
    Install-ScoopTools
    
    if (-not $SkipDockerDesktop) {
        Install-DockerDesktop
    }
    
    Install-LinuxTools
    Configure-Git
    Clone-Project
    Deploy-Stack
    Show-Summary
    
    Write-Host ""
    Write-Host "✅ Installation terminée avec succès!" -ForegroundColor Green
    exit 0
}
catch {
    Write-Log "Erreur fatale: $_" "ERROR"
    Write-Host ""
    Write-Host "❌ Installation échouée. Consultez le log: $Script:LogFile" -ForegroundColor Red
    exit 1
}