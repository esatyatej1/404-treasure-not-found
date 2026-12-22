#!/usr/bin/env bash
# Start The Gilded Key backend (FastAPI) on port 8000.
set -e
cd "$(dirname "$0")"
if [ ! -d .venv ]; then
  python3 -m venv .venv
fi
.venv/bin/pip install -q -r requirements.txt
exec .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
