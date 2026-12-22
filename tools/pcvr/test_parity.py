"""PC-only review gate tests. No external services or player deployment."""
import copy
import json
import re
import unittest

import parity


class ParityTests(unittest.TestCase):
    def test_changed_portable_paths_fail_loudly(self):
        import flat
        cases = (("scripts/file_listening_memory.gd", "file_listening_%d.json", "memory.json"),
                 ("scripts/photo_preview_cache.gd", ".t3di", ".preview"),
                 ("scripts/diagnostic_log.gd", "user://diagnostics/", "user://log/"))
        for name, old, new in cases:
            with self.subTest(name=name):
                source = parity.source("app/godot/" + name)
                self.assertIn(old, source)
                flat.portable_script(name, source)
                with self.assertRaises(ValueError):
                    flat.portable_script(name, source.replace(old, new))

    def test_current_contract(self):
        state = parity.check()
        for name in ("account_hidden115_active", "media_file_delete", "media_file_delete_status",
                     "media_file_delete_prepare", "media_file_rename_prepare", "media_file_rename",
                     "media_file_copy", "media_file_copy_cancel", "media_file_management_enabled",
                     "media_cloud_search", "media_cloud_search_resolve", "media_dlna_browse",
                     "media_server_playback", "media_smb_connect", "translation_key_load", "translation_key_save",
                     "favorites_vault_open", "favorites_vault_create", "favorites_vault_save", "favorites_vault_begin",
                     "favorites_vault_result", "favorites_vault_lock"):
            self.assertTrue(state["methods"][name].endswith(" direct"), name)

    def test_audit_identifies_every_method_once(self):
        methods = json.loads(parity.source("tools/pcvr/parity.json"))["methods"]
        audit = parity.source("docs/PCVR_BINDINGS.md")
        groups = {int(number): (int(count), status.strip()) for number, count, status in re.findall(
            r"(?m)^\| (\d+) \| [^|]+ \| (\d+) \| ([^|]+) \|", audit)}
        seen = []
        for number, body in re.findall(r'(?s)<a id="api-(\d+)"></a>(.*?)(?=<a id="api-|\Z)', audit):
            count, status = groups.pop(int(number))
            names = re.findall(r"`([a-z][a-z0-9_]+)`", body)
            self.assertEqual(len(names), count, number)
            direct = {name for name in names if methods[name].endswith(" direct")}
            if status == "部分替代":
                # A partial group can contain both replacement paths and exact bridge calls.
                row = next(line for line in audit.splitlines() if line.startswith(f"| {number} |"))
                self.assertSetEqual(direct, set(re.findall(r"`([a-z][a-z0-9_]+)`", row)) & set(names), number)
            else:
                self.assertSetEqual(direct, set(names) if status == "同名入口" else set(), number)
            seen.extend(names)
        self.assertFalse(groups)
        self.assertCountEqual(seen, methods.keys())

    def test_build_inputs_exclude_only_independent_material(self):
        for name in ("README.md", "CHANGELOG.zh-CN.md"):
            self.assertFalse(parity.affects_build(name))
        for name in ("app/pcvr/godot/main.gd", "app/godot/project.godot", "tools/pcvr/stage.py",
                     "docs/PCVR_BINDINGS.md", "tools/source.py", "unknown"):
            self.assertTrue(parity.affects_build(name))

    def test_changed_shared_behavior(self):
        base = {"reviewed_trees": {"app/godot": "one"}, "methods": {"a": "(Int)->Int direct"}}
        next_state = copy.deepcopy(base)
        next_state["methods"]["b"] = "()->Int"
        next_state["reviewed_trees"]["app/godot"] = "two"
        self.assertEqual(parity.differences(base, next_state), ["methods.b", "reviewed_trees.app/godot"])
        self.assertEqual(parity.differences(base, base), [])

    def test_synchronized_declarations_and_signature_drift(self):
        api = parity.api("@UsedByGodot @Synchronized fun media_test(id: Int): String")
        with self.assertRaises(ValueError):
            parity.compare(api, parity.bindings("func media_test() -> int:"))
        with self.assertRaises(ValueError):
            parity.api("@UsedByGodot private fun bad()")

    def test_version_drift(self):
        with self.assertRaises(ValueError):
            parity.versions('config/version="1"', 'version/name="1"\n' * 3, {"entries":[{"version":"2"}]})
        with self.assertRaises(ValueError):
            parity.versions('config/version="1"', 'version/name="2"\n' * 3, {"entries":[{"version":"1"}]})


if __name__ == "__main__":
    unittest.main()
