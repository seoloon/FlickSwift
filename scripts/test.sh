#!/bin/sh
set -e
cd "$(dirname "$0")/.."
if [ -f .env.local ]; then
  set -a; . ./.env.local; set +a
fi
exec swift test --package-path Packages/FlickKit "$@"
