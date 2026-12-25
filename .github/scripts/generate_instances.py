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


def by_class(restricted):
    """Turns `{member: classes}` into `{class: members}`."""
    members = defaultdict(set)
    for name, classes in restricted.items():
        for cname in classes:
            members[cname].add(name)
    return members


def name_list(entries):
    """One string with a `Key=A,B` line per entry.

    Luau converts each type alias that a type function can see again on every editor keystroke. As tables, these lists
    made completion in `Flux.new` several times slower.
    """
    lines = []
    for key in sorted(entries):
        names = sorted(entries[key])
        assert not any("," in name or "\n" in name for name in names), names
        lines.append(f"{key}={','.join(names)}\n")
    # Lute crashes on a type written as a `[[raw string]]`, so each line ends with an escaped newline instead.
    body = "".join(lines).replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\\n")
    return f"'\\\n{body}'"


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
    non_writable = defaultdict(set)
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
                if rsec not in ALLOWED_SECURITY or bool(rcaps & RESTRICTED_CAPABILITIES):
                    unreadable[mname].add(cname)
                else:
                    readable[mname].add(cname)
            elif mtype == "Event":
                non_property[mname].add(cname)
                if rsec not in ALLOWED_SECURITY or bool(rcaps & RESTRICTED_CAPABILITIES):
                    non_writable[mname].add(cname)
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
            # Every instance has these, so using one never narrows the class.
            if mname in readable and not readable[mname] & {"Instance", "Object"}:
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

    never_readable = {name: "*" for name in (*non_property, *unreadable) if name not in readable}

    content = (
        "--!nocheck\n"
        "-- Generated by .github/scripts/generate_instances.py from the Roblox API dump. Do not edit by hand.\n\n"
        f"export type Creatable = {{\n{fields(creatable)}}}\n\n"
        f"export type Editable = Creatable & {{\n{fields(plugin_only)}}}\n\n"
        "-- stylua: ignore start\n"
        f"export type NonWritable = {name_list(by_class(non_writable))}\n\n"
        f"export type Unreadable = {name_list(by_class(unreadable))}\n\n"
        f"export type NonProperty = {name_list(never_readable)}\n\n"
        f"export type Callbacks = {name_list(by_class(callbacks))}\n\n"
        f"export type ScopedMembers = {name_list(scoped_members)}\n\n"
        f"export type ClassScopes = {name_list(class_scopes)}\n\n"
        "-- stylua: ignore end\n\n"
        "return nil\n"
    )

    with open(TARGET_FILE, "w", encoding="utf-8") as f:
        f.write(content)

    total = len(creatable) + len(plugin_only)
    print(
        f"Wrote {len(creatable)} creatable, {total} editable ({len(plugin_only)} non-creatable/service), "
        f"{len(non_writable)} non-writable, {len(unreadable)} unreadable, "
        f"{len(never_readable)} non-property, {len(callbacks)} callback, "
        f"{len(scoped_members)} scoped-member, and {len(class_scopes)} class-scope entries to {TARGET_FILE}"
    )


if __name__ == "__main__":
    main()
