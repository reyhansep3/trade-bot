#!/bin/zsh
set -e
cd "${0:A:h}"
export TRADING_BOT_HOST=0.0.0.0
if [[ -z "${SSL_CERT_FILE:-}" && -f /etc/ssl/cert.pem ]]; then
  export SSL_CERT_FILE=/etc/ssl/cert.pem
fi
wifi_ip=$(ipconfig getifaddr en0 2>/dev/null || true)
if [[ -n "$wifi_ip" ]]; then
  print "Alamat Wi-Fi komputer: $wifi_ip"
fi
python3 backend/main.py
