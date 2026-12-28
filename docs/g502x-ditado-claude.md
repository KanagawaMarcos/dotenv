# Botão do G502 X como ditado do Claude Code

Funcionando em 2026-12-28, no cabo e sem fio. Um clique no botão do polegar
começa a gravar; outro clique encerra e envia.

```
botão do polegar → Alt+K (gravado no mouse) → terminal → voice:pushToTalk
```

## Onde fica cada parte

| Parte | Onde | Versionada? |
|---|---|---|
| `ratbagd` e Piper | `configuration.nix` | sim |
| Alt+K no botão 4 | memória do mouse | pelo script `apps/g502x-ditado/configurar.sh` |
| Alt+K → ditado | `~/.claude/keybindings.json` | cópia em `apps/g502x-ditado/` |
| Voz e idioma | `~/.claude/settings.json` | não, só documentados abaixo |

## Refazer do zero

1. Aplique o sistema com `nixos build`.
2. Pare o OpenLogi, para ele não disputar o mouse:
   `systemctl --user stop openlogi-agent`. Ele volta no próximo login.
3. Feche o Piper e **ligue o mouse no cabo USB**. O libratbag não reconhece o
   receiver Lightspeed (`046d:c547`), só o mouse no cabo (`046d:c098`).
4. Rode:
   ```bash
   ~/Git/dotenv/apps/g502x-ditado/configurar.sh
   ```
5. Junte isto ao `~/.claude/settings.json`, sem apagar o resto:
   ```json
   {
     "language": "Portuguese",
     "voice": { "enabled": true, "mode": "tap" }
   }
   ```
6. Tire o cabo, abra uma sessão nova do Claude Code e clique no botão com o
   prompt vazio. Deve aparecer `● REC · tap to send`.

## Se não funcionar

Rode `cat -v` num terminal e aperte Alt+K no teclado, depois o botão:

| Teclado | Botão | Onde está o problema |
|---|---|---|
| `^[k` | `^[k` | Claude Code: abra uma sessão nova, com o prompt vazio |
| `^[k` | nada | mouse: ligue o cabo e rode o script de novo |
| nada | nada | terminal ou sistema capturando a tecla |

Para ver o que está gravado, com o mouse no cabo: `ratbagctl list` e depois
`ratbagctl <nome> info`.

## Bom saber

- **O mouse tem dois perfis habilitados (0 e 1)**, e o botão 8 alterna entre
  eles. No primeiro teste o Alt+K só estava no perfil 1 e o botão não
  funcionou sem fio; passou a funcionar depois de gravar nos dois.
- O botão perdeu a função original de mudar o DPI enquanto pressionado, e
  manda Alt+K em qualquer programa.
- O atalho manda Alt+K de uma vez, sem segurar. Por isso o modo é `tap`;
  `/voice hold` não combina com esta gravação.
- No modo `tap`, o segundo clique só envia com 3 palavras ou mais.
