set shell := ["pwsh", "-NoLogo", "-NoProfile", "-NonInteractive", "-Command"]

default:
    @just --list

# Quick local static gate without Flutter or Dart tests
gate-quick:
    python -B -X utf8 scripts/verify_local_gate.py --mode quick --skip-flutter-tests

# Full local verification gate
gate:
    python -B -X utf8 scripts/verify_local_gate.py --mode full

# Fast Android/Kotlin local tests
android-fast:
    python -B -X utf8 scripts/run_android_tests.py --local-fast

# Lint repo Python scripts with Ruff
py-lint:
    ruff check scripts

# Strict Ruff audit (includes bugbear/pyupgrade/simplify hints)
py-audit:
    ruff check --select E,F,W,B,UP,SIM --ignore E501 scripts

# Type-check repo Python scripts with ty
py-type:
    ty check

# Run Python script unit tests
py-test:
    python -B -X utf8 -m unittest discover -s scripts -p "test_*.py"

# Repository safety check (includes gitleaks on staged changes)
safety:
    python -B -X utf8 scripts/check_repo_safety.py --staged

# Docs freshness & governance checks
docs-check:
    python -B -X utf8 scripts/check_docs_freshness.py
    python -B -X utf8 scripts/check_governance_ratchets.py

# Count codebase LOC with tokei
loc:
    tokei --exclude references --exclude artifacts --exclude .archify --exclude .ai
