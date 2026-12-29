# Installer Tarkin Linux

Cette clé est destinée à l’**ASUS Chromebook Tarkin, SKU 4101**. Le menu est en français avec un clavier AZERTY.

## Préparer et démarrer la clé

1. Sauvegarde le contenu de la clé. Prends une clé de **8 Go minimum** et une image `tarkin-installer.img` de 6 Gio obtenue d’une source de confiance ou téléchargée depuis [GitHub Releases](https://github.com/selimawn/tarkin-linux/releases). Le [guide de compilation](../docs/BUILD.md#github-actions) explique comment assembler les parties téléchargées. Compare son SHA-256 au manifeste fourni.
2. Écris l’image sur la clé entière avec un outil d’image disque. Cette opération efface la clé. Si macOS propose ensuite d’initialiser une partition, ferme la boîte de dialogue.
3. Le Chromebook doit déjà être en mode développeur, accepter les noyaux signés avec les clés de développement et autoriser le démarrage USB. Un changement de mode peut effacer les données locales de ChromeOS. [Documentation ChromiumOS](https://www.chromium.org/chromium-os/developer-library/guides/device/developer-mode/)
4. Branche la clé et le chargeur. À l’écran développeur, appuie sur **Ctrl+U**. Utilise les flèches et **Entrée** pour naviguer, **Échap** pour revenir. **Ctrl+T** ouvre le terminal de dépannage, dont tu peux sortir avec `exit`.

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
