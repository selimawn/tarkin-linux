"""Host-only tests. Never call system utilities or open any block device."""
from contextlib import ExitStack
import hashlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import installer
import storage as s


def chromeos(plan=None):
    rows = []
    sectors = 243204096
    plan = plan or s.plan('fresh', sectors, gib=32)
    kinds = {'kernel': s.KERNEL, 'basicdata': 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7', 'data': s.cros.DATA}
    for i, start, size, kind, name, guid in plan.partitions:
        rows.append(dict(node=f'{s.DISK}p{i}', name=name, uuid=guid or f'test-{i}',
                         start=start, size=size, type=kinds.get(kind, kind)))
    return dict(device=str(s.DISK), label='gpt', unit='sectors', sectorsize=512,
                firstlba=34, lastlba=sectors-34, partitions=rows)


class StorageTests(unittest.TestCase):
    def test_repair_existing_dualboot(self):
        layout = chromeos()
        plan = s.plan('repair', 243204096, layout)
        self.assertEqual([row[0] for row in plan.partitions], [15, 16, 17])
        with patch.object(s, 'table', return_value=layout), patch.object(s, 'command') as run:
            s.partition(s.DISK, plan, layout)
            run.assert_called_once_with('tarkin-boot', 'chromeos')

    def test_repair_refuses_stock_or_unexpected_partitions(self):
        for index, key, value in [(14, 'uuid', 'other'), (15, 'type', 'other'),
                                  (16, 'start', 1), (3, 'name', 'other')]:
            layout = chromeos()
            layout['partitions'][index][key] = value
            with self.assertRaises(RuntimeError):
                s.plan('repair', 243204096, layout)
        layout = chromeos()
        del layout['partitions'][14:]
        for mode in ('repair', 'dual'):
            with self.assertRaises(RuntimeError):
                s.plan(mode, 243204096, layout)

    def test_real_128gb_layout(self):
        sectors = 243204096
        for gib in (32,64):
            p = s.plan('fresh', sectors, gib=gib)
            self.assertEqual(p.start + s.cros.MINIOS_SIZE, gib*s.GIB)
            self.assertEqual(p.partitions[0][2], p.start - 17321984)
            self.assertEqual(p.partitions[9][1], 242941904)
            self.assertEqual([r[0] for r in p.partitions], list(range(1,18)))
            end = 34
            for _, start, size, *_ in sorted(p.partitions, key=lambda row: row[1]):
                self.assertGreater(size,0)
                self.assertGreaterEqual(start,end)
                end = start+size
            self.assertLessEqual(end, sectors-33)
        for sectors, gib in [(40*s.GIB,32),(64*s.GIB,64),(128*s.GIB,16)]:
            with self.assertRaises(RuntimeError):
                s.plan('fresh', sectors, gib=gib)

    def test_no_fresh_write_without_recovery(self):
        p = s.plan('fresh', 128*s.GIB, gib=64)
        with patch.object(s,'partition') as partition, self.assertRaises(RuntimeError):
            s.deploy('fake',p,None,'debian',{},'x',False,Mock())
        partition.assert_not_called()

    def test_chromeos_writes_only_expected_emmc_partitions(self):
        # RWFW-A/B (13 and 14) are reserved GPT entries, never payload targets.
        files = {s.cros.archive(src): {} for src in s.cros.SOURCES}
        with tempfile.TemporaryDirectory() as td, patch.object(s, 'mounted') as mount, \
                patch.object(s, 'write_image') as write, patch.object(s, 'command') as run:
            disk = Path(td) / 'disk'
            mount.return_value.__enter__.return_value = Path(td)
            s.install_chromeos(disk, files, Mock())
            self.assertCountEqual([c.args[0] for c in write.call_args_list],
                                  [s.part(disk, n) for n in (2, 3, 4, 5, 8, 9, 10, 12)])
            mount.assert_called_once_with(s.part(disk, 1))
            self.assertCountEqual([(c.args[0], c.args[-1]) for c in run.call_args_list],
                                  [(tool, s.part(disk, n)) for n in (1, 11)
                                   for tool in ('wipefs', 'mkfs.ext4', 'e2fsck')])

    def test_only_fresh_needs_recovery_and_refuses_tampering(self):
        with tempfile.TemporaryDirectory() as td, patch.object(s, 'PAYLOAD', Path(td)):
            p = s.plan('fresh', 128*s.GIB, gib=64)
            sizes = {n: count*512 for n, _, count, *_ in p.partitions}
            sources = {s.cros.archive(k): {'bytes': sizes[targets[0]], 'raw': 'a'*64}
                       for k, targets in s.cros.SOURCES.items()}
            catalog = {'debian': {'bytes': 1024, 'raw': 'b'*64}, 'sha256': {},
                       'chromeos': {'version': s.cros.VERSION, 'files': sources}}
            for name in ['debian.zst','kernel.bin','tarkin-boot',*sources]:
                (s.PAYLOAD/name).write_bytes(b'test')
                catalog['sha256'][name] = hashlib.sha256(b'test').hexdigest()
            raw = json.dumps(catalog).encode()
            (s.PAYLOAD/'catalog.json').write_bytes(raw)
            with patch.object(Path,'read_text',return_value='tarkin.catalog='+hashlib.sha256(raw).hexdigest()):
                item = s.verify('debian',p,Mock())
                self.assertEqual(item['chromeos'], sources)
                (s.PAYLOAD/s.cros.archive(4)).write_bytes(b'replaced')
                with self.assertRaisesRegex(RuntimeError,'altérée'):
                    s.verify('debian',p,Mock())
                self.assertNotIn('chromeos',s.verify('debian',s.plan('erase',128*s.GIB),Mock()))

    def test_fresh_confirmation_names_the_cost_and_first_boot(self):
        screen = Mock()
        screen.choose_online.return_value = None
        screen.menu.side_effect = [2,0,1]
        screen.ask.side_effect = ['longpassword','longpassword','']
        p = s.plan('fresh', 243204096, gib=64)
        with patch.object(s, 'inspect', return_value=(p,None)) as inspect, patch.object(s, 'verify'), \
                patch.object(s, 'command'), patch.object(s, 'deploy') as deploy, patch.object(s, 'Path') as path:
            path.return_value.glob.return_value = []
            with self.assertRaises(installer.Back):
                installer.Console.install_from(screen, ExitStack())
            inspect.assert_called_once_with('fresh',64)
            text = screen.ask.call_args.args[1]
            for term in ('NixOS', '64 Gio', '51.8 Gio', 'EFFACEMENT TOTAL', 'en premier', 'REINSTALLER'):
                self.assertIn(term,text)
            deploy.assert_not_called()

    def test_online_failure_precedes_partition_write(self):
        plan = s.plan('erase', 243204096)
        online = Mock()
        online.update.system = 'debian'
        with patch.object(s, 'verify_online', side_effect=RuntimeError('profil invalide')), \
                patch.object(s, 'partition') as partition, self.assertRaisesRegex(RuntimeError, 'profil invalide'):
            s.deploy(s.DISK, plan, None, 'debian', {}, 'hash', False, Mock(), online=online)
        partition.assert_not_called()

    def test_erase_keeps_backup_gpt(self):
        p = s.plan('erase', 64*s.GIB)
        self.assertEqual(p.end, 64*s.GIB-33)
        self.assertEqual([row[0] for row in p.partitions], [1, 2, 3])
        with self.assertRaises(RuntimeError):
            s.plan('erase', 4*s.GIB)

    def test_digest_rejects_truncation(self):
        with self.assertRaisesRegex(RuntimeError, 'tronqué'):
            s.digest(io.BytesIO(b'a'), 5, Mock(), 'check')
        self.assertEqual(s.digest(io.BytesIO(b'abc'), 3, Mock(), ''), hashlib.sha256(b'abc').hexdigest())

    def test_no_write_without_exact_consent(self):
        for mode, layout, choices, wrong in [('erase', None, [0, 1], 'oui'),
                                              ('fresh', None, [0, 0, 0], 'EFFACER'),
                                              ('repair', chromeos(), [0], 'EFFACER')]:
            screen = Mock()
            screen.choose_online.return_value = None
            screen.menu.side_effect = choices
            screen.ask.side_effect = ['longpassword', 'longpassword', wrong]
            plan = s.plan(mode, 243204096, layout, 32)
            with patch.object(s, 'inspect', return_value=(plan, layout)), patch.object(s, 'verify'), \
                    patch.object(s, 'command'), patch.object(s, 'deploy') as deploy, \
                    patch.object(s, 'Path') as path:
                path.return_value.glob.return_value = []
                with self.assertRaises(installer.Back):
                    installer.Console.install_from(screen, ExitStack(), mode if mode == 'repair' else None)
                deploy.assert_not_called()

    def test_change_after_confirmation_aborts(self):
        screen = Mock()
        screen.choose_online.return_value = None
        screen.menu.side_effect = [1, 1]
        screen.ask.side_effect = ['longpassword', 'longpassword', 'EFFACER']
        plans = [(s.plan('erase', capacity*s.GIB), None) for capacity in (64, 32)]
        with patch.object(s, 'inspect', side_effect=plans), patch.object(s, 'verify'), \
                patch.object(s, 'command'), patch.object(s, 'deploy') as deploy, \
                patch.object(s, 'Path') as path:
            path.return_value.glob.return_value = []
            with self.assertRaisesRegex(RuntimeError, 'disque a changé'):
                installer.Console.install_from(screen, ExitStack())
            deploy.assert_not_called()
