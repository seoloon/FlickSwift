#!/bin/sh
set -e
cd "$(dirname "$0")/.."
# Read .env.local line by line (KEY=value, optional matching quotes) instead of
# sourcing it: a value with a space but no quotes would be run as a command.
if [ -f .env.local ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|'#'*) continue ;;
      *=*) ;;
      *) continue ;;
    esac
    key=${line%%=*}
    value=${line#*=}
    case "$value" in
      \"*\") value=${value#\"}; value=${value%\"} ;;
      \'*\') value=${value#\'}; value=${value%\'} ;;
    esac
    export "$key=$value"
  done < .env.local
fi
exec swift test --package-path Packages/FlickKit "$@"
