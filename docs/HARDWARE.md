# Support matériel du Tarkin

Le matériel testé est un ASUS Tarkin Skywalker SKU 4101 avec un SoC MediaTek MT8189. Les trois distributions partagent le même noyau, ses modules et la configuration matérielle. Les essais ci-dessous ont été menés avec ChromiumOS 6.6.147. L’alpha 6.6.156 doit être validée sur le Chromebook. Les pilotes chargent les fichiers sous `/lib/firmware` en RAM.

| Sous-système | Correctifs et état |
| --- | --- |
| GPU | Le patch `0005` active Panfrost pour le Mali-G57 `0x9093` du MT8189. Le pilote et le périphérique de rendu ont été détectés sur le Tarkin. |
| Affichage | `0001` protège l’initialisation MediaTek DRM. `0007` et `0008` corrigent le curseur et l’attente du flip. `0018` conserve le mode 10 bits quand un curseur 8 bits est utilisé, et restaure les réglages de couleur au réveil. |
| Audio | `0002` à `0004`, `0006` et `0009` à `0012` corrigent la carte RT5650, la détection jack, l’horloge I²S et la largeur des échantillons 24 bits. La configuration UCM est dans le profil Debian partagé. |
| Vidéo | `0013` corrige la géométrie des buffers V4L2. `0014` protège le chemin HEVC mono-cœur. `0017` l’active avec le firmware SCP corrigé. `0019` ajoute HEVC Main 10 et VP9 Profile 2 sur MT8189. |
| Horloges et broches | `0015` évite la création d’un périphérique d’horloge MMSYS invalide. `0016` filtre les messages attendus pour les broches dont le champ DRV_ADV est absent. |
| Wi-Fi et Bluetooth | Les pilotes MT7925 utilisent leurs fichiers de firmware dans le [répertoire firmware](../firmware/). Le Wi-Fi a été utilisé pour la validation SSH sur NixOS. |

Voir les [patches noyau](../kernel/patches-6.6.147/) pour les détails et les [patches VA-API](../installer/distros/ubuntu/libva-v4l2_request/patches/) pour la conversion des formats MediaTek côté utilisateur.

## Décodage vidéo

Le chemin HEVC mono-cœur a besoin à la fois du patch noyau et de [la correction de `scp.img`](../tools/scp/patch-scp-hevc.py). Le patch corrige un conflit de mémoire côté SCP, et le noyau sélectionne le bon contexte pour les commandes de décodage. La correction est vérifiée avant d’annoncer HEVC.

Le décodeur MediaTek expose H.264, VP9 et HEVC. Il annonce les profils HEVC Main et Main 10. Les anciens essais Ubuntu ont décodé du HEVC 4K avec le pilote VA-API du projet. Sur NixOS minimal, la sonde V4L2 confirme l’interface noyau et les profils, mais le rendu et le décodage d’une vidéo avec VA-API restent à tester. AV1 est décodé par logiciel sur cette cible.

Pour un diagnostic simple, vérifie les pilotes attachés sous `/sys/class/drm` et interroge le décodeur découvert avec `v4l2-ctl --list-devices`. Évite de lire `clk_summary` ou d’accéder directement aux registres VDEC. Sur ce SoC, une lecture d’un bloc dont l’horloge est coupée a déjà bloqué la machine.


## Énergie et radio

Le noyau sélectionne `schedutil` pour faire varier la fréquence des CPU en fonction de la charge. L’installateur, Debian et Ubuntu appliquent également ce choix au démarrage. NixOS utilise son réglage `powerManagement.cpuFreqGovernor`. Lis `/sys/devices/system/cpu/cpufreq/policy*/scaling_governor` pour vérifier la politique réellement active.

Sur MT7925E, la clé et les systèmes installés désactivent l’ASPM du pilote. NetworkManager désactive aussi la mise en veille Wi-Fi par défaut pour ce pilote. Un profil de connexion explicite peut surcharger ce réglage. Le relevé fourni montre une amélioration de latence avec les deux réglages, mais la bande est passée de 5 à 2,4 GHz pendant le test. La stabilité en 5 GHz, la reprise après veille et l’impact sur l’autonomie restent à mesurer.
