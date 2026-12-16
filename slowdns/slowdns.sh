#!/bin/bash
BORNEO_ASSET_BASE=${BORNEO_ASSET_BASE:-https://raw.githubusercontent.com/lapakheru/borneo/refs/heads/main/}
BGreen='\e[1;32m'
BYellow='\e[1;33m'
BRed='\e[1;31m'
NC='\e[0m'

# 1. Bersihkan Konfigurasi Lama (Antisipasi Re-install)
iptables -t nat -F PREROUTING
iptables -D INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null
rm -f /root/nsdomain

# 2. Logika Sinkronisasi Variabel Bot
# Menangkap variabel AUTO_NS yang dikirim bot melalui SSH wrapper
if [[ -n "$AUTO_NS" ]]; then
    NS_DOMAIN=$(echo "$AUTO_NS" | tr -d '[:space:]')
    echo -e "${BGreen} [BOT MODE] NS Domain Diterima: $NS_DOMAIN ${NC}"
else
    # Jika dijalankan manual (bukan via bot)
    echo -e "${BYellow} [!] Warning: Variabel Bot tidak terdeteksi.${NC}"
    read -rp " Masukkan Subdomain NS: " manual_ns
    NS_DOMAIN=${manual_ns:-"ns.hokage.web.id"}
fi

echo "$NS_DOMAIN" > /root/nsdomain

# 3. Pengaturan Jaringan (Port 53 & 5300)
iptables -I INPUT -p udp --dport 5300 -j ACCEPT
iptables -t nat -I PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
netfilter-persistent save >/dev/null 2>&1

# 4. Instalasi Dependencies
apt update -y
apt install -y python3 python3-dnslib net-tools dnsutils curl wget git dos2unix lsof >/dev/null 2>&1

# Mematikan systemd-resolved agar port 53 bebas (Penting untuk Ubuntu)
if systemctl is-active --quiet systemd-resolved; then
    systemctl stop systemd-resolved
    systemctl disable systemd-resolved
fi

# 🛡️ FIX: Menghindari VPS kehilangan koneksi DNS (Tidak bisa resolve hostnames)
rm -f /etc/resolv.conf
echo "nameserver 8.8.8.8" > /etc/resolv.conf
echo "nameserver 1.1.1.1" >> /etc/resolv.conf

# 5. Konfigurasi Binary SlowDNS
install -d -m 0755 -o root -g root /etc/slowdns || exit 1

REPO="${BORNEO_ASSET_BASE}slowdns"
wget -q -O /etc/slowdns/sldns-server "${REPO}/sldns-server" &&
wget -q -O /etc/slowdns/sldns-client "${REPO}/sldns-client" &&
chmod 0755 /etc/slowdns/sldns-server /etc/slowdns/sldns-client || exit 1
if [[ ! -s /etc/slowdns/server.key || ! -s /etc/slowdns/server.pub ]]; then
    (
        umask 077
        tmp=$(mktemp -d /etc/slowdns/.keys.XXXXXX) || exit 1
        trap 'rm -rf -- "$tmp"' EXIT
        /etc/slowdns/sldns-server -gen-key -privkey-file "$tmp/server.key" -pubkey-file "$tmp/server.pub" &&
            [[ -s $tmp/server.key && -s $tmp/server.pub ]] &&
            install -m 0644 "$tmp/server.pub" /etc/slowdns/server.pub &&
            install -m 0600 "$tmp/server.key" /etc/slowdns/server.key
    ) || exit 1
fi
chmod 0600 /etc/slowdns/server.key && chmod 0644 /etc/slowdns/server.pub || exit 1

# 6. Pembuatan Systemd Service (Premium & Stabil)
# Server Service
cat > /etc/systemd/system/server-sldns.service << END
[Unit]
Description=Server SlowDNS By Borneo SSH
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
ExecStart=/etc/slowdns/sldns-server -udp :5300 -privkey-file /etc/slowdns/server.key $NS_DOMAIN 127.0.0.1:2269
Restart=always
RestartSec=3s

[Install]
WantedBy=multi-user.target
END

# Client Service
cat > /etc/systemd/system/client-sldns.service << END
[Unit]
Description=Client SlowDNS By Borneo SSH
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
ExecStart=/etc/slowdns/sldns-client -udp 8.8.8.8:53 --pubkey-file /etc/slowdns/server.pub $NS_DOMAIN 127.0.0.1:2269
Restart=on-failure

[Install]
WantedBy=multi-user.target
END

# 7. Finalisasi
systemctl daemon-reload && systemctl enable client-sldns server-sldns &&
    systemctl restart server-sldns client-sldns || exit 1

clear
# 8. Kirim Notifikasi ke Bot Telegram (SINKRONISASI)
if [[ -n "$AUTO_CHATID" ]]; then
    TOKEN=${BORNEO_TELEGRAM_PROGRESS_TOKEN:-${BOT_TOKEN:-}}
    token_file=/etc/borneo/secrets/telegram-progress-token
    if [[ -z $TOKEN && -f $token_file && ! -L $token_file && $(stat -c '%u:%a' "$token_file") == 0:600 ]]; then
        TOKEN=$(< "$token_file")
    fi
    [[ $TOKEN =~ ^[0-9]+:[a-zA-Z0-9_-]+$ ]] || exit 0
    
    TEXT="<b>✅ SLOWDNS INSTALLED SUCCESSFULLY</b>%0A"
    TEXT+="<code>─────────────────────────────</code>%0A"
    TEXT+="📡 <b>IP VPS      :</b> <code>$(curl -s ifconfig.me)</code>%0A"
    TEXT+="🌐 <b>NS Domain  :</b> <code>$NS_DOMAIN</code>%0A"
    TEXT+="🔌 <b>Target Port :</b> <code>127.0.0.1:2269</code>%0A"
    TEXT+="📅 <b>Waktu       :</b> <code>$(date +'%Y-%m-%d %H:%M:%S')</code>%0A"
    TEXT+="<code>─────────────────────────────</code>%0A"
    TEXT+="🚀 <b>Borneo SSH SlowDNS Service</b>"

    # Tombol Kembali
    KEYBOARD='{"inline_keyboard": [[{"text": "🔙 KEMBALI KE MENU", "callback_data": "menu"}]]}'

    printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TOKEN" |
        curl -q -fsS --max-time 10 --config - \
         -d chat_id="$AUTO_CHATID" \
         -d text="$TEXT" \
         -d parse_mode="html" \
         -d reply_markup="$KEYBOARD" > /dev/null 2>&1
fi
sleep 2

exit 0
