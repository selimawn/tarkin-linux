# Tarkin Linux

Tarkin Linux apporte un noyau ARM64 et un installateur USB à l’**ASUS Chromebook Tarkin**, plateforme Skywalker, SKU 4101, MediaTek MT8189. La clé installe Ubuntu 24.04 GNOME, Debian 13 minimal ou NixOS 26.05. Elle peut aussi préparer un double démarrage avec ChromeOS officiel.

## Installer

**[Télécharger la dernière image USB](https://github.com/selimawn/tarkin-linux/releases/latest)**

1. Prends une clé USB de **8 Go minimum**. Dans la release, télécharge toutes les parties `tarkin-installer.img.xz.part-*` et le fichier `tarkin-installer.img.sha256`.
2. Reconstitue et vérifie l’image, puis écris-la sur la clé. Cette étape efface la clé. [Linux](installer/README.md#linux) · [macOS](installer/README.md#macos) · [Windows](installer/README.md#windows)
3. Branche la clé sur le Tarkin. En mode développeur avec le démarrage externe autorisé, appuie sur **Ctrl+U**. Dans le menu, choisis une distribution puis **Linux seul** ou **ChromeOS officiel + Linux**. Ces deux choix effacent le disque interne après confirmation. Si tu as déjà un dualboot Tarkin, **Démarrage et réparation** permet de remplacer Linux tout en gardant ChromeOS.

Le [guide de l’installateur](installer/README.md) détaille les prérequis, les confirmations et le premier démarrage.

## Documentation

| Sujet | Guide |
| --- | --- |
| Compiler l’image, lancer les tests ou publier un noyau | [Compilation et GitHub Actions](docs/BUILD.md) |
| Comprendre les correctifs GPU, audio, vidéo et affichage | [Support matériel](docs/HARDWARE.md) |
| Lire ou modifier les correctifs noyau | [Série de patches Tarkin](kernel/patches-6.6.147/) |

## Organisation

- [kernel/](kernel/) contient les patches, la configuration, le manifeste de la source ChromiumOS et l’initramfs.
- [build/](build/) contient le conteneur de compilation et les points d’entrée de construction.
- [installer/](installer/) contient l’interface, la logique disque, les profils de distribution et les tests.
- [firmware/](firmware/) contient les fichiers de pilotes chargés par Linux et leurs notices.
- [.github/workflows/](.github/workflows/) contient les tests automatiques et le build de publication ARM64.

Les anciennes recherches et les journaux sont conservés dans le [dépôt Forgejo d’archive](https://git.selimawn.me/selimawn/tarkin-linux). Le développement et les publications de cette version se font sur GitHub.
