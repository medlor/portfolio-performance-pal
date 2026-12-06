#!/usr/bin/env python3
"""Focused updater unit checks that need no release server or build."""
import importlib.util
import json
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('pp_pal_update', ROOT / 'tools/update.py')
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)


class RecentReleaseCheck(unittest.TestCase):
    ACTIVE = {'identity': '0.90.0-aaaaaaaaaaaa', 'wrapper': {'revision': 'a' * 40}, 'upstream': {'revision': 'b' * 40}}

    def test_model_version_is_read_from_the_client_header(self):
        self.assertEqual(update.model_version(b'<?xml version="1.0"?>\n<client id="1">\n  <version>70</version>'), 70)
        self.assertIsNone(update.model_version(b'PK\x03\x04 binary portfolio'))

    def test_recent_check_is_reused_only_for_covered_models_and_pairs(self):
        with tempfile.TemporaryDirectory() as temporary:
            state = pathlib.Path(temporary)
            self.assertIsNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 70))
            update.record_release_check(state, self.ACTIVE, 'c' * 64, 70)
            self.assertIsNotNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 70))
            self.assertIsNotNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 69))
            self.assertIsNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 71), 'newer model reused')
            self.assertIsNone(update.recent_release_check(state, self.ACTIVE, 'd' * 64, 70), 'changed suite reused')
            self.assertIsNone(update.recent_release_check(state, dict(self.ACTIVE, identity='other-bbbbbbbbbbbb'), 'c' * 64, 70))
            self.assertIsNone(update.recent_release_check(state, None, 'c' * 64, 70))
            self.assertIsNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, None), 'unreadable model reused')
            # A lower model version never lowers the recorded coverage of the same pair.
            update.record_release_check(state, self.ACTIVE, 'c' * 64, 69)
            self.assertIsNotNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 70))

    def test_outdated_or_future_check_is_not_reused(self):
        with tempfile.TemporaryDirectory() as temporary:
            state = pathlib.Path(temporary)
            update.record_release_check(state, self.ACTIVE, 'c' * 64, 70)
            path = state / 'release-check.json'
            data = json.loads(path.read_text())
            for checked in ('2000-01-01T00:00:00+00:00', '2999-01-01T00:00:00+00:00', 'garbage'):
                path.write_text(json.dumps(dict(data, checkedAt=checked)))
                self.assertIsNone(update.recent_release_check(state, self.ACTIVE, 'c' * 64, 70), checked)


class BuildRuntimeReuse(unittest.TestCase):
    def test_mismatched_existing_runtime_is_refused_not_deleted(self):
        # The existing directory may be the active runtime; a failed rebuild must not leave no engine.
        with tempfile.TemporaryDirectory() as temporary:
            state = pathlib.Path(temporary)
            package = state / 'package'
            (package / 'runtime').mkdir(parents=True)
            (package / 'runtime/release-package.json').write_text(json.dumps({'upstream': {'tag': '0.88.0'}}))
            revision = 'a' * 40
            existing = state / 'runtimes' / ('0.88.0-' + revision[:12])
            (existing / 'jdk/bin').mkdir(parents=True)
            (existing / 'jdk/bin/java').write_text('')
            (existing / 'runtime.json').write_text(json.dumps({
                'schema': 1, 'identity': existing.name, 'wrapperRevision': revision, 'upstreamRevision': 'b' * 40,
                'upstreamRelease': '0.88.0', 'xmlModel': '70', 'jdk': 'Temurin-21.0.11+10', 'platform': 'linux/amd64',
                'inputs': {'sourceSha256': '1' * 64, 'releaseSha256': '2' * 64, 'jdkSha256': '3' * 64}}))
            digests = {'sourceSha256': '4' * 64, 'releaseSha256': '2' * 64, 'jdkSha256': '3' * 64}
            with self.assertRaisesRegex(update.UpdateError, 'different inputs'):
                update.build_runtime(package, state / 'inputs', revision, state, digests)
            self.assertTrue((existing / 'runtime.json').is_file(), 'Existing runtime was deleted')

    def test_matching_existing_runtime_is_reused(self):
        with tempfile.TemporaryDirectory() as temporary:
            state = pathlib.Path(temporary)
            package = state / 'package'
            (package / 'runtime').mkdir(parents=True)
            (package / 'runtime/release-package.json').write_text(json.dumps({'upstream': {'tag': '0.88.0'}}))
            revision = 'a' * 40
            digests = {'sourceSha256': '1' * 64, 'releaseSha256': '2' * 64, 'jdkSha256': '3' * 64}
            existing = state / 'runtimes' / ('0.88.0-' + revision[:12])
            (existing / 'jdk/bin').mkdir(parents=True)
            (existing / 'jdk/bin/java').write_text('')
            (existing / 'runtime.json').write_text(json.dumps({
                'schema': 1, 'identity': existing.name, 'wrapperRevision': revision, 'upstreamRevision': 'b' * 40,
                'upstreamRelease': '0.88.0', 'xmlModel': '70', 'jdk': 'Temurin-21.0.11+10', 'platform': 'linux/amd64',
                'inputs': digests}))
            self.assertEqual(update.build_runtime(package, state / 'inputs', revision, state, digests), existing)


class WrapperTagRule(unittest.TestCase):
    def test_wrapper_tag_must_equal_the_supported_upstream_tag(self):
        # The wrapper's release tag equals the Portfolio Performance tag it supports;
        # later wrapper fixes for the same PP release add -<n>.
        for tag, upstream, expected in (('0.88.0', '0.88.0', True), ('0.88.0-2', '0.88.0', True),
                                        ('0.88.0-12', '0.88.0', True), ('v0.88.0', '0.88.0', False),
                                        ('0.88.1', '0.88.0', False), ('0.88.0-rc1', '0.88.0', False),
                                        ('0.88.0-0', '0.88.0', False), ('0.88.0.1', '0.88.0', False),
                                        ('0.88.0-', '0.88.0', False), ('v0.1.0', '0.88.0', False)):
            self.assertIs(update.wrapper_tag_matches(tag, upstream), expected, (tag, upstream))


if __name__ == '__main__':
    unittest.main()
