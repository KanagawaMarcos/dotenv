{
  description = "Configuração NixOS do host nixos";

  inputs = {
    # Fixado na revisão que o canal já tinha quando a config migrou para
    # flake, para a primeira troca não virar um download de 12 GiB.
    # Para atualizar: nix flake update
    nixpkgs.url = "github:NixOS/nixpkgs/21a67dc470149f337cecafbe965d8d252a390518";

    # Segundo nixpkgs, no canal unstable, para os poucos pacotes que a gente
    # quer sempre na versão mais nova (hoje: gimp). O sistema continua vindo
    # do `nixpkgs` acima — só os pacotes marcados com `unstable.` usam este.
    #
    # Isto NÃO se atualiza sozinho: aponta para um branch, mas a revisão fica
    # travada no flake.lock. Para puxar a versão nova:
    #
    #   nix flake update nixpkgs-unstable   # só este input
    #   sudo nixos-rebuild switch --flake ~/Git/dotenv#nixos
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Secure Boot para o NixOS (systemd-boot + UKIs assinadas com chaves
    # próprias). Necessário para o dual boot com Secure Boot ligado, que o
    # anti-cheat do Battlefield 6 exige no Windows.
    # Roteiro: docs/dual-boot-windows.md, seção "Secure Boot".
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pacotes ArtCraft ainda em revisão no NixOS/nixpkgs. Os commits são
    # fixos para o sistema continuar reproduzível; remova cada input quando
    # o respectivo PR for integrado ao nixpkgs-unstable.
    nixpkgs-photocraft.url = "github:Cleboost/nixpkgs/45612062557bf864589360d9fa52b260b1019682";
    nixpkgs-vectorcraft.url = "github:Cleboost/nixpkgs/df20374143bd352d68517902604651c9953de151";
    nixpkgs-filmcraft.url = "github:Cleboost/nixpkgs/19b9644ceb9155fffebf0de24b51a503696dc49c";
    nixpkgs-lightcraft.url = "github:Cleboost/nixpkgs/d2812c329757424cbf47bdb099bdc50f19e1dd0f";
    nixpkgs-pdfcraft.url = "github:Cleboost/nixpkgs/c0118d4bf68b15cbd406b38db3534cd9b7441977";
    nixpkgs-effectcraft.url = "github:Cleboost/nixpkgs/1adfd0a253254ff8c431bdf967bafaeec204594a";
    nixpkgs-designcraft.url = "github:Cleboost/nixpkgs/a65a4bbff1dab09902ba1c363cc1b509468f261b";
    nixpkgs-figcraft.url = "github:Cleboost/nixpkgs/e108dc9cc4246eeaa2456e2255e929afe423e0d8";
  };

  outputs =
    inputs@{ self, nixpkgs, ... }:
    {
      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        # Entrega os inputs aos módulos, para o configuration.nix poder
        # apontar nixPath e registry para esta mesma revisão de nixpkgs.
        specialArgs = { inherit inputs; };
        modules = [
          ./configuration.nix
        ];
      };
    };
}
