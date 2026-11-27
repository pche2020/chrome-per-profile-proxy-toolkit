#!/bin/bash
# Legacy filename. Use Install-New-Account.command in the toolkit root instead.
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
exec /bin/bash "$ROOT/Install-New-Account.command" "$@"
