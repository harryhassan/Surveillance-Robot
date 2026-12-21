#!/bin/bash
# One-time setup for the analytics database (Step 12).
# Run it in an Ubuntu (WSL) terminal; it asks for your Ubuntu password:
#     bash /mnt/d/surveillance_app/backend/setup_wsl.sh
# Safe to run again. Afterwards start "Analytics API" in the app's Launcher.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "== 1/3 Installing PostgreSQL"
sudo apt-get update -qq
sudo apt-get install -y postgresql
sudo systemctl enable --now postgresql   # starts with WSL from now on

echo "== 2/3 Creating database 'surveillance' (user surveillance / surveillance)"
sudo -u postgres psql -q -v ON_ERROR_STOP=1 <<'SQL'
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'surveillance') THEN
    CREATE ROLE surveillance LOGIN PASSWORD 'surveillance';
  END IF;
END $$;
SQL
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = 'surveillance'" | grep -q 1; then
  sudo -u postgres createdb -O surveillance surveillance
fi

echo "== 3/3 Python environment ~/db_env (FastAPI, psycopg2)"
python3 -m venv "$HOME/db_env"
"$HOME/db_env/bin/pip" install -q --upgrade pip
"$HOME/db_env/bin/pip" install -q -r "$HERE/requirements.txt"

cd "$HERE" && "$HOME/db_env/bin/python" setup_local_db.py
echo
echo "Done. In the app: Launcher -> Analytics API -> Start, then open the Database section."
