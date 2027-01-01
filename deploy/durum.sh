#!/usr/bin/env bash
# sudo bash ~/fissio/durum.sh : servis durumu ve son kayıtlar (yalnız okur).
dc() { docker compose -p fissio --env-file /opt/fissio/.env -f /opt/fissio/compose.yml "$@"; }
dc ps -a --format '{{.Service}}  {{.Status}}'
for s in tunnel app expense; do echo "=== $s"; dc logs --no-log-prefix --tail 12 "$s" | cut -c1-260; done
