from contextlib import ExitStack
import hashlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import releases


class ReleaseTests(unittest.TestCase):
    def test_latest_reads_known_assets(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td) / 'repo'
            repo.write_text('example/tarkin-linux\n')
            manifest = {
                'tag_name': 'tarkin-v1.2',
                'assets': [{'name': name} for name in releases.ASSETS],
            }
            profiles = Path(__file__).resolve().parents[1] / 'distributions.json'
            with patch.object(releases, 'REPO_FILE', repo), patch.object(
                    releases, 'fetch', side_effect=[
                        json.dumps(manifest).encode(), b'6.6.147-tarkin-diag', profiles.read_bytes()
                    ]) as fetch:
                tag, version, lines, downloads = releases.latest()
            self.assertEqual((tag, version), ('tarkin-v1.2', '6.6.147-tarkin-diag'))
            self.assertEqual(len(lines), 3)
            self.assertTrue(downloads.endswith('/releases/download/tarkin-v1.2'))
            self.assertEqual(fetch.call_args_list[0].args[0],
                             'https://api.github.com/repos/example/tarkin-linux/releases/latest')

    def test_download_only_keeps_verified_archive(self):
        class Response(io.BytesIO):
            headers = {'Content-Length': '3'}

        with tempfile.TemporaryDirectory() as td, patch.object(releases, 'DOWNLOADS', Path(td)):
            name = 'tarkin-distributions.tar.xz'
            base = 'https://github.com/example/tarkin-linux/releases/download/tarkin-v1'
            manifest = f"{hashlib.sha256(b'abc').hexdigest()}  {name}\n".encode()
            with patch.object(releases, 'fetch', return_value=manifest), patch.object(
                    releases, 'urlopen', side_effect=[Response(b'bad'), Response(b'abc')]):
                with self.assertRaisesRegex(ValueError, 'Empreinte'):
                    releases.download(base, name, lambda *_: None)
                self.assertEqual(list(Path(td).iterdir()), [])
                result = releases.download(base, name, lambda *_: None)
            self.assertEqual(result.read_bytes(), b'abc')

    def test_repo_cannot_change_host(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td) / 'repo'
            repo.write_text('https://example.org/repo')
            with patch.object(releases, 'REPO_FILE', repo), patch.object(releases, 'fetch') as fetch:
                with self.assertRaises(ValueError):
                    releases.latest()
                fetch.assert_not_called()

    def test_newer_checks_target_profile_and_numeric_versions(self):
        tag = 'tarkin-v1.10.0'
        api = {'tag_name': tag, 'assets': [{'name': name} for name in
               ['tarkin-install.json', 'tarkin-emmc-kernel.bin', 'ubuntu.zst']]}
        profile = {'kernel': '6.6.148-tarkin', 'bytes': 3, 'raw': '1'*64,
                   'packed_bytes': 3, 'packed_sha256': '2'*64}
        data = {'schema': 1, 'target': 'tarkin-4101-arm64', 'tag': tag, 'kernel': profile['kernel'],
                'profiles': {'ubuntu': profile}, 'kernel_bytes': 3, 'kernel_sha256': '3'*64}
        with tempfile.TemporaryDirectory() as td, patch.object(releases, 'REPO_FILE', Path(td)/'missing'):
            def stub():
                return patch.object(releases, 'fetch',
                       side_effect=[json.dumps(api).encode(), json.dumps(data).encode()])
            with stub() as fetch:
                update = releases.newer('ubuntu', '6.6.147-tarkin', 'tarkin-v1.9.9')
                self.assertEqual(update.tag, tag)
                self.assertIn('selimawn/tarkin-linux', fetch.call_args_list[0].args[0])
            with stub():
                self.assertIsNone(releases.newer('ubuntu', '6.6.149-tarkin', 'tarkin-v1.9.9'))
            with stub():
                self.assertIsNone(releases.newer('ubuntu', '6.6.147-tarkin', 'tarkin-v1.10.0'))
            with stub():
                self.assertIsNotNone(releases.newer('ubuntu', '6.6.148-tarkin', 'tarkin-v1.10.0-alpha.1'))
            profile['kernel'] = '6.6.147-tarkin'
            with stub(), self.assertRaisesRegex(ValueError, 'correspondent'):
                releases.newer('ubuntu', '6.6.147-tarkin', 'tarkin-v1.9.9')

    def test_stage_downloads_the_pair_and_removes_it_on_exit(self):
        data = b'abc'
        digest = hashlib.sha256(data).hexdigest()
        update = releases.InstallUpdate('tarkin-v1.0.0', '6.6.147-tarkin',
                 'https://github.com/example/tarkin/releases/download/tarkin-v1.0.0',
                 'debian', 3, digest, 100, '1'*64, 3, digest)
        with tempfile.TemporaryDirectory() as td, patch.object(releases, 'DOWNLOADS', Path(td)):
            with ExitStack() as stack, patch.object(releases, 'urlopen', side_effect=[io.BytesIO(data), io.BytesIO(data)]) as http:
                files = releases.stage(update, stack, lambda *_: None)
                self.assertEqual(files.kernel.read_bytes(), data)
                self.assertEqual(files.root.read_bytes(), data)
                self.assertTrue(http.call_args_list[1].args[0].full_url.endswith('/debian.zst'))
            self.assertEqual(list(Path(td).iterdir()), [])
