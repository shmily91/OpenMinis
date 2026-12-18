#!/usr/bin/env python3
"""Mechanical equivalence check: old switch case bodies vs new handler bodies."""
import os, re, subprocess, sys
ROOT_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
BASE = "91901db"  # upstream commit the fusion branch starts from

PATH = "src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift"
OLD = subprocess.run(["git", "show", f"{BASE}:{PATH}"], capture_output=True, text=True, cwd=ROOT_DIR).stdout.splitlines()
NEW = open(os.path.join(ROOT_DIR, PATH)).read().splitlines()

TOOLS = [("shell_execute", "ShellExecute"), ("file_read", "FileRead"), ("file_write", "FileWrite"),
         ("file_edit", "FileEdit"), ("browser_use", "BrowserUse"), ("read_image", "ReadImage"),
         ("memory_write", "MemoryWrite"), ("memory_get", "MemoryGet")]

def case_body(lines, name):
    start = None
    for i, l in enumerate(lines):
        if l == f'        case "{name}":':
            start = i + 1; break
    if start is None: return None
    out = []
    for l in lines[start:]:
        if re.match(r'^        (case |default:)', l) or l == '        }':
            break
        out.append(l)
    return out

def handler_body(lines, fn):
    start = None
    for i, l in enumerate(lines):
        if l.strip().startswith(f"func handle{fn}(_ req: ToolExecRequest)"):
            start = i + 1; break
    if start is None: return None
    out = []
    for l in lines[start:]:
        if l == '    }': break
        out.append(l)
    return out

def norm_case(lines):
    return [l.strip() for l in lines if l.strip()]

PRESET = {'var toolOutput = ""', 'var toolOutput = "" ', 'var toolSuccess = false', 'var toolImageData: Data? = nil',
          'var toolImageMimeType: String? = nil', 'var toolImageLinuxPath: String? = nil',
          'var toolPageURL: String? = nil', 'var cancelledHere = false',
          'let blockIdx = tu.blockIdx'}
RET_EARLY = re.compile(r'^return \(toolOutput, toolSuccess, nil, nil, nil, nil, false\)$')
RET_FINAL = re.compile(r'^return \(toolOutput, toolSuccess, toolImageData, toolImageMimeType, toolImageLinuxPath, toolPageURL, cancelledHere\)$')
RET_CANCEL = re.compile(r'^return \(toolOutput, toolSuccess, nil, nil, nil, nil, true\)$')

def norm_handler(lines):
    out = []
    for l in lines:
        s = l.strip()
        s = s.replace("req.policy.checkOffload(", "OffloadPermissionManager.shared.checkPermission(")
        s = s.replace("command: offloadCmd, sessionId: self.sessionId, fullCommand: command", "for: offloadCmd, sessionId: self.sessionId, fullCommand: command")
        if 'req.' in s and s.startswith('let ') and s.endswith('req.' + s.split('req.')[1]):
            continue  # unpack preamble: let x = req.x
        if s in PRESET: continue
        if RET_EARLY.match(s): s = 'break'
        elif RET_FINAL.match(s): continue
        elif RET_CANCEL.match(s): s = 'cancelledHere = true; break'
        out.append(s)
    return [x for x in out if x]

total_diff = 0
for name, fn in TOOLS:
    old = norm_case(case_body(OLD, name) or [])
    new = norm_handler(handler_body(NEW, fn) or [])
    # LCS-free quick diff: lines in old missing from new / vice versa
    import difflib
    diff = [d for d in difflib.unified_diff(old, new, lineterm='', n=0) if d.startswith(('+', '-')) and not d.startswith(('+++', '---'))]
    total_diff += len(diff)
    print(f"== {name}: old {len(old)} lines, new {len(new)} lines, diff {len(diff)}")
    for d in diff[:12]: print("   ", d[:150])
print(f"TOTAL DIFF LINES: {total_diff}")
