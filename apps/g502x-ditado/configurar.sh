#!/usr/bin/env bash
# Botão do polegar do G502 X = Alt+K = ditado do Claude Code.
# Rode com o mouse NO CABO e o Piper fechado. Guia: docs/g502x-ditado-claude.md
set -euo pipefail

aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
botao=4
origem="${aqui}/keybindings.json"
destino="${HOME}/.claude/keybindings.json"

# Atalho do Claude Code: nunca sobrescreve um arquivo diferente.
if [[ ! -e "${destino}" ]]; then
  mkdir -p "$(dirname "${destino}")"
  cp "${origem}" "${destino}"
  echo "Atalho instalado em ${destino}"
elif cmp -s "${origem}" "${destino}"; then
  echo "Atalho do Claude Code já está certo."
else
  echo "AVISO: ${destino} é diferente do versionado; não mexi. Junte à mão." >&2
fi

mouse="$(ratbagctl list | awk -F: '/G502 X/ { print $1; exit }')"
if [[ -z "${mouse}" ]]; then
  echo "ERRO: G502 X não encontrado. Ligue o mouse no cabo USB." >&2
  exit 1
fi

# Grava em TODOS os perfis habilitados: há um botão que alterna entre eles.
perfis="$(ratbagctl "${mouse}" info \
  | awk '/^Profile [0-9]+:/ && !/disabled/ { sub(":", "", $2); print $2 }')"
if [[ -z "${perfis}" ]]; then
  echo "ERRO: nenhum perfil habilitado no mouse." >&2
  exit 1
fi

for perfil in ${perfis}; do
  ratbagctl "${mouse}" profile "${perfil}" button "${botao}" \
    action set macro +KEY_LEFTALT KEY_K -KEY_LEFTALT
  lido="$(ratbagctl "${mouse}" profile "${perfil}" button "${botao}" get)"
  echo "Perfil ${perfil}: ${lido}"
  if [[ "${lido}" != *KEY_LEFTALT*KEY_K*KEY_LEFTALT* ]]; then
    echo "ERRO: o perfil ${perfil} não ficou com Alt+K." >&2
    exit 1
  fi
done
echo "Pronto. Tire o cabo e teste com 'cat -v': o botão deve mostrar ^[k"
