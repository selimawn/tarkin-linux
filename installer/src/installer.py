#!/usr/bin/python3
"""Offline Tarkin setup. All user interaction happens on the local console."""
from contextlib import ExitStack
import curses as c
import os
import signal
import subprocess as sp
import textwrap

import storage as disk
import releases
import skywalker as cros

URL = 'https://github.com/selimawn/tarkin-linux'
DISTROS = {
    'ubuntu': ('Ubuntu 24.04 LTS  ·  GNOME', 'Bureau, navigation, multimédia et usage quotidien.'),
    'debian': ('Debian 13  ·  Minimal', 'Serveur, hébergement et services en ligne de commande.'),
    'nixos': ('NixOS 26.05  ·  Minimal', 'Configuration déclarative et environnements reproductibles.'),
}
ENTER = ('\n', '\r', c.KEY_ENTER)
BACK = ('\x1b', c.KEY_BACKSPACE, '\x7f')


class Back(Exception):
    pass


class Console:
    def __init__(self, screen):
        self.s = screen
        self.last = None
        c.curs_set(0)
        c.set_escdelay(40)
        c.start_color()
        c.use_default_colors()
        for i, pair in enumerate([(6, -1), (0, 6), (3, -1), (1, -1)], start=1):
            c.init_pair(i, *pair)
        self.brand, self.select, self.gold, self.warn = [c.color_pair(i) | c.A_BOLD for i in range(1, 5)]

    def line(self, y, text, attr=0):
        self.s.addnstr(self.top+y, self.left, text, self.width, attr)

    def frame(self, title, foot='Entrée  Valider     Échap  Retour     Ctrl+T  Terminal'):
        self.s.erase()
        height, width = self.s.getmaxyx()
        self.width = min(78, width-2)
        self.top, self.left = max(0, (height-23)//2), (width-self.width)//2
        self.line(0, 'T A R K I N   /   L I N U X' + 'Installation USB'.rjust(self.width-27), self.brand)
        self.line(1, '─'*self.width, self.brand)
        self.line(3, title, c.A_BOLD)
        self.line(19, '─'*self.width, self.brand)
        self.line(20, foot, self.gold)
        self.line(22, 'selimawn  ·  '+URL)

    def paragraph(self, y, message, attr=0):
        for block in message.splitlines():
            for line in textwrap.wrap(block, self.width-2) or ['']:
                if y < 19:
                    self.line(y, line, attr)
                    y += 1
        return y

    def external(self, args):
        c.def_prog_mode()
        c.endwin()
        try:
            # Bash writes its prompt to stderr. Keep it on tty1, out of journald.
            if args[0] == '/bin/bash':
                print('\033[2J\033[HTarkin Linux · Console root locale. Tape exit pour revenir au menu.\n'
                      'Les commandes peuvent modifier le disque sans confirmation.', flush=True)
            sp.run(args, env={**os.environ, 'HISTFILE': '/dev/null'}, stderr=sp.STDOUT, check=False)
        finally:
            c.reset_prog_mode()
            self.s.clearok(True)
            c.curs_set(0)

    def key(self):
        k = self.s.get_wch()
        if k == '\x14':
            self.external(['/bin/bash', '--noprofile', '--norc', '-i'])
            return None
        return k

    def menu(self, title, choices, note='', first=0):
        i = first
        stride = 2 if len(choices) > 4 else 3
        while True:
            self.frame(title)
            for idx, (name, subtitle) in enumerate(choices):
                prefix = '  > ' if idx == i else '    '
                self.line(5+stride*idx, (prefix+name).ljust(self.width), self.select if idx == i else c.A_BOLD)
                self.line(6+stride*idx, '    '+subtitle)
            if note:
                self.paragraph(5+stride*len(choices), note, self.gold)
            k = self.key()
            if k in BACK:
                raise Back
            if k in ENTER:
                return i
            if k in (c.KEY_UP, 'k'):
                i = (i-1) % len(choices)
            if k in (c.KEY_DOWN, 'j', '\t'):
                i = (i+1) % len(choices)

    def ask(self, title, message, secret=False):
        value = ''
        while True:
            self.frame(title)
            self.paragraph(5, message, self.gold if secret else self.warn)
            self.line(17, ' > ' + ('*'*len(value) if secret else value) + '_', c.A_BOLD)
            k = self.key()
            if k == '\x1b':
                raise Back
            if k in ENTER:
                return value
            if k in BACK or k == '\b':
                value = value[:-1]
            elif isinstance(k, str) and k.isprintable() and len(value) < 64:
                value += k

    def info(self, title, message):
        while True:
            self.frame(title, 'Entrée  Retour au menu     Ctrl+T  Terminal')
            self.paragraph(5, message)
            if self.key() in ENTER+BACK:
                return

    def progress(self, text, pct):
        if self.last == (text, pct):
            return
        self.last = (text, pct)
        self.frame('Installation', 'Garde le chargeur branché et la clé USB en place.')
        self.line(8, text, c.A_BOLD)
        bar = self.width-7
        filled = bar*pct//100
        self.line(10, '█'*filled+'░'*(bar-filled)+f' {pct:3d} %', self.brand)
        self.s.refresh()

    def install(self, mode=None):
        with ExitStack() as stack:
            self.install_from(stack, mode)

    def choose_online(self, stack, system, plan, item):
        if not item['kernel'] or not item['release']:
            return None
        if self.menu('Source de l’installation', [
                ('Utiliser la clé', 'Installer les fichiers déjà disponibles hors ligne.'),
                ('Vérifier sur GitHub', 'Chercher un noyau et un profil plus récents pour cette distribution.')]) == 0:
            return None
        self.progress('Recherche d’une version compatible sur GitHub', 0)
        try:
            update = releases.newer(system, item['kernel'], item['release'])
            if update and update.bytes <= plan.root_size*512:
                if self.menu('Version GitHub ' + update.tag, [
                        ('Utiliser la clé', 'Garder les fichiers embarqués.'),
                        ('Utiliser la version GitHub', f'Télécharger le noyau {update.kernel} et le profil associé.')],
                        f'Noyau sur la clé · {item["kernel"]}    Publication · {item["release"]}') == 1:
                    return releases.stage(update, stack, self.progress)
            elif update:
                self.info('Profil trop volumineux', 'Installation depuis les fichiers de la clé.')
            else:
                self.info('Aucune version plus récente compatible', 'Installation depuis les fichiers de la clé.')
        except (OSError, ValueError, KeyError, TypeError) as exc:
            self.info('GitHub indisponible', str(exc) + '\nInstallation depuis les fichiers de la clé.')
        return None

    def install_from(self, stack, mode=None):
        system = tuple(DISTROS)[self.menu('Quel système souhaites-tu installer ?', list(DISTROS.values()),
            'Les trois images ARM64 sont sur la clé. Le noyau Tarkin reste commun.')]
        if mode is None:
            mode = ('fresh', 'erase')[self.menu('Comment utiliser le disque interne ?', [
                ('ChromeOS officiel + Linux', 'Effacer tout le disque, puis installer les deux systèmes.'),
                ('Linux seul', 'Effacer tout le disque, y compris ChromeOS.')],
                'Sauvegarde tes données avant de continuer.')]
        gib = 32
        if mode == 'fresh':
            sizes = cros.SIZES
            gib = sizes[self.menu('Quelle place réserver à ChromeOS ?', [
                ('32 Gio pour ChromeOS', 'Usage en ligne, priorité à la place disponible pour Linux.'),
                ('64 Gio pour ChromeOS', 'Plus de place pour les applications et les données ChromeOS.')],
                'ChromeOS stable '+cros.VERSION+' · Skywalker\n'
                'Système A/B et récupération inclus. Le reste ira à Linux.\n\n'
                'Tous les comptes et fichiers du disque seront supprimés.')]
        self.progress('Contrôle de la machine, du disque et de la table GPT', 0)
        plan, old = disk.inspect(mode, gib)
        item = disk.verify(system, plan, self.progress)
        online = self.choose_online(stack, system, plan, item)
        wifi = False
        if list(disk.Path('/etc/NetworkManager/system-connections').glob('*.nmconnection')):
            wifi = self.menu('Profils Wi-Fi de la session', [
                ('Garder le Wi-Fi sur la clé pour cette session', 'Aucun mot de passe Wi-Fi copié vers le système installé.'),
                ('Copier les profils sur le disque interne', 'Les identifiants seront enregistrés pour NetworkManager.')]) == 1
        passwd = self.ask('Compte administrateur « tarkin »',
                          'Choisis un mot de passe de 10 caractères minimum. Clavier français AZERTY.', True)
        if len(passwd) < 10 or passwd != self.ask('Confirmer le mot de passe', 'Saisis-le une deuxième fois.', True):
            raise RuntimeError('Mot de passe trop court ou confirmation différente.')
        hashed = disk.command('openssl', 'passwd', '-6', '-stdin', stdin=passwd+'\n')
        del passwd
        word = 'EFFACER' if mode == 'erase' else 'REMPLACER'
        if mode == 'fresh':
            word = 'REINSTALLER'
            effect = (f'ChromeOS {cros.VERSION} · {gib} Gio au total, dont '
                      f'{(plan.start-cros.STATE_START)/disk.GIB:.1f} Gio pour STATE.\n'
                      'EFFACEMENT TOTAL du disque, comptes et fichiers compris.\n'
                      'ChromeOS démarrera en premier. Prévois une clé de récupération.')
        elif mode == 'erase':
            effect = 'Toutes les partitions et données seront supprimées, y compris ChromeOS.'
        else:
            effect = 'Toutes les données Linux seront effacées. Les partitions ChromeOS restent en place.\nLinux sera essayé une fois.'
        source = f'GitHub {online.update.tag}' if online else 'Image sur la clé'
        answer = self.ask('Dernière confirmation',
            f'{DISTROS[system][0]} · {source}\neMMC interne  ·  {disk.DISK}  ·  {plan.sectors/disk.GIB:.1f} Gio\n'
            f'Partition Linux  ·  {plan.root_size/disk.GIB:.1f} Gio\n\n{effect}\n'
            'Écriture du système, relecture SHA-256, puis activation du noyau.\n'
            f'Chargeur branché et sauvegarde faite ? Saisis {word} pour continuer.')
        if answer != word:
            raise Back
        self.progress('Dernière vérification avant écriture', 0)
        disk.require(disk.inspect(mode, gib) == (plan, old), 'Le disque a changé.')
        disk.require(disk.verify(system, plan, self.progress) == item, 'La clé a changé.')
        # Do not let Ctrl+C interrupt partitioning or return to an active prompt.
        previous = signal.signal(signal.SIGINT, signal.SIG_IGN)
        try:
            disk.deploy(disk.DISK, plan, old, system, item, hashed, wifi, self.progress, online=online)
        finally:
            signal.signal(signal.SIGINT, previous)
        c.flushinp()
        message = 'Éteins le Chromebook, retire la clé et démarre avec Ctrl+D.\nCompte Linux : tarkin'
        if mode == 'fresh':
            message += ('\n\nChromeOS démarrera en premier. Termine sa configuration.\n'
                        'Pour essayer Linux, redémarre la clé avec Ctrl+U.\n'
                        'Dans Démarrage et réparation, sélectionne Essayer Linux une fois.\n'
                        'Sous Linux, sudo tarkin-boot linux le rend prioritaire.')
        elif mode == 'repair':
            message += ('\n\nPour garder Linux par défaut, lance sudo tarkin-boot linux.\n'
                        'Pour revenir à ChromeOS, lance sudo tarkin-boot chromeos.\n'
                        'Tu peux aussi changer la priorité depuis le menu de la clé.')
        self.info('Installation terminée', message)
        sp.run(['systemctl', 'poweroff'])

    def maintenance(self):
        action = self.menu('Démarrage et réparation', [
            ('Priorité de démarrage', 'Lire ou changer le prochain système sur le double démarrage Tarkin.'),
            ('Réinstaller Linux', 'Effacer Linux et préserver les partitions ChromeOS du double démarrage Tarkin.')])
        if action == 1:
            self.install('repair')
            return
        disk.inspect('repair', 32)
        state = disk.command('tarkin-boot', 'status')
        action = ('once', 'linux', 'chromeos')[self.menu('Priorité de démarrage', [
            ('Essayer Linux une fois', 'ChromeOS reprendra la priorité après cet essai.'),
            ('Linux par défaut', 'Rendre Linux prioritaire.'),
            ('ChromeOS par défaut', 'Laisser ChromeOS choisir son emplacement A/B.')], state)]
        if self.menu('Confirmer la modification de la GPT', [
                ('Annuler', 'Garder les priorités actuelles.'),
                ('Appliquer', 'Changer uniquement les attributs de démarrage.')]) == 1:
            disk.inspect('repair', 32)
            self.info('Priorités enregistrées', disk.command('tarkin-boot', action))

    def run(self):
        while True:
            try:
                status = sp.run(['nmcli', '-t', '-f', 'STATE', 'general'], capture_output=True,
                                text=True, timeout=6).stdout.strip() or 'en attente'
                action = self.menu('Bienvenue sur ton ASUS Chromebook Tarkin', [
                    ('Configurer le Wi-Fi', 'Facultatif pour installer. Utile pour accéder aux dépôts.'),
                    ('Installer Linux', 'Ubuntu GNOME, Debian minimal ou NixOS, avec ou sans ChromeOS.'),
                    ('Démarrage et réparation', 'Changer la priorité ou réinstaller Linux.'),
                    ('Publications GitHub', 'Consulter les versions du noyau et des distributions.'),
                    ('Terminal de dépannage', 'Console administrateur locale. Tape exit pour revenir.'),
                    ('Éteindre', 'Quitter sans lancer une nouvelle installation.')],
                    'Réseau : '+status+'   ·   Aucune écriture interne sans confirmation.', 1)
                if action == 0:
                    self.external(['/usr/bin/nmtui-connect'])
                elif action == 1:
                    self.install()
                elif action == 2:
                    self.maintenance()
                elif action == 3:
                    self.progress('Lecture des publications GitHub', 0)
                    tag, version, profiles, downloads = releases.latest()
                    choice = self.menu('Publication GitHub ' + tag, [
                        ('Retour', 'Garder l’installation hors ligne.'),
                        ('Télécharger les configurations', 'Enregistrer les sources des profils sur la clé.'),
                        ('Télécharger le noyau et ses modules', 'Enregistrer le paquet de construction sur la clé.')],
                        '\n'.join(['Noyau ' + version, *profiles]))
                    if choice:
                        name = ('tarkin-distributions.tar.xz', 'tarkin-kernel-arm64.tar.xz')[choice-1]
                        path = releases.download(downloads, name, self.progress)
                        self.info('Téléchargement vérifié', str(path) + '\nAucun fichier téléchargé n’a été installé.')
                elif action == 4:
                    self.external(['/bin/bash', '--noprofile', '--norc', '-i'])
                else:
                    sp.run(['systemctl', 'poweroff'])
                    return
            except (Back, KeyboardInterrupt):
                continue
            except (RuntimeError, ValueError, OSError, KeyError, TypeError, sp.SubprocessError) as exc:
                self.info('Opération interrompue', str(exc)+'\n\nCtrl+T ouvre le terminal de dépannage.')


if __name__ == '__main__':
    c.wrapper(lambda screen: Console(screen).run())
