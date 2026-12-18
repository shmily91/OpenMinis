#!/usr/bin/env python3
"""Derive the Minis app target's source file list from project.pbxproj (Sources build phase).
Verifies target membership of files and writes the authoritative list."""
import re, sys, json, os

import os
ROOT_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PBX = os.path.join(ROOT_DIR, "src", "ios", "Minis.xcodeproj", "project.pbxproj")
src = open(PBX).read()

objs = {}
for m in re.finditer(r"^\t\t(\w+) /\* (.*?) \*/ = \{(.*?)\};", src, re.S | re.M):
    objs[m.group(1)] = (m.group(2), m.group(3))

def val(body, key):
    m = re.search(r"\b" + key + r" = (\"[^\"]*\"|[^;]+);", body)
    if not m:
        return None
    v = m.group(1).strip()
    if v.startswith('"'):
        return v.strip('"')
    if " /* " in v:  # an object id followed by its /* comment */
        return v.split(" /* ", 1)[0].strip()
    return v

def list_ids(body, key):
    m = re.search(key + r" = \((.*?)\);", body, re.S)
    return re.findall(r"(\w+) /\*", m.group(1)) if m else []

build_files = {i: val(b, "fileRef") for i, (n, b) in objs.items() if val(b, "isa") == "PBXBuildFile"}
refs = {i: val(b, "path") for i, (n, b) in objs.items() if val(b, "isa") == "PBXFileReference"}
groups = {i: (list_ids(b, "children"), val(b, "path"), val(b, "name")) for i, (n, b) in objs.items() if val(b, "isa") == "PBXGroup"}
parent = {}
for gid, (kids, _, _) in groups.items():
    for k in kids:
        parent[k] = gid

def group_path(gid):
    parts = []
    while gid in groups:
        _, p, _ = groups[gid]
        if p:
            parts.append(p)
        gid = parent.get(gid)
    return "/".join(reversed(parts))

# The app target's Sources phase = the one that compiles AIChatViewModel+ConcurrentTools.swift
anchor = next(i for i, fr in build_files.items() if fr and "AIChatViewModel+ConcurrentTools" in (refs.get(fr) or ""))
app_phases = [i for i, (n, b) in objs.items() if val(b, "isa") == "PBXSourcesBuildPhase" and anchor in list_ids(b, "files")]
if len(app_phases) != 1:
    sys.exit(f"expected one app Sources phase, found {len(app_phases)}")

out = []
for bf in list_ids(objs[app_phases[0]][1], "files"):
    fr = build_files.get(bf)
    if not fr or fr not in refs:
        continue
    out.append((group_path(parent.get(fr)) + "/" if parent.get(fr) in groups else "") + refs[fr])
swift = sorted(p for p in out if p.endswith(".swift"))

# Synchronized root groups: every file under them is an implicit target member.
ROOT = os.path.join(ROOT_DIR, "src", "ios", "")
native = [b for n, b in objs.values() if val(b, "isa") == "PBXNativeTarget" and val(b, "name") == "Minis"]
sync = {}
for m in re.finditer(r"^\t\t(\w+) /\* .*? \*/ = \{isa = PBXFileSystemSynchronizedRootGroup;.*?path = ([^;]+);", src, re.M | re.S):
    sync[m.group(1)] = m.group(2).strip().strip('"')
for g in list_ids(native[0], "fileSystemSynchronizedGroups"):
    if g not in sync:
        continue
    up = group_path(parent.get(g))  # the sync group itself is not a PBXGroup: start from its parent
    rel = ((up + "/") if up else "") + sync[g]
    d = os.path.normpath(ROOT + rel)
    for dirpath, _, files in os.walk(d):
        for f in files:
            if f.endswith(".swift"):
                swift.append(os.path.join(dirpath, f).replace(ROOT, ""))
swift = sorted(set(swift))

required = ["Agent/Tools/ToolRegistry.swift", "Agent/Tools/BuiltinTools.swift", "Agent/Tools/PluginKernel.swift",
            "Agent/Tools/ToolPlugin.swift", "Agent/Tools/FusionPlugins.swift", "Agent/Tools/ToolHost.swift", "Agent/Tools/ApprovalQueue.swift", "Agent/Chat/SystemPromptComposer.swift", "Agent/Tools/ToolPolicy.swift", "Agent/Tools/OffloadToolPolicy.swift"]
forbidden = ["ToolRegistryTests.swift", "PluginKernelTests.swift", "ToolPluginTests.swift"]

print("app Sources phase:", len(out), "files,", len(swift), "swift")
for r in required:
    print(("OK   " if r in swift else "MISSING ") + r)
bad = [f for f in forbidden for p in swift if p.endswith(f)]
print("test scripts in app target:", bad or "none")
print("FileProvider/* in app target:", sum("FileProvider/" in p for p in swift), "| WebApp/* in app target:", sum("WebApp/" in p for p in swift))
if len(sys.argv) > 1:
    json.dump([ROOT + p for p in swift], open(sys.argv[1], "w"))
    print("wrote", sys.argv[1])
