"""Generate src/Type/Instances.luau from the Roblox API dump JSON."""

import argparse
import json
import re
import urllib.request
from collections import defaultdict

JSON_URL = "https://raw.githubusercontent.com/MaximumADHD/Roblox-Client-Tracker/roblox/API-Dump.json"
TARGET_FILE = "src/Type/Instances.luau"

ALLOWED_SECURITY = {"None"}
RESTRICTED_CAPABILITIES = {
    "Plugin",
    "LocalUser",
    "WritePlayer",
    "RobloxScript",
    "RobloxEngine",
    "InternalTest",
    "PluginOrOpenCloud",
    "Assistant",
    "RemoteCommand",
}
LUAU_KEYWORDS = {
    "and",
    "break",
    "do",
    "else",
    "elseif",
    "end",
    "false",
    "for",
    "function",
    "if",
    "in",
    "local",
    "nil",
    "not",
    "or",
    "repeat",
    "return",
    "then",
    "true",
    "until",
    "while",
}
IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def format_key(name):
    if IDENT_RE.match(name) and name not in LUAU_KEYWORDS:
        return name
    return f'[{json.dumps(name)}]'


def fields(names):
    return "".join(f"\t{format_key(name)}: {name},\n" for name in names)


def tag_names(member):
    return {t if isinstance(t, str) else t.get("Name", "") for t in member.get("Tags", [])}


def security_of(member):
    sec = member.get("Security", "None")
    if isinstance(sec, dict):
        return sec.get("Read", "None"), sec.get("Write", "None")
    return sec, sec


def _cap_set(val):
    if not val:
        return set()
    if isinstance(val, str):
        return {val}
    return {c for c in val if isinstance(c, str)}


def capabilities_of(member):
    caps = member.get("Capabilities")
    if isinstance(caps, dict):
        return _cap_set(caps.get("Read")), _cap_set(caps.get("Write"))
    shared = _cap_set(caps)
    return shared, shared


def member_map(restricted, allowed):
    lines = []
    for name in sorted(restricted):
        key = format_key(name)
        if name not in allowed:
            lines.append(f"\t{key}: true,\n")
        else:
            parts = [json.dumps(c) for c in sorted(restricted[name])]
            single = f"\t{key}: {' | '.join(parts)},\n"
            # Visual column width with tab = 4 spaces (matching stylua.toml column_width = 120)
            if len(parts) > 1 and 4 + len(single) - 2 > 120:
                lines.append(f"\t{key}: {parts[0]}\n")
                for part in parts[1:-1]:
                    lines.append(f"\t\t| {part}\n")
                lines.append(f"\t\t| {parts[-1]},\n")
            else:
                lines.append(single)
    return "".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "dump",
        nargs="?",
        help="path to a local API-Dump.json file (default: fetch latest from Roblox-Client-Tracker)",
    )
    args = parser.parse_args()
    if args.dump is not None:
        print(f"Loading API Dump from: {args.dump}")
        with open(args.dump, encoding="utf-8") as f:
            classes = json.load(f)["Classes"]
    else:
        print(f"Fetching API Dump from: {JSON_URL}")
        with urllib.request.urlopen(JSON_URL, timeout=30) as response:
            classes = json.load(response)["Classes"]

    creatable, plugin_only = [], []
    non_writable, writable = defaultdict(set), defaultdict(set)
    unreadable, readable = defaultdict(set), defaultdict(set)
    non_property, callbacks = defaultdict(set), defaultdict(set)
    superclass = {cls["Name"]: cls.get("Superclass") for cls in classes}

    for cls in sorted(classes, key=lambda c: c["Name"]):
        cname = cls["Name"]
        bucket = (
            plugin_only
            if {"NotCreatable", "Service"}.intersection(tag_names(cls))
            else creatable
        )
        bucket.append(cname)

        for member in cls.get("Members", []):
            mtype = member.get("MemberType")
            tags = tag_names(member)
            if "NotScriptable" in tags:
                continue
            rsec, wsec = security_of(member)
            rcaps, wcaps = capabilities_of(member)
            mname = member["Name"]
            if mtype == "Property":
                if (
                    "ReadOnly" in tags
                    or wsec not in ALLOWED_SECURITY
                    or bool(wcaps & RESTRICTED_CAPABILITIES)
                ):
                    non_writable[mname].add(cname)
                else:
                    writable[mname].add(cname)
                if rsec not in ALLOWED_SECURITY or bool(rcaps & RESTRICTED_CAPABILITIES):
                    unreadable[mname].add(cname)
                else:
                    readable[mname].add(cname)
            elif mtype == "Event":
                non_property[mname].add(cname)
                if rsec not in ALLOWED_SECURITY or bool(rcaps & RESTRICTED_CAPABILITIES):
                    non_writable[mname].add(cname)
                else:
                    writable[mname].add(cname)
            elif mtype == "Function":
                non_property[mname].add(cname)
            elif mtype == "Callback":
                non_property[mname].add(cname)
                if (
                    rsec in ALLOWED_SECURITY
                    and wsec in ALLOWED_SECURITY
                    and not (rcaps & RESTRICTED_CAPABILITIES)
                    and not (wcaps & RESTRICTED_CAPABILITIES)
                ):
                    callbacks[mname].add(cname)

    scoped_members = defaultdict(set)
    scoped_classes = set()
    for restricted in (unreadable, non_property):
        for mname, cnames in restricted.items():
            if mname in readable:
                scoped_members[mname] |= cnames
                scoped_classes |= cnames
    class_scopes = defaultdict(set)
    for cname in superclass:
        if cname == "Instance":
            continue
        cur = cname
        while cur and cur != "<<<ROOT>>>":
            if cur in scoped_classes:
                class_scopes[cname].add(cur)
            cur = superclass.get(cur)
    for sc in scoped_classes:
        cur = sc
        while cur and cur != "<<<ROOT>>>" and cur != "Instance":
            class_scopes[cur].add(sc)
            cur = superclass.get(cur)

    content = (
        "--!nocheck\n"
        "-- Generated by .github/scripts/generate_instances.py from the Roblox API dump. Do not edit by hand.\n\n"
        f"export type Creatable = {{\n{fields(creatable)}}}\n\n"
        f"export type Editable = Creatable & {{\n{fields(plugin_only)}}}\n\n"
        f"export type NonWritable = {{\n{member_map(non_writable, writable)}}}\n\n"
        f"export type Unreadable = {{\n{member_map(unreadable, readable)}}}\n\n"
        f"export type NonProperty = {{\n{member_map(non_property, readable)}}}\n\n"
        f"export type Callbacks = {{\n{member_map(callbacks, callbacks)}}}\n\n"
        f"export type ScopedMembers = {{\n{member_map(scoped_members, scoped_members)}}}\n\n"
        f"export type ClassScopes = {{\n{member_map(class_scopes, class_scopes)}}}\n\n"
        "return nil\n"
    )

    with open(TARGET_FILE, "w", encoding="utf-8") as f:
        f.write(content)

    total = len(creatable) + len(plugin_only)
    print(
        f"Wrote {len(creatable)} creatable, {total} editable ({len(plugin_only)} non-creatable/service), "
        f"{len(non_writable)} non-writable, {len(unreadable)} unreadable, "
        f"{len(non_property)} non-property, {len(callbacks)} callback, "
        f"{len(scoped_members)} scoped-member, and {len(class_scopes)} class-scope entries to {TARGET_FILE}"
    )


if __name__ == "__main__":
    main()
