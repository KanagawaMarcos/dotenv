# SolidCraft: projetos no S3

O serviço de usuário `solidcraft-s3` sincroniza `~/SolidCraft` nos dois sentidos
com o bucket `kanagawa-solidcraft` (sa-east-1, privado, versionado). O Mac faz o
mesmo. Uso, conflitos, Windows e liberação de IP: `solidcraft/README.md` no repo
[kanagawa-infra](https://github.com/KanagawaIO/kanagawa-infra).

- **Credencial:** `~/.config/solidcraft-sync/rclone.conf`, restrita ao bucket e
  fora deste repo. Numa reinstalação, criar outra chave para `solidcraft-sync-pc`.
- **Apagar** aqui apaga nos outros computadores, mas as versões ficam no S3.
- Nenhuma versão expira.

```sh
export AWS_PROFILE=kanagawa AWS_REGION=sa-east-1

# O serviço está bem?
systemctl --user status solidcraft-s3
tail ~/.local/share/solidcraft-sync/sync.log   # só registra problemas

# Versões de um arquivo
nix-shell -p awscli2 --run 'aws s3api list-object-versions \
  --bucket kanagawa-solidcraft --prefix peca.sc \
  --query "Versions[].[LastModified,Size,VersionId]" --output text'

# Baixar uma versão antiga, com outro nome
nix-shell -p awscli2 --run 'aws s3api get-object --bucket kanagawa-solidcraft \
  --key peca.sc --version-id ID ~/SolidCraft/peca-antiga.sc'
```
