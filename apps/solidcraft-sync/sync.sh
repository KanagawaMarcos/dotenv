#!/usr/bin/env bash
# Sincroniza ~/SolidCraft com o bucket kanagawa-solidcraft, nos dois sentidos.
# Uma execucao por chamada; quem agenda e o launchd (macOS) ou o systemd (Linux).
# O dotenv do Marcos tem uma copia em apps/solidcraft-sync/: mudar nos dois.
#
# - Conflito (mesmo arquivo mudou em duas maquinas): o mais novo fica com o nome,
#   o outro vira "nome.conflict1.sc". Nenhum dos dois se perde.
# - Arquivo apagado ou substituido aqui por outra maquina vai para a lixeira
#   local, e as versoes continuam no S3.
set -u
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

dir="${SOLIDCRAFT_DIR:-$HOME/SolidCraft}"
remoto="${SOLIDCRAFT_REMOTE:-solidcraft:kanagawa-solidcraft}"
estado="${SOLIDCRAFT_STATE:-$HOME/.local/share/solidcraft-sync}"
conf="${SOLIDCRAFT_CONF:-$HOME/.config/solidcraft-sync/rclone.conf}"
mkdir -p "$dir" "$estado/bisync" "$estado/lixeira"

# Mantem a pasta nunca vazia: o rclone recusa sincronizar uma pasta vazia, para
# nao confundir "disco sumiu" com "apagou tudo".
if [ ! -e "$dir/LEIA-ME.txt" ]; then
  echo "Os projetos salvos nesta pasta sao sincronizados com o S3. Nao apague este arquivo." > "$dir/LEIA-ME.txt"
fi

avisar() {
  if command -v osascript >/dev/null 2>&1; then
    osascript -e 'display notification "Continuo tentando. Veja ~/.local/share/solidcraft-sync/sync.log" with title "SolidCraft: sincronização falhou"'
  elif command -v notify-send >/dev/null 2>&1; then
    notify-send -u critical "SolidCraft: sincronização falhou" "Continuo tentando. Veja ~/.local/share/solidcraft-sync/sync.log"
  fi
}

rodar() {
  rclone bisync "$dir" "$remoto" --config "$conf" --workdir "$estado/bisync" \
    --exclude '*.crswap' --exclude '.~*.lock' --exclude '.DS_Store' --exclude 'desktop.ini' \
    --conflict-resolve newer --conflict-loser num --suffix-keep-extension \
    --backup-dir1 "$estado/lixeira/$(date +%Y-%m-%d_%Hh%Mm%S)" \
    --resilient --recover --max-lock 5m --s3-no-check-bucket \
    --log-file "$estado/sync.log" --log-level NOTICE "$@"
}

[ -f "$estado/sync.log" ] && [ "$(wc -c < "$estado/sync.log")" -gt 1000000 ] && mv "$estado/sync.log" "$estado/sync.log.1"

rc=0
if [ -e "$estado/iniciado" ]; then rodar || rc=$?; else rc=7; fi
# 7 = sem linha de base confiavel. O resync junta os dois lados e nao apaga nada.
if [ "$rc" = 7 ]; then
  rc=0
  rodar --resync --resync-mode newer || rc=$?
  [ "$rc" = 0 ] && touch "$estado/iniciado"
fi

if [ "$rc" = 0 ]; then
  rm -f "$estado/falhou"
elif [ ! -e "$estado/falhou" ]; then
  touch "$estado/falhou"
  avisar || true
fi
exit "$rc"
