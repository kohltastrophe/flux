import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import generate_instances as gen


class GenerateInstancesTests(unittest.TestCase):
    def test_object_form_class_tags_do_not_raise(self):
        dump = {
            "Classes": [
                {
                    "Name": "Frame",
                    "Tags": [{"PreferredDescriptorName": "GuiFrame", "ThreadSafety": "Safe"}],
                    "Members": [
                        {
                            "MemberType": "Property",
                            "Name": "Visible",
                            "Security": {"Read": "None", "Write": "None"},
                            "Tags": [],
                        }
                    ],
                },
                {
                    "Name": "CustomService",
                    "Tags": [{"Name": "Service"}, {"PreferredDescriptorName": "Svc"}],
                    "Members": [],
                },
                {
                    "Name": "AbstractBase",
                    "Tags": ["NotCreatable", {"ThreadSafety": "ReadSafe"}],
                    "Members": [],
                },
            ]
        }
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            dump_path = tmp_path / "dump.json"
            out_path = tmp_path / "Instances.luau"
            dump_path.write_text(json.dumps(dump), encoding="utf-8")

            with (
                patch.object(gen, "TARGET_FILE", str(out_path)),
                patch.object(sys, "argv", ["generate_instances.py", str(dump_path)]),
            ):
                gen.main()

            content = out_path.read_text(encoding="utf-8")
            creatable_section, editable_section = content.split("export type Editable = ", 1)
            self.assertIn("\tFrame: Frame,\n", creatable_section)
            self.assertNotIn("CustomService", creatable_section)
            self.assertNotIn("AbstractBase", creatable_section)
            self.assertIn("\tCustomService: CustomService,\n", editable_section)
            self.assertIn("\tAbstractBase: AbstractBase,\n", editable_section)

    def test_member_map_does_not_duplicate_single_long_entry(self):
        long_prop = "VeryLongPropertyName" + "X" * 60
        long_cls = "VeryLongClassName" + "Y" * 60
        out = gen.member_map({long_prop: {long_cls}}, {long_prop: {"OtherClass"}})
        self.assertEqual(out, f'\t{long_prop}: "{long_cls}",\n')

        multi = gen.member_map({long_prop: {long_cls, "AnotherVeryLongClassName"}}, {long_prop: {"OtherClass"}})
        self.assertEqual(
            multi,
            f'\t{long_prop}: "AnotherVeryLongClassName"\n\t\t| "{long_cls}",\n',
        )

    def _run_dump(self, dump):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            dump_path = tmp_path / "dump.json"
            out_path = tmp_path / "Instances.luau"
            dump_path.write_text(json.dumps(dump), encoding="utf-8")

            with (
                patch.object(gen, "TARGET_FILE", str(out_path)),
                patch.object(sys, "argv", ["generate_instances.py", str(dump_path)]),
            ):
                gen.main()

            return out_path.read_text(encoding="utf-8")

    def test_rejects_plugin_security_and_allows_none(self):
        dump = {
            "Classes": [
                {
                    "Name": "SurfaceAppearance",
                    "Tags": [],
                    "Members": [
                        {
                            "MemberType": "Property",
                            "Name": "ColorMapContent",
                            "Security": {"Read": "None", "Write": "PluginSecurity"},
                            "Capabilities": {"Read": ["Basic"]},
                            "Tags": [],
                        },
                        {
                            "MemberType": "Property",
                            "Name": "PluginOnlyProp",
                            "Security": "PluginSecurity",
                            "Tags": [],
                        },
                        {
                            "MemberType": "Property",
                            "Name": "AlphaMode",
                            "Security": {"Read": "None", "Write": "None"},
                            "Capabilities": {"Read": ["Basic"], "Write": ["Basic"]},
                            "Tags": [],
                        },
                        {
                            "MemberType": "Event",
                            "Name": "PluginEvent",
                            "Security": "PluginSecurity",
                            "Tags": [],
                        },
                        {
                            "MemberType": "Event",
                            "Name": "GameplayEvent",
                            "Security": "None",
                            "Capabilities": ["Basic"],
                            "Tags": [],
                        },
                    ],
                }
            ]
        }
        content = self._run_dump(dump)
        non_writable_section = content.split("export type NonWritable = ", 1)[1].split("export type Unreadable = ", 1)[0]
        unreadable_section = content.split("export type Unreadable = ", 1)[1]

        self.assertIn("\tColorMapContent: true,\n", non_writable_section)
        self.assertNotIn("ColorMapContent", unreadable_section)
        self.assertIn("\tPluginOnlyProp: true,\n", non_writable_section)
        self.assertIn("\tPluginOnlyProp: true,\n", unreadable_section)
        self.assertIn("\tPluginEvent: true,\n", non_writable_section)
        self.assertNotIn("AlphaMode", non_writable_section)
        self.assertNotIn("AlphaMode", unreadable_section)
        self.assertNotIn("GameplayEvent", non_writable_section)

    def test_rejects_restricted_capabilities_for_read_write_and_events(self):
        dump = {
            "Classes": [
                {
                    "Name": "Workspace",
                    "Tags": ["Service"],
                    "Members": [
                        {
                            "MemberType": "Property",
                            "Name": "StreamingEnabled",
                            "Security": {"Read": "None", "Write": "None"},
                            "Capabilities": {"Write": ["PluginOrOpenCloud"]},
                            "Tags": [],
                        },
                        {
                            "MemberType": "Property",
                            "Name": "Gravity",
                            "Security": {"Read": "None", "Write": "None"},
                            "Capabilities": {"Read": ["Basic"], "Write": ["Basic", "Physics"]},
                            "Tags": [],
                        },
                    ],
                },
                {
                    "Name": "Script",
                    "Tags": [],
                    "Members": [
                        {
                            "MemberType": "Property",
                            "Name": "Source",
                            "Security": {"Read": "None", "Write": "None"},
                            "Capabilities": {
                                "Read": ["PluginOrOpenCloud"],
                                "Write": ["PluginOrOpenCloud"],
                            },
                            "Tags": [],
                        },
                        {
                            "MemberType": "Property",
                            "Name": "InternalStrCap",
                            "Security": "None",
                            "Capabilities": "InternalTest",
                            "Tags": [],
                        },
                        {
                            "MemberType": "Property",
                            "Name": "InternalReadOnlyCap",
                            "Security": {"Read": "None", "Write": "None"},
                            "Capabilities": {"Read": ["Audio", "InternalTest"], "Write": "Basic"},
                            "Tags": [],
                        },
                        {
                            "MemberType": "Event",
                            "Name": "TestSignal",
                            "Security": "None",
                            "Capabilities": ["Basic", "InternalTest"],
                            "Tags": [],
                        },
                    ],
                },
            ]
        }
        content = self._run_dump(dump)
        non_writable_section = content.split("export type NonWritable = ", 1)[1].split("export type Unreadable = ", 1)[0]
        unreadable_section = content.split("export type Unreadable = ", 1)[1]

        self.assertIn("\tStreamingEnabled: true,\n", non_writable_section)
        self.assertNotIn("StreamingEnabled", unreadable_section)
        self.assertIn("\tSource: true,\n", non_writable_section)
        self.assertIn("\tSource: true,\n", unreadable_section)
        self.assertIn("\tInternalStrCap: true,\n", non_writable_section)
        self.assertIn("\tInternalStrCap: true,\n", unreadable_section)
        self.assertNotIn("InternalReadOnlyCap", non_writable_section)
        self.assertIn("\tInternalReadOnlyCap: true,\n", unreadable_section)
        self.assertIn("\tTestSignal: true,\n", non_writable_section)
        self.assertNotIn("Gravity", non_writable_section)
        self.assertNotIn("Gravity", unreadable_section)


if __name__ == "__main__":
    unittest.main()
