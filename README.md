Gatekeeping is bad et ca fait 2 mois ca dort sur mon pc soo...
# Tarkin Linux

Tarkin Linux apporte un noyau ARM64 et un installateur USB à l’**ASUS Chromebook Tarkin**, plateforme Skywalker, SKU 4101, MediaTek MT8189. La clé installe Ubuntu 24.04 GNOME, Debian 13 minimal ou NixOS 26.05. Elle peut aussi préparer un double démarrage avec ChromeOS officiel.

## Installer

**[Télécharger la dernière image USB](https://github.com/selimawn/tarkin-linux/releases/latest)**

Prévois une clé USB de **8 Go minimum**. Le script ci-dessous liste toutes les publications (en recommandant la dernière version stable), télécharge et assemble les parties, vérifie l’empreinte SHA-256, demande le disque cible avec **3 avertissements**, écrit la clé, la relit pour vérification puis la démonte :

**Linux et macOS** (Terminal) :
```sh
curl -fsSL https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/install.sh | sudo bash
```

**Windows** (PowerShell en tant qu’administrateur) :
```powershell
irm https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/install.ps1 | iex
```

Branche ensuite la clé sur le Tarkin. En mode développeur avec le démarrage externe autorisé, appuie sur **Ctrl+U**. Dans le menu, choisis une distribution puis **Linux seul** ou **ChromeOS officiel + Linux**. Ces deux choix effacent le disque interne après confirmation. Si tu as déjà un dualboot Tarkin, **Démarrage et réparation** permet de remplacer Linux tout en gardant ChromeOS.

Le [guide de l’installateur](installer/README.md) détaille aussi la méthode manuelle ([Linux](installer/README.md#linux) · [macOS](installer/README.md#macos) · [Windows](installer/README.md#windows)), les prérequis, les confirmations et le premier démarrage.

## Documentation

| Sujet | Guide |
| --- | --- |
| Compiler l’image, lancer les tests ou publier un noyau | [Compilation et GitHub Actions](docs/BUILD.md) |
| Comprendre les correctifs GPU, audio, vidéo et affichage | [Support matériel](docs/HARDWARE.md) |
| Lire ou modifier les correctifs noyau | [Série active 6.6.147](kernel/patches-6.6.147/) |

## Organisation

- [kernel/](kernel/) contient les patches, la configuration, le manifeste de la source ChromiumOS et l’initramfs.
- [build/](build/) contient le conteneur de compilation et les points d’entrée de construction.
- [installer/](installer/) contient l’interface, la logique disque, les profils de distribution et les tests.
- [firmware/](firmware/) contient les fichiers de pilotes chargés par Linux et leurs notices.
- [.github/workflows/](.github/workflows/) contient les tests automatiques et le build de publication ARM64.

Les anciennes recherches et les journaux sont conservés dans le [dépôt Forgejo d’archive](https://git.selimawn.me/selimawn/tarkin-linux). Le développement et les publications de cette version se font sur GitHub.

## Licence

Le code original de Tarkin Linux, dont l’installateur, les scripts et les contributions au noyau, est distribué sous [GPL v2 uniquement (GPL-2.0-only)](LICENSE), sauf mention spécifique.

- Les [correctifs du noyau](kernel/) conservent les mentions de licence des fichiers amont concernés.
- Les [correctifs de `libva-v4l2_request`](installer/distros/ubuntu/libva-v4l2_request/patches/) suivent la licence du pilote, [GPL v3 ou ultérieure (GPL-3.0-or-later)](LICENSES/GPL-3.0.txt).
- Les firmwares conservent la [licence MediaTek](firmware/LICENCE.mediatek). La base réglementaire Wi-Fi et sa signature sont accompagnées de la [notice wireless-regdb](firmware/regulatory.LICENSE).
- Les [clés de test ChromiumOS](build/devkeys/) sont accompagnées de la [licence BSD à trois clauses de vboot_reference](LICENSES/vboot_reference.txt).
