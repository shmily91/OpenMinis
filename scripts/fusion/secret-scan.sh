#!/usr/bin/env bash
# Scan the added lines of a commit range for secrets and sensitive local identifiers.
# Prints file, line number and the rule that matched. Never prints the matched text.
#
# Usage: bash scripts/fusion/secret-scan.sh [range]     default range: 91901db..HEAD
# Exit code: 0 = clean, 1 = hits, 2 = usage error.
set -euo pipefail
RANGE="${1:-91901db..HEAD}"
git diff "${RANGE}" --unified=0 -- . ':(exclude)*.lock' ':(exclude)scripts/fusion/secret-scan.sh' | python3 -c '
import re, sys
rules = {
    "token-prefix": re.compile(r"\b(sk-[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_\-]{30,})"),
    "jwt-or-key-block": re.compile(r"(-----BEGIN [A-Z ]*PRIVATE KEY|eyJ[A-Za-z0-9_\-]{20,}\.[A-Za-z0-9_\-]{20,}\.)"),
    "credential-assignment": re.compile(r"(?i)(api[_-]?key|secret|passw(or)?d|token|credential)[a-z_]*\s*[:=]\s*[\"\x27][^\"\x27\s]{8,}[\"\x27]"),
    "key-file-reference": re.compile(r"\.(p12|mobileprovision|pem|pfx)\b"),
    "local-credential-dir": re.compile(r"(\.ios-signer|\.cdtk/pairing|id_rsa|\.netrc|\.aws/credentials)"),
    "url-with-password": re.compile(r"[a-z]+://[^/\s:@]+:[^/\s@]+@"),
}
hits, path, newline = [], None, 0
for line in sys.stdin:
    if line.startswith("+++ b/"):
        path = line[6:].strip()
    elif line.startswith("@@"):
        newline = int(re.search(r"\+(\d+)", line).group(1))
    elif line.startswith("+"):
        for name, rx in rules.items():
            if rx.search(line[1:]):
                hits.append(f"{path}:{newline}: {name}")
        newline += 1
    elif not line.startswith(("-", "\\")):
        newline += 1
for h in hits:
    print("HIT", h)
print(f"secret-scan: {len(hits)} hit(s)")
sys.exit(1 if hits else 0)
'
