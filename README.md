# Tarkin Linux

Tarkin Linux apporte un noyau ARM64 et un installateur USB à l’**ASUS Chromebook Tarkin**, plateforme Skywalker, SKU 4101, MediaTek MT8189. La clé installe Ubuntu 24.04 GNOME, Debian 13 minimal ou NixOS 26.05. Elle peut aussi préparer un double démarrage avec ChromeOS officiel.

## Par où commencer

| Je veux… | Où aller |
| --- | --- |
| Préparer ma clé, installer Linux ou changer le système au démarrage | [Guide de l’installateur](installer/README.md) |
| Compiler l’image, lancer les tests ou publier un noyau | [Guide de compilation](docs/BUILD.md) |
| Comprendre les correctifs GPU, audio, vidéo et affichage | [Support matériel](docs/HARDWARE.md) |
| Lire ou modifier les correctifs noyau | [Série active 6.6.147](kernel/patches-6.6.147/) |

## Organisation

- [kernel/](kernel/) contient les patches, la configuration, le manifeste de la source ChromiumOS et l’initramfs.
- [build/](build/) contient le conteneur de compilation et les points d’entrée de construction.
- [installer/](installer/) contient l’interface, la logique disque, les profils de distribution et les tests.
- [firmware/](firmware/) contient les fichiers de pilotes chargés par Linux et leurs notices.
- [.github/workflows/](.github/workflows/) contient les tests automatiques et le build de publication ARM64.

Les anciennes recherches et les journaux sont conservés dans le [dépôt Forgejo d’archive](https://git.selimawn.me/selimawn/tarkin-linux). Le développement et les publications de cette version se font sur GitHub.
