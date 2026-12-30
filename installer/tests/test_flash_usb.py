import hashlib
import io
import json
import lzma
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import flash_usb


def fake_assets(part_sizes=(100,)):
    assets = [
        {'name': 'tarkin-installer.img.sha256', 'size': 86},
        {'name': 'SHA256SUMS', 'size': 200},
    ]
    for index, size in enumerate(part_sizes):
        assets.append({'name': f'tarkin-installer.img.xz.part-{index:02d}', 'size': size})
    return assets


class FlashUsbTests(unittest.TestCase):
    def test_parse_releases_filters_and_recommends_latest_stable(self):
        items = [
            {'tag_name': 'tarkin-v0.1.1-alpha.1', 'draft': False, 'prerelease': True,
             'published_at': '2026-12-30T00:11:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.1.0', 'draft': False, 'prerelease': False,
             'published_at': '2026-12-29T23:21:29Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.0.9', 'draft': False, 'prerelease': False,
             'published_at': '2026-12-01T00:00:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.2.0', 'draft': True, 'prerelease': False,
             'published_at': '2026-12-31T00:00:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.1.2', 'draft': False, 'prerelease': False,
             'published_at': '2026-12-30T01:00:00Z', 'assets': [{'name': 'SHA256SUMS', 'size': 10}]},
            {'tag_name': 'invalid-tag', 'draft': False, 'prerelease': False,
             'published_at': '2026-12-30T00:00:00Z', 'assets': fake_assets()},
        ]
        releases = flash_usb.parse_releases(items)
        self.assertEqual([r.tag for r in releases],
                         ['tarkin-v0.1.0', 'tarkin-v0.1.1-alpha.1', 'tarkin-v0.0.9'])
        self.assertTrue(releases[0].recommended)
        self.assertFalse(releases[1].recommended)
        self.assertIn('RECOMMANDÉE', flash_usb.release_label(releases[0]))
        self.assertIn('alpha', flash_usb.release_label(releases[1]))

    def test_parse_releases_recommends_newest_prerelease_when_no_stable(self):
        items = [
            {'tag_name': 'tarkin-v0.1.0-alpha.1', 'draft': False, 'prerelease': True,
             'published_at': '2026-12-28T00:00:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.1.0-beta.1', 'draft': False, 'prerelease': True,
             'published_at': '2026-12-29T00:00:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.1.0-alpha.2', 'draft': False, 'prerelease': True,
             'published_at': '2026-12-28T12:00:00Z', 'assets': fake_assets()},
        ]
        releases = flash_usb.parse_releases(items)
        self.assertEqual([r.tag for r in releases],
                         ['tarkin-v0.1.0-beta.1', 'tarkin-v0.1.0-alpha.2', 'tarkin-v0.1.0-alpha.1'])
        self.assertTrue(releases[0].recommended)

    def test_choose_release_default_and_tag(self):
        releases = flash_usb.parse_releases([
            {'tag_name': 'tarkin-v0.1.0', 'draft': False, 'prerelease': False,
             'published_at': '2026-12-29T00:00:00Z', 'assets': fake_assets()},
            {'tag_name': 'tarkin-v0.1.1-alpha.1', 'draft': False, 'prerelease': True,
             'published_at': '2026-12-30T00:00:00Z', 'assets': fake_assets()},
        ])
        with patch('builtins.input', return_value=''):
            self.assertEqual(flash_usb.choose_release(releases).tag, 'tarkin-v0.1.0')
        with patch('builtins.input', side_effect=['99', '2']):
            self.assertEqual(flash_usb.choose_release(releases).tag, 'tarkin-v0.1.1-alpha.1')
        with patch('builtins.input', return_value='q'):
            self.assertIsNone(flash_usb.choose_release(releases))
        self.assertEqual(flash_usb.choose_release(releases, 'tarkin-v0.1.1-alpha.1').tag,
                         'tarkin-v0.1.1-alpha.1')
        with self.assertRaises(ValueError):
            flash_usb.choose_release(releases, 'tarkin-v9.9.9')

    def test_unpack_multipart_verifies_parts_and_decompressed_size(self):
        payload = b'T' * 4096
        compressed = lzma.compress(payload)
        mid = len(compressed) // 2
        part0, part1 = compressed[:mid], compressed[mid:]
        sums = (
            f"{hashlib.sha256(part0).hexdigest()}  tarkin-installer.img.xz.part-00\n"
            f"{hashlib.sha256(part1).hexdigest()}  tarkin-installer.img.xz.part-01\n"
        ).encode('ascii')
        release = flash_usb.Release(
            tag='tarkin-v0.1.0',
            base_url='https://example.test/',
            prerelease=False,
            published_at='2026-12-29',
            assets=tuple(fake_assets((len(part0), len(part1)))),
            recommended=True,
        )

        with tempfile.TemporaryDirectory() as td, \
                patch.object(flash_usb, 'IMAGE_BYTES', len(payload)), \
                patch.object(flash_usb, 'BLOCK', 1024), \
                patch.object(flash_usb, 'small_file', return_value=sums), \
                patch.object(flash_usb, 'fetch', side_effect=[io.BytesIO(part0), io.BytesIO(part1)]):
            target = Path(td) / 'out.img'
            flash_usb.unpack(release, target, Path(td))
            self.assertEqual(target.read_bytes(), payload)
            self.assertFalse((Path(td) / 'image.xz').exists())

        with tempfile.TemporaryDirectory() as td, \
                patch.object(flash_usb, 'IMAGE_BYTES', len(payload)), \
                patch.object(flash_usb, 'small_file', return_value=sums), \
                patch.object(flash_usb, 'fetch', side_effect=[io.BytesIO(b'X' * len(part0)), io.BytesIO(part1)]):
            with self.assertRaisesRegex(ValueError, 'corrompu'):
                flash_usb.unpack(release, Path(td) / 'out.img', Path(td))

    def test_confirm_flash_requires_all_three_warnings(self):
        disk = flash_usb.Disk('/dev/disk4', 16_000_000_000, 'Lexar USB', ('id',))
        with patch('builtins.input', side_effect=['n']):
            self.assertFalse(flash_usb.confirm_flash(disk, 'tarkin-v0.1.0'))
        with patch('builtins.input', side_effect=['o', 'n']):
            self.assertFalse(flash_usb.confirm_flash(disk, 'tarkin-v0.1.0'))
        with patch('builtins.input', side_effect=['o', 'oui', 'EFFACER']):
            self.assertFalse(flash_usb.confirm_flash(disk, 'tarkin-v0.1.0'))
        with patch('builtins.input', side_effect=['o', 'oui', 'EFFACER /dev/disk4']):
            self.assertTrue(flash_usb.confirm_flash(disk, 'tarkin-v0.1.0'))

    def test_choose_disk_retries_and_filters_small_media(self):
        small = flash_usb.Disk('/dev/disk2', 4_000_000_000, 'Tiny', ('a',))
        good = flash_usb.Disk('/dev/disk4', 16_000_000_000, 'Lexar', ('b',), '1234')
        calls = [[small], [small, good]]
        with patch('builtins.input', side_effect=['', '1']):
            self.assertEqual(flash_usb.choose_disk(lambda: calls.pop(0)), good)
        with patch('builtins.input', return_value='q'):
            self.assertIsNone(flash_usb.choose_disk(lambda: []))

    def test_has_system_mount_nested(self):
        usb = {'path': '/dev/sdb', 'mountpoints': [None], 'children': [
            {'path': '/dev/sdb1', 'mountpoints': ['/media/user/USB']}
        ]}
        sysdisk = {'path': '/dev/sda', 'mountpoints': [None], 'children': [
            {'path': '/dev/sda1', 'mountpoints': [None], 'children': [
                {'path': '/dev/mapper/root', 'mountpoints': ['/']}
            ]}
        ]}
        self.assertFalse(flash_usb.has_system_mount(usb))
        self.assertTrue(flash_usb.has_system_mount(sysdisk))

    def test_flash_unix_verifies_and_ejects_on_darwin(self):
        disk = flash_usb.Disk('/dev/disk4', 16_000_000_000, 'Lexar', ('id',))
        payload = b'Z' * 4096
        digest = hashlib.sha256(payload).hexdigest()

        class FakeProc:
            def __init__(self, data):
                self.stdout = io.BytesIO(data)

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def wait(self):
                return 0

        with tempfile.TemporaryDirectory() as td:
            img = Path(td) / 'tarkin-installer.img'
            img.write_bytes(payload)
            with patch.object(flash_usb, 'IMAGE_BYTES', len(payload)), \
                    patch.object(flash_usb, 'BLOCK', 1024), \
                    patch.object(flash_usb.sys, 'platform', 'darwin'), \
                    patch.object(flash_usb.os, 'geteuid', return_value=0), \
                    patch.object(flash_usb.subprocess, 'run') as run, \
                    patch.object(flash_usb.subprocess, 'Popen', return_value=FakeProc(payload)):
                flash_usb.flash_unix(disk, lambda: [disk], img, digest)
            commands = [call.args[0] for call in run.call_args_list]
            self.assertEqual(commands[0], ['diskutil', 'unmountDisk', '/dev/disk4'])
            self.assertIn('of=/dev/rdisk4', commands[1])
            self.assertEqual(commands[-1], ['diskutil', 'eject', '/dev/disk4'])

            with patch.object(flash_usb, 'IMAGE_BYTES', len(payload)), \
                    patch.object(flash_usb, 'BLOCK', 1024), \
                    patch.object(flash_usb.sys, 'platform', 'darwin'), \
                    patch.object(flash_usb.os, 'geteuid', return_value=0), \
                    patch.object(flash_usb.subprocess, 'run') as run, \
                    patch.object(flash_usb.subprocess, 'Popen', return_value=FakeProc(b'bad')):
                with self.assertRaisesRegex(ValueError, 'incomplète|correspond'):
                    flash_usb.flash_unix(disk, lambda: [disk], img, digest)

    def test_expected_checksum_rejects_bad_format(self):
        release = flash_usb.Release('tarkin-v0.1.0', 'https://example.test/', False, '', (), True)
        good = f"{'a' * 64}  tarkin-installer.img\n".encode('ascii')
        with patch.object(flash_usb, 'small_file', return_value=good):
            self.assertEqual(flash_usb.expected_checksum(release), 'a' * 64)
        with patch.object(flash_usb, 'small_file', return_value=b'oops'):
            with self.assertRaises(ValueError):
                flash_usb.expected_checksum(release)


if __name__ == '__main__':
    unittest.main()
