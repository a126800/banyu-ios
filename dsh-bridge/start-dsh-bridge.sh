#!/bin/sh
cd "$(dirname "$0")"
command -v node >/dev/null || { echo "Node.js 22.19+ required: https://nodejs.org"; exit 1; }
command -v dsh >/dev/null || npm i -g @deepseek-ai/dsh
exec node bridge.mjs
