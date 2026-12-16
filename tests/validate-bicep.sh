#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -f "$tmpdir/az" "$tmpdir/output"; rmdir "$tmpdir"' EXIT

cat >"$tmpdir/az" <<'EOF'
#!/bin/bash
case "$1 $2" in
  'version --query') echo 'test' ;;
  'bicep version') echo 'Bicep CLI version test' ;;
  'bicep build')
    if [ "$BICEP_BUILD_FAIL" = true ]; then
      echo 'Error BCP192: Unable to restore module' >&2
      exit 1
    fi
    ;;
  'account show') exit 1 ;;
esac
EOF
chmod +x "$tmpdir/az"
export PATH="$tmpdir:$PATH"

if BICEP_BUILD_FAIL=true ./validate.sh >"$tmpdir/output" 2>&1; then
  echo 'Expected module restore failures to fail validation' >&2
  exit 1
fi
grep -q 'Bicep template validation failed' "$tmpdir/output"

BICEP_BUILD_FAIL=false ./validate.sh >"$tmpdir/output" 2>&1
grep -q 'Bicep template validation passed' "$tmpdir/output"
grep -q 'No linter warnings found' "$tmpdir/output"
