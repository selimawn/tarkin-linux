# Compiler et tester Tarkin Linux

Le build utilise un conteneur Debian ARM64 natif. Sur Mac Apple Silicon, installe Docker et Colima, puis lance depuis la racine du dépôt ces commandes. Prévois une connexion Internet et plusieurs dizaines de Gio disponibles.

```sh
colima start tarkin --activate=false
./build/run-installer.sh
(cd out/installer && shasum -a 256 -c SHA256SUMS)
```

Sous Linux ARM64, indique un contexte Docker natif avec `DOCKER_CONTEXT`. Les sources téléchargées sont mises en cache sous `dl/`. Les arbres du noyau et les systèmes de fichiers intermédiaires vivent sur des volumes Docker. L’image brute et, par défaut, l’archive XZ apparaissent dans `out/installer/`. `TARKIN_COMPRESS_USB=0` produit seulement l’image brute. `TARKIN_DOCKER_DNS` accepte un résolveur de remplacement. `TARKIN_GITHUB_REPO` change le dépôt consulté par la clé.

## Chaîne de construction

1. Le [manifeste](../kernel/manifest-5136a7a28f5e.json) épingle la source ChromiumOS 6.6.156. Le build réutilise la [série de patches Tarkin](../kernel/patches-6.6.147/) issue de 6.6.147, fusionne les fragments de configuration, puis compile le noyau, les DTB et les modules.
2. Le build prépare l’initramfs et les profils [Ubuntu](../installer/distros/ubuntu/), [Debian](../installer/distros/debian/) et [NixOS](../installer/distros/nixos/).
3. La [préparation ChromeOS](../installer/build/recovery.sh) vérifie l’image de récupération Skywalker épinglée et extrait les partitions utiles. Le système est vérifié avec les métadonnées dm-verity de son noyau officiel.
4. L’assemblage produit la GPT USB et les noyaux vboot signés avec les clés publiques de développement du projet. Le noyau USB vérifie le catalogue embarqué. Le noyau eMMC pointe vers la racine Linux par PARTUUID. [Assemblage](../installer/build/pack.sh) · [Clés de développement](../build/devkeys/README)

Le profil ChromeOS actuel utilise la récupération Skywalker 158.0.8127.135. Le premier démarrage initialise les données ChromeOS. L’installateur assemble le disque à partir de la récupération et ne déroule pas le postinstall complet de Google.

## Tests

```sh
python3 -B -m unittest discover -s installer/tests -v
bash installer/tests/qemu.sh usb
```

Les tests unitaires couvrent la GPT, les confirmations, les refus et les publications GitHub. Le [test d’intégration](../installer/tests/loop.py) utilise des disques loop jetables et des archives construites. QEMU teste le noyau et le menu depuis un fichier image. La validation de Depthcharge et du matériel se fait sur le Chromebook.

## GitHub Actions

[Installer checks](../.github/workflows/checks.yml) lance les tests lors des envois et des pull requests. [Build Tarkin kernel and USB](../.github/workflows/kernel.yml) utilise un runner ARM64 par étape. Il compile le noyau une fois, puis les trois tâches de distribution réutilisent ses modules et ses fichiers de firmware. Une tâche prépare la récupération Skywalker. La dernière assemble et vérifie la clé USB avec ces mêmes artefacts.

Un lancement manuel produit des artefacts de CI. Renseigner `release_tag` lors du lancement, ou pousser un tag `tarkin-vMAJOR.MINOR.PATCH`, publie une release après la réussite de toutes les étapes.

Ajoute `-alpha.N` ou `-beta.N` au tag pour publier une préversion. Le lien vers la dernière version stable et la recherche en ligne de l’installateur continuent de viser le canal stable.

- **Noyau** · `tarkin-kernel-arm64.tar.xz` contient le noyau, les DTB, l’initramfs et les modules. `tarkin-emmc-kernel.bin` est le noyau signé au format de démarrage interne.
- **Profils** · Les fichiers `ubuntu.zst`, `debian.zst` et `nixos.zst` sont les images de système prêtes pour l’installateur. `tarkin-distributions.tar.xz` contient les configurations et scripts source des profils. `tarkin-install.json` associe chaque profil au noyau exact de la release.
- **Clé USB** · Télécharge toutes les parties numérotées et le fichier `tarkin-installer.img.sha256`. Reconstitue l’image brute avec la commande ci-dessous. Le découpage permet de respecter la limite par fichier de GitHub Releases.

```sh
cat tarkin-installer.img.xz.part-* | xz -dc > tarkin-installer.img
shasum -a 256 -c tarkin-installer.img.sha256
```

Le build ne dépend d’aucun cache de ton Mac. Les branches locales et les builds manuels sans tag indiquent une version embarquée `tarkin-v0.0.0` par défaut. Pour reproduire la sélection réseau d’une version précise, spécifie `TARKIN_RELEASE_TAG` au build.
