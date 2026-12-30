# Installer Tarkin Linux

Cette clé est destinée à l’**ASUS Chromebook Tarkin, SKU 4101**. Le menu est en français avec un clavier AZERTY.

## Préparer la clé USB (script automatique)

Prévois une clé USB de **8 Go minimum** et au moins **10 Go libres** dans le dossier temporaire de l’ordinateur qui prépare la clé.

Le script liste toutes les publications GitHub (en recommandant la dernière version stable), télécharge et assemble les parties `part-*`, vérifie l’empreinte SHA-256, demande la clé cible avec **3 avertissements** (effacement, vérification du disque, confirmation `EFFACER <disque>`), écrit l’image, relit la clé pour vérifier son empreinte, puis la démonte/éjecte.

### Script Linux et macOS

Nécessite `curl` et Python 3 (avec `lzma` et `ssl`, installable via `brew install python` sur macOS ou `sudo apt install python3` sur Debian/Ubuntu).

```sh
curl -fsSL https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/install.sh | sudo bash
```

Si `/tmp` manque d’espace (ex. RAM disk sur Linux), passe un autre dossier :

```sh
curl -fsSL https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/install.sh | sudo bash -s -- --tmp-dir /chemin/avec/espace
```

### Script Windows

Ouvre **PowerShell en tant qu’administrateur** et exécute :

```powershell
irm https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/install.ps1 | iex
```

Si Python 3 est absent, le script propose de l’installer via `winget`. Pour passer un tag ou un dossier temporaire précis, télécharge [install.ps1](install.ps1) et lance-le avec `-Tag tarkin-v0.1.0` ou `-TmpDir D:\temp`.

## Alternative manuelle : télécharger l’image

