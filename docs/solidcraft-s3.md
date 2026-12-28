# SolidCraft: projetos no S3

O serviço de usuário `solidcraft-s3` envia tudo que é salvo em `~/SolidCraft`
para o bucket `kanagawa-solidcraft` (sa-east-1, privado, versionado).

- **Na versão web (Chrome):** use **Save As** e escolha `~/SolidCraft`. Depois
  disso, **Save** grava no mesmo arquivo. No Firefox o projeto fica preso ao
  navegador e **não** chega ao S3.
- **Só envia, nunca apaga.** Apagar um arquivo local não o apaga no S3.
- Nenhuma versão expira.

```sh
export AWS_PROFILE=kanagawa AWS_REGION=sa-east-1

# O serviço está bem?
systemctl --user status solidcraft-s3
journalctl --user -u solidcraft-s3 -n 30

# Versões de um arquivo
nix-shell -p awscli2 --run 'aws s3api list-object-versions \
  --bucket kanagawa-solidcraft --prefix peca.sc \
  --query "Versions[].[LastModified,Size,VersionId]" --output text'

# Baixar uma versão antiga, com outro nome
nix-shell -p awscli2 --run 'aws s3api get-object --bucket kanagawa-solidcraft \
  --key peca.sc --version-id ID ~/SolidCraft/peca-antiga.sc'
```
