#!/usr/bin/env bash
# Run the fusion's standalone unit tests (plain swiftc; no XCTest, no Xcode).
# Exit code 0 only when every suite prints ALL PASS.
set -euo pipefail
SRC="$(cd "$(dirname "$0")/../.." && pwd)/src/ios"
T="$SRC/MinisTests/Standalone"
A="$SRC/Agent/Tools"
status=0

run() { # name, test file, sources...
  local name="$1" test_file="$2"; shift 2
  local dir; dir="$(mktemp -d)"
  cp "$test_file" "$dir/main.swift"
  if ! swiftc "$@" "$dir/main.swift" -o "$dir/t" 2>"$dir/errors.log"; then
    echo "$name: COMPILE FAILED"; grep ' error:' "$dir/errors.log" | head -5; status=1; rm -rf "$dir"; return
  fi
  local out n
  out="$("$dir/t" | tail -1)"
  n="$("$dir/t" | grep -c '^ok:' || true)"
  if [ "$out" = "ALL PASS" ]; then
    echo "$name: ALL PASS ($n assertions)"
  else
    echo "$name: FAILED ($out)"; "$dir/t" | grep '^FAIL' | head -5; status=1
  fi
  rm -rf "$dir"
}

run ToolRegistry "$T/ToolRegistryTests.swift" "$A/ToolRegistry.swift"
run PluginKernel "$T/PluginKernelTests.swift" "$A/PluginKernel.swift"
run ToolPlugin    "$T/ToolPluginTests.swift"    "$A/ToolRegistry.swift" "$A/PluginKernel.swift" "$A/ToolPlugin.swift"
run ToolHost      "$T/ToolHostTests.swift"      "$A/ToolRegistry.swift" "$A/PluginKernel.swift" "$A/ToolPlugin.swift" "$A/ToolPolicy.swift" "$A/ToolHost.swift"
run SystemPromptComposer "$T/SystemPromptComposerTests.swift" "$SRC/Agent/Chat/SystemPromptComposer.swift"


run ApprovalQueue "$T/ApprovalQueueTests.swift" "$A/ApprovalQueue.swift"

[ "$status" -eq 0 ] && echo "ALL SUITES PASS" || echo "SOME SUITE FAILED"
exit "$status"
