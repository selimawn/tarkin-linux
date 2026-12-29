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
