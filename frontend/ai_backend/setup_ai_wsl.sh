#!/bin/bash
# One-time setup for the AI Commander (Step 13). No sudo needed.
# Run it in an Ubuntu (WSL) terminal:
#     bash /mnt/d/surveillance_app/ai_backend/setup_ai_wsl.sh
# It creates ~/ai_env and asks for your Groq API key (free: console.groq.com
# -> API Keys). The key is stored in ~/.config/surveillance/groq_api_key
# (readable only by you). Run it again to replace the key.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
KEY_FILE="$HOME/.config/surveillance/groq_api_key"

echo "== 1/2 Python environment ~/ai_env (FastAPI, Groq SDK)"
python3 -m venv "$HOME/ai_env"
"$HOME/ai_env/bin/pip" install -q --upgrade pip
"$HOME/ai_env/bin/pip" install -q -r "$HERE/requirements.txt"

echo "== 2/2 Groq API key"
if [ -s "$KEY_FILE" ]; then
  read -rp "A key is already saved. Replace it? [y/N] " ans
  [[ "$ans" =~ ^[Yy] ]] || { echo "Keeping the saved key."; SKIP=1; }
fi
if [ -z "$SKIP" ]; then
  read -rsp "Paste your Groq API key (input hidden), then Enter: " KEY; echo
  KEY="$(echo -n "$KEY" | tr -d '[:space:]')"
  if [ -z "$KEY" ]; then echo "No key entered. Typing commands will use keyword matching."; else
    mkdir -p "$(dirname "$KEY_FILE")"
    ( umask 077; printf '%s' "$KEY" > "$KEY_FILE" )
    echo "Saved to $KEY_FILE"
  fi
fi

if [ -s "$KEY_FILE" ]; then
  echo "Checking the key with Groq..."
  cd "$HERE" && "$HOME/ai_env/bin/python" -c '
import ai_server
try:
    print("OK, chat model:", ai_server.chat_model(ai_server.groq_client()))
except Exception as e:
    print("Key check FAILED:", type(e).__name__, str(e)[:200])
'
fi
echo
echo "Done. In the app: Launcher -> AI Commander -> Start, then use the mic button."