Ouvre la [dernière publication GitHub](https://github.com/selimawn/tarkin-linux/releases/latest). Télécharge **toutes** les parties `tarkin-installer.img.xz.part-*` de cette publication et `tarkin-installer.img.sha256` dans le même dossier. Prévois une clé USB de **8 Go minimum** et au moins **12 Gio libres** sur l’ordinateur qui prépare la clé. La taille de l’image brute est de 6 Gio.

### Linux

Dans le dossier des téléchargements, reconstitue et vérifie l’image. Installe l’utilitaire `xz` via ta distribution s’il est absent.

```sh
cat tarkin-installer.img.xz.part-* | xz -dc > tarkin-installer.img
sha256sum -c tarkin-installer.img.sha256
```

Le résultat attendu est `tarkin-installer.img: OK`. Passe ensuite à [Écrire la clé](#écrire-la-clé).

### macOS

Dans le dossier des téléchargements, utilise ces commandes. Si `xz` est absent et que tu utilises Homebrew, installe-le avec `brew install xz`.

```sh
cat tarkin-installer.img.xz.part-* | xz -dc > tarkin-installer.img
shasum -a 256 -c tarkin-installer.img.sha256
```

Le résultat attendu est `tarkin-installer.img: OK`. Passe ensuite à [Écrire la clé](#écrire-la-clé). Si macOS affiche une boîte de dialogue quand l’écriture est terminée, choisis **Ignorer**.

### Windows

Ouvre PowerShell dans le dossier des téléchargements et assemble les parties dans l’ordre.

```powershell
$parts = Get-ChildItem -File -Filter 'tarkin-installer.img.xz.part-*' | Sort-Object Name
if (-not $parts) { throw 'Aucune partie trouvée dans le dossier courant.' }
$output = [System.IO.File]::Open(
    (Join-Path (Get-Location) 'tarkin-installer.img.xz'),
    [System.IO.FileMode]::CreateNew
)
try {
    foreach ($part in $parts) {
        $inputStream = $part.OpenRead()
        try { $inputStream.CopyTo($output) }
        finally { $inputStream.Dispose() }
    }
} finally {
    $output.Dispose()
}
```

Ouvre `tarkin-installer.img.xz` dans [7-Zip](https://www.7-zip.org/) et extrais `tarkin-installer.img` dans ce même dossier. Vérifie son empreinte dans PowerShell.

```powershell
$expected = (Get-Content tarkin-installer.img.sha256 -TotalCount 1).Split(' ')[0]
$actual = (Get-FileHash tarkin-installer.img -Algorithm SHA256).Hash
if ($actual -ne $expected) { throw 'Empreinte incorrecte. Vérifie les téléchargements.' }
```

Si le contrôle réussit, passe à [Écrire la clé](#écrire-la-clé).

### Écrire la clé

**L’écriture efface tout le contenu de la clé USB sélectionnée.** Sauvegarde-la et vérifie sa capacité et son nom avant de confirmer.

1. Lance [balenaEtcher](https://etcher.balena.io/) sous Linux, macOS ou Windows.
2. Choisis **Flash from file** et ouvre `tarkin-installer.img`.
3. Dans **Select target**, sélectionne la clé USB, puis clique sur **Flash**. Attends la fin de la vérification et éjecte la clé.

### Démarrer le Chromebook

Le Tarkin doit déjà être en mode développeur, accepter les noyaux signés avec les clés de développement et autoriser le démarrage USB. Un changement de mode peut effacer les données locales de ChromeOS. [Documentation ChromiumOS](https://www.chromium.org/chromium-os/developer-library/guides/device/developer-mode/)

Branche la clé et le chargeur. À l’écran développeur, appuie sur **Ctrl+U**. Utilise les flèches et **Entrée** pour naviguer, **Échap** pour revenir. **Ctrl+T** ouvre le terminal de dépannage, dont tu peux sortir avec `exit`.

## Choisir une installation

| Distribution | Usage |
| --- | --- |
| Ubuntu 24.04 LTS GNOME | Bureau, navigation et multimédia |
| Debian 13 minimal | Serveur et hébergement |
| NixOS 26.05 minimal | Configuration déclarative et environnements reproductibles |

Les trois systèmes sont disponibles hors ligne. **Configurer le Wi-Fi** est facultatif. La clé te demande si tu veux copier ses profils vers le système installé.

| Choix | Effet | Confirmation |
| --- | --- | --- |
| Linux seul | Efface tout le disque interne | `EFFACER` |
| ChromeOS officiel + Linux | Efface tout le disque interne et réserve 32 ou 64 Gio à ChromeOS, récupération comprise | `REINSTALLER` |
| Réinstaller Linux, dans Démarrage et réparation | Efface uniquement Linux sur un double démarrage créé par Tarkin | `REMPLACER` |

Sauvegarde tes fichiers avant de confirmer. L’installateur ne réduit jamais une partition `STATE` existante. Les comptes et fichiers de la partie effacée seront perdus. Le compte Linux est **`tarkin`**, avec le mot de passe que tu choisis pendant l’installation.

## Démarrage et réparation

Après une installation des deux systèmes, éteins, retire la clé et appuie sur **Ctrl+D** à l’écran développeur pour lancer ChromeOS et terminer sa configuration.

Pour essayer Linux, démarre à nouveau la clé avec **Ctrl+U**, puis choisis **Démarrage et réparation → Priorité de démarrage → Essayer Linux une fois**. Éteins, retire la clé et démarre avec **Ctrl+D**. Le même menu permet de choisir Linux ou ChromeOS par défaut. Une mise à jour ChromeOS peut reprendre la priorité.

Depuis Linux, `sudo tarkin-boot status` affiche les priorités. Les commandes `sudo tarkin-boot linux` et `sudo tarkin-boot chromeos` sélectionnent le système par défaut.

**Réinstaller Linux** remplace le noyau, la partition de données partagée et la racine Linux. ChromeOS et ses données restent en place. Prépare une clé de récupération Google distincte pour les problèmes liés à ChromeOS. Une récupération Google complète peut effacer aussi Linux.

## Publications GitHub

La clé consulte [selimawn/tarkin-linux](https://github.com/selimawn/tarkin-linux) par défaut. Après avoir choisi une distribution, **Vérifier sur GitHub** cherche une publication compatible plus récente. Si elle en trouve une, elle propose le noyau eMMC et l’image de la distribution de cette même release. Une nouvelle configuration de distribution arrive avec son profil compilé. Aucun fichier de configuration téléchargé n’est exécuté à part.

La clé télécharge et vérifie les fichiers avant de modifier l’eMMC. Le téléchargement demande de l’espace libre sur la clé. En cas d’indisponibilité, tu peux installer les images embarquées. **Publications GitHub** permet aussi de récupérer les archives de noyau ou de configuration séparément. Pour mettre à jour le noyau qui démarre la clé elle-même, écris une nouvelle image USB.

La reconstruction de ChromeOS est expérimentale. Le chargeur d’origine choisit les noyaux selon la GPT. Les opérations de la clé portent sur le stockage et les priorités de démarrage. Elles laissent le firmware, le VPD et le TPM en place.
