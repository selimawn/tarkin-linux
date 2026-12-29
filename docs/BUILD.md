# Compiler et tester Tarkin Linux

Le build utilise un conteneur Debian ARM64 natif. Sur Mac Apple Silicon, installe Docker et Colima, puis lance depuis la racine du dépôt ces commandes. Prévois une connexion Internet et plusieurs dizaines de Gio disponibles.

```sh
colima start tarkin --activate=false
./build/run-installer.sh
(cd out/installer && shasum -a 256 -c SHA256SUMS)
```

Sous Linux ARM64, indique un contexte Docker natif avec `DOCKER_CONTEXT`. Les sources téléchargées sont mises en cache sous `dl/`. Les arbres du noyau et les systèmes de fichiers intermédiaires vivent sur des volumes Docker. L’image brute et, par défaut, l’archive XZ apparaissent dans `out/installer/`. `TARKIN_COMPRESS_USB=0` produit seulement l’image brute. `TARKIN_DOCKER_DNS` accepte un résolveur de remplacement. `TARKIN_GITHUB_REPO` change le dépôt consulté par la clé.

## Chaîne de construction

1. Le [manifeste](../kernel/manifest-bedb975a6d17.json) épingle la source ChromiumOS 6.6.147. Le build applique les [patches actifs](../kernel/patches-6.6.147/), fusionne les fragments de configuration, puis compile le noyau, les DTB et les modules.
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

[Installer checks](../.github/workflows/checks.yml) lance les tests lors des envois et des pull requests. [Build Tarkin kernel](../.github/workflows/kernel.yml) compile sur un runner ARM64. Un lancement manuel produit une archive de CI. Un tag `tarkin-v*` publie le paquet noyau, l’initramfs, les DTB, les modules et les sources des profils, avec `SHA256SUMS`. La release noyau ne contient pas l’image USB complète.
