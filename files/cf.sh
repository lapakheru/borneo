#!/usr/bin/env bash
set -euo pipefail
umask 077

read_secret() {
    local path="/etc/borneo/secrets/$1" value
    [[ -f $path && ! -L $path && $(stat -c '%u:%a' "$path") == 0:600 ]] || return 1
    IFS= read -r value < "$path" || [[ -n $value ]] || return 1
    printf '%s' "$value"
}

zone=borneossh.my.id
token=${BORNEO_CF_TOKEN:-$(read_secret cloudflare-token || true)}
zone_id=${BORNEO_CF_ZONE_ID:-$(read_secret cloudflare-zone-id || true)}
if [[ ! $token =~ ^[a-zA-Z0-9_-]+$ || ! $zone_id =~ ^[a-fA-F0-9]{32}$ ]]; then
    printf '%s\n' 'Domain script membutuhkan Cloudflare DNS Edit token dan zone ID; atau pilih domain sendiri.' >&2
    exit 1
fi
ip=$(curl -4fsS --max-time 15 https://ipv4.icanhazip.com)
[[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
label=$(openssl rand -hex 4)
sub="$label.$zone"

create_record() {
    local name=$1 body
    body=$(jq -cn --arg name "$name" --arg ip "$ip" '{type:"A",name:$name,content:$ip,ttl:120,proxied:false}') || return 1
    printf 'header = "Authorization: Bearer %s"\n' "$token" |
        curl -q -fsS --max-time 20 --config - -H 'Content-Type: application/json' \
            --data "$body" "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records" |
        jq -er 'select(.success == true) | .result.id' >/dev/null
}

printf 'Updating DNS for %s...\n' "$sub"
create_record "$sub"
create_record "*.$sub"
mkdir -p /etc/xray
printf '%s\n' "$sub" > /etc/xray/domain
printf '%s\n' "$sub" > /root/domain
printf 'Host : %s\n' "$sub"
