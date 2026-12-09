#!/bin/bash

set -e

# Optional: Import test library bundled with the devcontainer CLI
source dev-container-features-test-lib

# Feature-specific tests
check "node is installed" node --version
check "npm is installed" npm --version
check "mmdc is installed" command -v mmdc
check "mermaid-mmdc wrapper exists" test -f /usr/local/bin/mermaid-mmdc
check "mermaid-mmdc wrapper is executable" test -x /usr/local/bin/mermaid-mmdc
check "mermaid-mmdc wrapper runs as the test user" mermaid-mmdc -- --version
check "mermaiduser exists" id mermaiduser
check "puppeteer config exists" test -f /usr/local/share/mermaid-config/puppeteer-config.json
check "puppeteer config is readable" test -r /usr/local/share/mermaid-config/puppeteer-config.json

# Test mmdc command works
check "mmdc version command works" mmdc --version

# Test the installed wrapper can render a real diagram
MERMAID_TEST_DIR=/tmp/mermaid-render-test
rm -rf "$MERMAID_TEST_DIR"
mkdir -p "$MERMAID_TEST_DIR"
printf 'flowchart TD\n    A[Render start] --> B[Render finish]\n' > "$MERMAID_TEST_DIR/input.mmd"
check "mermaid-mmdc renders SVG" mermaid-mmdc -- -i "$MERMAID_TEST_DIR/input.mmd" -o "$MERMAID_TEST_DIR/output.svg"
check "rendered SVG is non-empty" test -s "$MERMAID_TEST_DIR/output.svg"
check "rendered output contains an SVG element" grep -q '<svg' "$MERMAID_TEST_DIR/output.svg"
check "rendered SVG contains the first diagram label" grep -Fq 'Render start' "$MERMAID_TEST_DIR/output.svg"
check "rendered SVG contains the second diagram label" grep -Fq 'Render finish' "$MERMAID_TEST_DIR/output.svg"

# Report result
reportResults
