import json
import re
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

    def test_name_list_writes_one_sorted_line_per_class(self):
        out = gen.name_list(gen.by_class({"Size": {"Frame", "Part"}, "Active": {"Frame"}}))
        self.assertEqual(out, "'\\\nFrame=Active,Size\\\nPart=Size\\\n'")

    def _names(self, content, alias):
        """Reads a generated `Class=Member,...` list back into `{class: {members}}`."""
        body = re.search(rf"export type {alias} = '\\\n(.*?)'\n", content, re.S)[1]
        entries = (line.split("=") for line in body.split("\\\n") if line)
        return {key: set(names.split(",")) for key, names in entries}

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
        non_writable, unreadable = self._names(content, "NonWritable"), self._names(content, "Unreadable")

        self.assertEqual(non_writable, {"SurfaceAppearance": {"ColorMapContent", "PluginOnlyProp", "PluginEvent"}})
        self.assertEqual(unreadable["SurfaceAppearance"] & {"ColorMapContent", "PluginOnlyProp", "AlphaMode"}, {"PluginOnlyProp"})
        self.assertIn("PluginOnlyProp", self._names(content, "NonProperty"))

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
        non_writable, unreadable = self._names(content, "NonWritable"), self._names(content, "Unreadable")

        self.assertEqual(
            non_writable,
            {"Workspace": {"StreamingEnabled"}, "Script": {"Source", "InternalStrCap", "TestSignal"}},
        )
        self.assertNotIn("Workspace", unreadable)
        self.assertLessEqual({"Source", "InternalStrCap", "InternalReadOnlyCap"}, unreadable["Script"])


if __name__ == "__main__":
    unittest.main()
