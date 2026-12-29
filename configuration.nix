# ============================================================
# NixOS main system configuration
# Fonte canônica: ~/Git/dotenv/configuration.nix
#
# Máquina: nixos (AMD + NVIDIA GA102 / RTX 30xx)
# NixOS 26.05 (Yarara) — Pantheon
#
# Este arquivo define TODO o estado do sistema operacional:
# boot, drivers, desktop, usuários, pacotes, serviços, etc.
#
# Qualquer mudança aqui só tem efeito após:
#   nixos build
# ============================================================

{ config, pkgs, lib, inputs, ... }:

let
  epsonscan2WithNetwork = pkgs.epsonscan2.override {
    withNonFreePlugins = true;
  };

  epsonScannerLauncher = pkgs.makeDesktopItem {
    name = "epson-scan-2";
    desktopName = "Epson Scan 2";
    comment = "Digitalize documentos com a Epson L3250";
    exec = "epsonscan2";
    icon = "epsonscan2";
    categories = [ "Graphics" "Scanning" ];
    keywords = [ "scanner" "epson" "l3250" "digitalizar" "pdf" ];
  };

  # ==========================================================
  # HELPER: fix de OpenGL para os slicers 3D
  # ==========================================================
  # Histórico: GBM_BACKEND="dri" global fazia o desktop crashar.
  # A anotação antiga dizia "should be passed only to bambu lab
  # and orca slicer" — é exatamente isso que este wrapper faz:
  # aplica a variável SÓ nesses dois apps, sem poluir a sessão.
  #
  # Se algum dia quebrar, basta trocar `wrapGL pkgs.orca-slicer "orca-slicer"`
  # de volta por `orca-slicer` na lista de pacotes.
  wrapGL = pkg: exe: pkgs.symlinkJoin {
    name = "${lib.getName pkg}-glfix";
    paths = [ pkg ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/${exe} \
        --set GBM_BACKEND dri
        # Se ainda der tela branca, descomente também:
        #   --set WEBKIT_DISABLE_COMPOSITING_MODE 1 \
        #   --set __GL_THREADED_OPTIMIZATIONS 0

      # Os .desktop herdados apontam para o store path original,
      # o que burlaria o wrapper ao abrir pelo menu. Reescreve.
      for f in $out/share/applications/*.desktop; do
        [ -e "$f" ] || continue
        real=$(readlink -f "$f")
        rm "$f"
        substitute "$real" "$f" \
          --replace-quiet "${pkg}/bin/${exe}" "$out/bin/${exe}"
      done
    '';
  };

  # ==========================================================
  # HELPER: shell FHS para o toolchain Android
  # ==========================================================
  # O SDK do Android não é FHS-friendly: `aapt2`, `emulator` e os binários de
  # build-tools são ELFs linkados contra /lib64/ld-linux-x86-64.so.2, que não
  # existe no NixOS. É a armadilha nº 1 de Android aqui.
  #
  # O `android-studio` já resolve isso PARA SI MESMO — ele é um buildFHSEnv
  # (confira: bin/android-studio só faz `exec ...-fhs-env ...`). O problema é que
  # `./gradlew` rodado no terminal fica FORA desse env.
  #
  # Este `android-fhs` expõe o mesmo truque como shell: entra, roda
  # gradle/emulator/adb, sai. O SDK continua em ~/Android/Sdk, gerenciado pelo
  # próprio Studio — e não pelo nixpkgs, de propósito: o androidenv desta revisão
  # só tem plataformas até android-37.0 e o voxi-android exige a 37.1
  # (compileSdk 37 + compileSdkMinor 1). Um SDK no /nix/store é somente-leitura e
  # não se autocorrige quando o AGP pede componente novo.
  #
  # O `programs.nix-ld` lá embaixo cobre PARTE disso, mas só com o conjunto
  # default de libs — sem o Qt e o GL que o emulador precisa. Daí o FHS.
  android-fhs = pkgs.buildFHSEnv {
    name = "android-fhs";
    targetPkgs = p: with p; [
      jdk17                               # AGP 9 exige JDK 17+
      android-tools                       # adb/fastboot já patchados pelo Nix
      which git

      # Dependências dos binários que o SDK Manager baixa (aapt2, d8, ...)
      zlib stdenv.cc.cc.lib expat ncurses5

      # Qt + GL do emulador. `-gpu host` fala com o driver NVIDIA do host, que
      # entra via LD_LIBRARY_PATH no `profile` abaixo.
      libglvnd libxkbcommon fontconfig freetype
      libpulseaudio alsa-lib
      xorg.libX11 xorg.libXext xorg.libXrender xorg.libXi
      xorg.libxcb xorg.libXcursor xorg.libXrandr

      # O resto do que o emulador 37.x pede e não traz em emulator/lib64.
      # Levantado com `ldd` sobre emulator, qemu-system-x86_64 e as libs/
      # plugins Qt dele, dentro deste FHS. Sem libpng o qemu nem carrega.
      libpng libbsd dbus libdrm libuuid nss nspr
      xorg.libICE xorg.libSM xorg.libxkbfile
    ];
    profile = ''
      export ANDROID_HOME="$HOME/Android/Sdk"
      export ANDROID_SDK_ROOT="$ANDROID_HOME"
      export JAVA_HOME="${pkgs.jdk17.home}"
      # O cmdline-tools do SDK vem ANTES: o `sdkmanager` do pacote
      # android-studio-tools é outra versão e aponta para outro sdk root.
      export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
      # Driver NVIDIA do host — requisito do `-gpu host`, não otimização.
      export LD_LIBRARY_PATH="/run/opengl-driver/lib:$LD_LIBRARY_PATH"
    '';
  };

  # ==========================================================
  # HELPER: chrome-headless-shell para o HyperFrames
  # ==========================================================
  # O HyperFrames (render de vídeo a partir de HTML) captura frames por
  # `HeadlessExperimental.beginFrame`, que NÃO existe no Chrome/Chromium
  # normal — só no binário `chrome-headless-shell`. Sem ele a CLI cai no
  # modo screenshot, que funciona mas levou ~1,8x o tempo num teste de
  # 300 frames (10,7s contra 5,9s).
  #
  # A CLI se oferece para baixar esse binário sozinha, em
  # ~/.cache/hyperframes/chrome. Esse download NÃO roda aqui: é um ELF
  # linkado contra libglib/libnss/libX11 de distro. Mesma armadilha do SDK
  # do Android acima. O nix-ld cobriria em teoria, mas seria preciso
  # listar ~20 libs à mão e versionar o download por fora do Nix.
  #
  # O nixpkgs já empacota exatamente esse binário, com autoPatchelf, dentro
  # do playwright-driver. Os overrides desligam chromium, firefox, webkit e
  # ffmpeg — sobra só o headless shell (99 MiB em vez de ~1 GiB).
  #
  # O `runCommand` existe por um motivo só: o linkFarm nomeia o diretório
  # como `chromium_headless_shell-<revisão>`, e a revisão muda a cada bump
  # do playwright. O glob resolve isso no build, então o caminho fixo
  # exportado em HYPERFRAMES_BROWSER_PATH não quebra no update.
  #
  # Nota: o headless shell renderiza por swiftshader (GPU em software).
  # Para composição com WebGL/Three.js pesado, o Chrome do sistema usa a
  # NVIDIA e pode ser mais rápido — nesse caso rode o render com
  # HYPERFRAMES_BROWSER_PATH=$(command -v google-chrome) na frente.
  hyperframes-headless-shell =
    let
      browsers = pkgs.playwright-driver.browsers.override {
        withChromium = false;
        withFirefox = false;
        withWebkit = false;
        withFfmpeg = false;
        withChromiumHeadlessShell = true;
      };
    in
    pkgs.runCommand "hyperframes-headless-shell" { } ''
      shell=$(echo ${browsers}/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell)
      test -x "$shell"
      mkdir -p $out/bin
      ln -s "$shell" $out/bin/chrome-headless-shell
    '';

  # ==========================================================
  # APP: Ledor — leitor RSVP de EPUB e artigos
  # ==========================================================
  # O upstream distribui apenas um tarball Linux genérico. No NixOS, os
  # caminhos de bibliotecas não seguem o layout FHS; por isso o binário e os
  # plugins são corrigidos por autoPatchelf. SQLite merece atenção extra:
  # o Flutter o carrega por FFI (dlopen), então não aparece na lista ELF de
  # dependências. `runtimeDependencies` inclui libsqlite3.so no RUNPATH do
  # executável e evita a falha ao importar um livro.
  ledor = pkgs.stdenv.mkDerivation {
    pname = "ledor";
    version = "0.3.0";

    src = pkgs.fetchurl {
      url = "https://github.com/daniel-pimenta-cc/ledor/releases/download/v0.3.0/ledor-linux-x64-v0.3.0.tar.gz";
      hash = "sha256-Yz0PVn1gwDmcRjAfQsvLYnkG0WkLNbZ+vSgBxG1odAI=";
    };

    nativeBuildInputs = with pkgs; [ autoPatchelfHook copyDesktopItems ];
    buildInputs = with pkgs; [
      gtk3
      libsecret
      stdenv.cc.cc.lib
      xz
      zlib
    ];
    runtimeDependencies = [ (lib.getLib pkgs.sqlite) ];

    unpackPhase = "tar -xzf $src";
    sourceRoot = ".";
    dontConfigure = true;
    dontBuild = true;

    # A biblioteca JNI também vem no bundle, mas o Ledor não usa uma JVM
    # para importar EPUBs, ler artigos ou sintetizar a voz.
    autoPatchelfIgnoreMissingDeps = [ "libjvm.so" ];

    installPhase = ''
      runHook preInstall
      mkdir -p $out/libexec/ledor $out/bin
      cp -r . $out/libexec/ledor/
      chmod +x $out/libexec/ledor/ledor
      ln -s ../libexec/ledor/ledor $out/bin/ledor
      install -Dm644 ledor.png $out/share/icons/hicolor/512x512/apps/ledor.png
      runHook postInstall
    '';

    desktopItems = [
      (pkgs.makeDesktopItem {
        name = "com.pimenta.ledor";
        desktopName = "Ledor";
        comment = "Leitor RSVP de EPUB e artigos web";
        exec = "ledor";
        icon = "ledor";
        categories = [ "Office" "Viewer" "Education" ];
        startupWMClass = "com.pimenta.ledor";
      })
    ];
  };

  # O AppImage permanece em ~/Applications (é o binário baixado), mas seu
  # lançador e entrada de menu são declarados nesta configuração.
  openmausbot = pkgs.writeShellScriptBin "openmausbot" ''
    exec ${pkgs.appimage-run}/bin/appimage-run \
      "$HOME/Applications/OpenMausBot-0.1.115-x86_64.AppImage" "$@"
  '';

  openmausbot-desktop = pkgs.makeDesktopItem {
    name = "openmausbot";
    desktopName = "OpenMausBot";
    comment = "Open-source local AI bot workspace";
    exec = "${openmausbot}/bin/openmausbot";
    icon = "applications-internet";
    categories = [ "Development" "Utility" ];
  };
in
{
  # ==========================================================
  # IMPORTS
  # ==========================================================
  # Importa a configuração gerada automaticamente com base
  # no hardware detectado (discos, GPU, CPU, etc.)
  imports = [
    ./hardware-configuration.nix
    # Secure Boot (ver seção BOOTLOADER).
    inputs.lanzaboote.nixosModules.lanzaboote
    # Módulo do NordVPN: só existe no canal unstable (ver seção NORDVPN).
    # O `meta` é descartado porque o capítulo do manual (nordvpn.md) não
    # consta nos redirects do manual deste nixpkgs e quebra o nixos-manual.
    ({ config, lib, pkgs, ... }@args:
      builtins.removeAttrs
        (import "${inputs.nixpkgs-unstable}/nixos/modules/services/networking/nordvpn.nix" args)
        [ "meta" ])
  ];

  # ==========================================================
  # SEGUNDO NVMe — agora é o disco do Windows 11 (2026-11-17)
  # ==========================================================
  # O antigo volume ext4 `storage` (UUID 4a99c463-...) foi apagado pelo
  # instalador do Windows. NÃO volte a montar esse UUID: a assinatura
  # ext4 sobreviveu dentro da partição "Microsoft reserved" de 16M, e
  # montá-la escreveria por cima de uma partição do Windows.
  # Roteiro do dual boot: docs/dual-boot-windows.md

  # ==========================================================
  # BOOTLOADER  —  UEFI + Secure Boot via Lanzaboote (dual boot Windows)
  # ==========================================================
  # Requer instalação em UEFI, com a ESP (FAT32) montada em /boot.
  # Roteiro completo e recuperação: docs/dual-boot-windows.md
  #
  # POR QUE LANZABOOTE: o anti-cheat do Battlefield 6 (Javelin) exige
  # Secure Boot ligado no Windows. O GRUB do NixOS não é assinado, então
  # com Secure Boot ligado a placa o recusaria. O Lanzaboote gera UKIs
  # (kernel + initrd + cmdline num .efi só) e um systemd-boot, todos
  # assinados com chaves próprias em /var/lib/sbctl. Essas chaves são
  # registradas no firmware JUNTO com as da Microsoft
  # (`sbctl enroll-keys --microsoft`), então o Windows e a option ROM da
  # NVIDIA continuam bootando.
  #
  # WINDOWS NO MENU: o Windows Boot Manager está na MESMA ESP do NixOS
  # (\EFI\Microsoft\Boot\bootmgfw.efi). O systemd-boot detecta isso
  # sozinho e mostra a entrada "Windows Boot Manager", sem os-prober.
  # (Antes usávamos GRUB justamente porque o systemd-boot não enxerga
  # ESPs de outros discos; com a ESP compartilhada, isso deixou de importar.)
  #
  # FIRMWARE: a Biostar B550GTA (AMI) REESCREVE a BootOrder a cada boot e
  # sempre boota \EFI\BOOT\BOOTX64.EFI. O lzbt instala o systemd-boot
  # assinado exatamente nesse caminho (além de \EFI\systemd\), e não
  # escreve na NVRAM, então isso continua funcionando.
  boot.loader = {
    efi.canTouchEfiVariables = false;  # A placa ignora a NVRAM; não adianta escrever
    efi.efiSysMountPoint = "/boot";    # Onde a ESP está montada

    # O Lanzaboote substitui o módulo do systemd-boot; o GRUB sai de cena.
    grub.enable = false;
    systemd-boot.enable = lib.mkForce false;
    timeout = 10;                      # Segundos no menu antes do padrão
  };

  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";      # Criado por `sbctl create-keys`
    # Cada geração vira uma UKI de dezenas de MB na ESP de 1G (compartilhada
    # com o Windows); 10 gerações deixam folga.
    configurationLimit = 10;
    # Sem editor de cmdline no menu: com Secure Boot, editar os parâmetros
    # do kernel no boot (ex.: init=/bin/sh) furaria a cadeia de confiança.
    settings.editor = false;
    # Windows como entrada padrão: após o timeout de 10s o systemd-boot
    # inicia o Windows. "auto-windows" é o id que o systemd-boot dá ao
    # Windows Boot Manager que ele detecta sozinho na ESP. A ordem visual
    # do menu não muda (entradas automáticas ficam no fim), mas o cursor
    # já começa no Windows. Pra entrar no NixOS, escolha no menu.
    settings.default = "auto-windows";
  };

  # Windows grava o RTC em horário local; o Linux usa UTC. Sem isto o
  # relógio pula 3h cada vez que você troca de SO.
  time.hardwareClockInLocalTime = true;

  # ==========================================================
  # NETWORKING
  # ==========================================================
  networking = {
    hostName = "nixos";                   # Hostname da máquina

    # Gerenciador de rede (Wi-Fi, Ethernet, VPNs, etc.)
    networkmanager.enable = true;

    # Exemplo de proxy (desativado)
    # proxy.default = "http://user:password@proxy:port/";
    # proxy.noProxy = "127.0.0.1,localhost,internal.domain";
  };

  # ==========================================================
  # BLUETOOTH
  # ==========================================================
  # Estava editado à mão dentro do hardware-configuration.nix, que é
  # SOBRESCRITO por `nixos-generate-config`. Movido para cá.
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Driver do Xbox Wireless Adapter (dongle 045e:02fe). Controle por
  # Bluetooth (RTL8761) caía ~1s de vez em quando; o dongle é mais estável.
  hardware.xone.enable = true;

  hardware.enableRedistributableFirmware = true;

  # ==========================================================
  # TIMEZONE & LOCALE
  # ==========================================================
  time.timeZone = "America/Fortaleza";

  # Locale padrão do sistema
  i18n.defaultLocale = "en_US.UTF-8";

  # Locale específico para formatos brasileiros
  i18n.extraLocaleSettings = {
    LC_ADDRESS       = "pt_BR.UTF-8";
    LC_IDENTIFICATION= "pt_BR.UTF-8";
    LC_MEASUREMENT   = "pt_BR.UTF-8";
    LC_MONETARY      = "pt_BR.UTF-8";
    LC_NAME          = "pt_BR.UTF-8";
    LC_NUMERIC       = "pt_BR.UTF-8";
    LC_PAPER         = "pt_BR.UTF-8";
    LC_TELEPHONE     = "pt_BR.UTF-8";
    LC_TIME          = "pt_BR.UTF-8";
  };

  # ==========================================================
  # DISPLAY SERVER & DESKTOP  (KDE Plasma 6  ->  Pantheon)
  # ==========================================================
  services.xserver = {
    enable = true;                        # Ativa X11

    # Layout de teclado no X11
    xkb = {
      layout = "br";
      variant = "abnt2";                  # explícito; ver nota do Xwayland abaixo
    };

    # Driver de vídeo proprietário NVIDIA
    videoDrivers = [ "nvidia" ];
  };

  # Pantheon (elementary OS) — substitui o KDE Plasma 6 da config antiga.
  services.desktopManager.pantheon.enable = true;

  # Display Manager. O módulo do Pantheon já ativa o LightDM com o
  # greeter do Pantheon; mantido explícito como o instalador gerou.
  # (O SDDM do KDE foi removido.)
  services.xserver.displayManager.lightdm.enable = true;

  # Entra direto na sessão Pantheon ao iniciar o computador.
  # A senha continua necessária para sudo e para desbloquear a tela.
  services.displayManager.autoLogin = {
    enable = true;
    user = "kanagawamarcos";
  };

  # Monitores na tela de login: painel no AOC (principal), LG em retrato.
  # O greeter roda como o usuário `lightdm` e não lê ~/.config/monitors.xml,
  # onde fica a estrelinha de monitor principal do Pantheon; ele lê este.
  # O greeter é X11, e nele as saídas da NVIDIA têm outros nomes: DP-4 e
  # HDMI-0 (na sessão Wayland são DP-3 e HDMI-1). Por isso este arquivo não
  # interfere na sessão. Trocou de porta? Veja os nomes em /var/log/X.0.log.
  environment.etc."xdg/monitors.xml".text = ''
    <monitors version="2">
      <configuration>
        <layoutmode>physical</layoutmode>
        <logicalmonitor>
          <x>0</x>
          <y>740</y>
          <scale>1</scale>
          <primary>yes</primary>
          <monitor>
            <monitorspec>
              <connector>DP-4</connector>
              <vendor>AOC</vendor>
              <product>AG323FWG3R3</product>
              <serial>0x00000417</serial>
            </monitorspec>
            <mode>
              <width>1920</width>
              <height>1080</height>
              <rate>60.000</rate>
            </mode>
          </monitor>
        </logicalmonitor>
        <logicalmonitor>
          <x>1920</x>
          <y>0</y>
          <scale>1</scale>
          <transform>
            <rotation>left</rotation>
            <flipped>no</flipped>
          </transform>
          <monitor>
            <monitorspec>
              <connector>HDMI-0</connector>
              <vendor>GSM</vendor>
              <product>LG ULTRAWIDE</product>
              <serial>0x00002bcd</serial>
            </monitorspec>
            <mode>
              <width>2560</width>
              <height>1080</height>
              <rate>59.978</rate>
            </mode>
          </monitor>
        </logicalmonitor>
      </configuration>
    </monitors>
  '';

  # ATENÇÃO: o Pantheon do 26.05 sobe em WAYLAND, não em X11.
  # Verificado na máquina:
  #   loginctl show-session ... -p Type -p Desktop
  #   -> Type=wayland  Desktop=pantheon-wayland
  # O `services.xserver.enable` acima continua necessário (LightDM,
  # xkb e Xwayland dependem dele), mas a sessão em si é Wayland.
  #
  # Funciona bem com o driver NVIDIA 595 + módulo aberto + modesetting:
  # a GPU está ativa e o gala (compositor do Pantheon) usa a NVIDIA
  # direto — confirmado no `nvidia-smi`. Se um dia precisar mesmo de
  # X11, force com `services.displayManager.defaultSession = "pantheon"`
  # (a sessão Wayland é "pantheon-wayland").

  # Teclado do console (TTY)
  console.keyMap = "br-abnt2";

  # Xwayland NÃO herda o layout do compositor nesta sessão Pantheon.
  # Medido na máquina: `gsettings get org.gnome.desktop.input-sources sources`
  # devolve [('xkb','br')] e os apps Wayland nativos ficam certos, mas
  # `setxkbmap -query` no Xwayland devolvia `layout: us`.
  #
  # Efeito prático: todo app que roda via Xwayland (o Chrome, por exemplo, que
  # sobe em X11 por padrão) ficava sem cedilha e sem as dead keys de ~ ´ ^ —
  # era o motivo de não dar pra acentuar no navegador.
  #
  # Esta unit reaplica o layout no Xwayland quando a sessão sobe. Só afeta o
  # Xwayland; os apps Wayland nativos já estavam corretos.
  systemd.user.services.xwayland-keymap = {
    description = "Aplica o layout br-abnt2 no Xwayland";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      Environment = "DISPLAY=:0";
      # O Xwayland pode demorar a aceitar conexão; tenta algumas vezes.
      ExecStart = "${pkgs.bash}/bin/bash -c '"
        + "for i in 1 2 3 4 5 6 7 8 9 10; do "
        + "${pkgs.setxkbmap}/bin/setxkbmap -layout br -variant abnt2 && exit 0; "
        + "sleep 2; done; exit 1'";
      RemainAfterExit = true;
    };
  };

  # Pastas especiais do XDG para usuários novos. Sem isto o
  # xdg-user-dirs não gera ~/.config/user-dirs.dirs, `xdg-user-dir PICTURES`
  # cai para $HOME, e os screenshots do Pantheon vão parar soltos na home.
  environment.etc."xdg/user-dirs.defaults".text = ''
    DESKTOP=Desktop
    DOWNLOAD=Downloads
    DOCUMENTS=Documents
    PICTURES=Pictures
    VIDEOS=Videos
    MUSIC=Music
    TEMPLATES=Templates
    PUBLICSHARE=Public
  '';

  # ==========================================================
  # NVIDIA GPU  —  ATENÇÃO: `open` MUDOU DE false PARA true
  # ==========================================================
  # A GPU desta máquina é uma GA102 (Ampere, RTX 30xx) e o driver
  # do NixOS 26.05 é o 595.x.
  #
  # A partir do ramo 580, a NVIDIA parou de dar suporte ao módulo
  # de kernel PROPRIETÁRIO em GPUs Turing e mais novas — só o módulo
  # aberto funciona. Manter `open = false` (como na config antiga,
  # que rodava em driver mais velho) deixaria a GPU sem módulo.
  #
  # Se um dia voltar para uma GPU Pascal/Maxwell, volte a false.
  hardware.nvidia = {
    package = config.boot.kernelPackages.nvidiaPackages.stable;
    open = true;                          # Módulo de kernel aberto (obrigatório em Ampere+ no 580+)
    modesetting.enable = true;            # Necessário para KMS / sessões modernas
    nvidiaSettings = true;                # Painel nvidia-settings
    powerManagement.enable = false;
  };

  hardware.graphics = {
    enable = true;
    enable32Bit = true;                   # Necessário para Steam/Proton/Wine
  };

  # ==========================================================
  # AUDIO (PipeWire)
  # ==========================================================
  services.pulseaudio.enable = false;     # Desativa PulseAudio antigo
  security.rtkit.enable = true;           # Prioridade realtime para áudio

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # jack.enable = true;                 # Descomentar se usar JACK
  };
  # ==========================================================
  # POWER MANAGEMENT & LID BEHAVIOR
  # ==========================================================
  services.power-profiles-daemon.enable = false;

  # Desktop: sem autosuspend de USB. Evita interface de áudio, teclado
  # etc. dormindo ou acordando com atraso; o consumo extra é irrisório.
  boot.kernelParams = [ "usbcore.autosuspend=-1" ];

  # NOTA: a config antiga tinha um bloco services.logind.settings.Login
  # com HandleLidSwitch = "ignore". Esta máquina é um DESKTOP
  # (chassis_type = 3, Biostar B550GTA) — não tem tampa. Era config
  # morta, foi removida. Se um dia isto virar notebook, era:
  #
  # services.logind.settings.Login = {
  #   HandleLidSwitch = "ignore";
  #   HandleLidSwitchExternalPower = "ignore";
  #   HandleLidSwitchDocked = "ignore";
  # };

  # ==========================================================
  # DUAL BOOT: acesso ao disco do Windows
  # ==========================================================
  # Permite montar as partições NTFS do Windows (leitura e escrita).
  # LEMBRE de desligar o "Fast Startup" no Windows — com ele ligado o
  # NTFS fica marcado como sujo/hibernado e só monta como read-only.
  boot.supportedFilesystems = [ "ntfs" ];

  # ==========================================================
  # SWAP  (NOVO)
  # ==========================================================
  # A instalação antiga tinha partição de swap; esta NÃO tem
  # (swapDevices = [ ] no hardware-configuration.nix). Compilar
  # no Nix, rodar Android Studio/Rider ou fatiar STL grande sem
  # nenhuma swap é convite a OOM. zram resolve sem reparticionar.
  # Para remover: apague as 2 linhas abaixo.
  zramSwap.enable = true;
  zramSwap.memoryPercent = 50;

  # ==========================================================
  # PRINTING, SCANNING & NETWORK DISCOVERY
  # ==========================================================
  services.printing = {
    enable = true;                        # CUPS

    # CORREÇÃO: os drivers Epson estavam na lista de pacotes do
    # usuário, onde o CUPS NÃO os enxerga. Driver de impressora
    # precisa estar aqui para o daemon achar o PPD/filtro.
    drivers = with pkgs; [
      epson_201207w
      epson-escpr
      epson-escpr2
    ];
  };

  services.avahi = {
    enable = true;                        # mDNS / zeroconf (descoberta de impressora e scanner na rede)
    nssmdns4 = true;
    openFirewall = true;
  };

  hardware.sane = {
    enable = true;                        # Scanner
    # sane-airscan atende dispositivos eSCL/AirScan; o backend da Epson
    # fornece a compatibilidade nativa da L3250, inclusive pela rede.
    extraBackends = [
      pkgs.sane-airscan
      epsonscan2WithNetwork
    ];
  };

  # ==========================================================
  # VIRTUALIZAÇÃO  (NOVO)
  # ==========================================================
  # O pacote `docker` estava na lista do usuário, mas o daemon nunca
  # foi ativado — ou seja, o CLI existia e não funcionava. Ativado.
  #
  # NOTA DE SEGURANÇA: estar no grupo "docker" equivale a root.
  # Se preferir evitar, remova "docker" de extraGroups e use sudo.
  virtualisation.docker.enable = true;

  # ==========================================================
  # ANDROID — adb em aparelho físico
  # ==========================================================
  # NÃO use `programs.adb.enable` aqui: nesta revisão do nixpkgs a opção foi
  # removida e vira erro de assertion na avaliação —
  #   "no longer has any effect; systemd 258 handles uaccess rules automatically"
  # O systemd 258 já aplica a regra de uaccess para dispositivo Android, então a
  # regra udev da Google e o grupo `adbusers` deixaram de ser necessários.
  #
  # O que sobra é garantir o binário: `android-tools` entra na lista de pacotes
  # (ver seção Android abaixo), porque o `android-studio-tools` entrega
  # sdkmanager/avdmanager/apkanalyzer e NÃO entrega `adb`.

  # ==========================================================
  # NIX & COMPATIBILITY
  # ==========================================================
  programs.nix-ld.enable = true;          # Executar binários não-Nix

  # Põe ~/.local/bin no PATH. Necessário porque o prefixo global do npm
  # aponta para ~/.local (ver ~/.npmrc): o default dele é o store path do
  # nodejs, que é somente-leitura, então `npm i -g` falhava. É por aí que
  # entra a CLI do hyperframes, que não tem pacote no nixpkgs e sobe de
  # versão quase diariamente — por isso fica no npm e não aqui.
  environment.localBinInPath = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Amarra os comandos avulsos (nix-shell -p, nix run nixpkgs#..., <nixpkgs>)
  # à MESMA revisão de nixpkgs que o sistema usa, travada no flake.lock.
  # Sem isto, existem duas fontes que atualizam por comandos diferentes e
  # acabam divergindo sem aviso.
  nix.registry.nixpkgs.flake = inputs.nixpkgs;
  nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];

  # Limpeza automática do store (opcional — descomente se quiser)
  # nix.gc = {
  #   automatic = true;
  #   dates = "weekly";
  #   options = "--delete-older-than 30d";
  # };

  nixpkgs.config.allowUnfree = true;      # Permite software proprietário

  # Pacotes que ainda não existem no nixpkgs.
  # kytyps5 é um emulador de PS5 compilado do fonte e vive neste repo.
  nixpkgs.overlays = [
    (import ./overlays/kytyps5)

    # Expõe o canal unstable como `pkgs.unstable.*`, para pacotes avulsos que
    # devem ficar na última versão (ver input nixpkgs-unstable no flake.nix).
    # É um segundo conjunto de pacotes, com closure própria: cada pacote que
    # vier daqui traz as dependências dele, então use com parcimônia.
    (final: _prev: {
      unstable = import inputs.nixpkgs-unstable {
        inherit (final.stdenv.hostPlatform) system;
        config.allowUnfree = true;
      };

      # Apps ArtCraft em PR no nixpkgs: expostos isoladamente até entrarem no
      # canal unstable, sem trocar o nixpkgs que constrói o restante do SO.
      premerge = {
        photocraft = (import inputs.nixpkgs-photocraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).photocraft;
        vectorcraft = (import inputs.nixpkgs-vectorcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).vectorcraft;
        filmcraft = (import inputs.nixpkgs-filmcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).filmcraft;
        lightcraft = (import inputs.nixpkgs-lightcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).lightcraft;
        pdfcraft = (import inputs.nixpkgs-pdfcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).pdfcraft;
        effectcraft = (import inputs.nixpkgs-effectcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).effectcraft;
        designcraft = (import inputs.nixpkgs-designcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).designcraft;
        # O PR ainda aponta para um craft-fonts sem latin-manifest.txt. Sem
        # CRAFT_FONTS_REQUIRED o próprio FigCraft ignora só esse manifesto e
        # embute o manifest.txt disponível; remova o override após o merge.
        figcraft = ((import inputs.nixpkgs-figcraft {
          inherit (final.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        }).figcraft).overrideAttrs (old: {
          env = builtins.removeAttrs old.env [ "CRAFT_FONTS_REQUIRED" ];
        });
      };
    })
  ];

  # ==========================================================
  # USER ACCOUNT
  # ==========================================================
  users.users.kanagawamarcos = {
    isNormalUser = true;
    description = "Marcos Kanagawa";

    extraGroups = [
      "networkmanager"                   # Controle de rede
      "wheel"                            # sudo
      "uucp" "dialout"                   # Serial / Arduino / K40
      "scanner" "lp"                     # Scanner e impressora
      "docker"                           # ATENÇÃO: equivale a root
      "nordvpn"                          # Usar o CLI/GUI do NordVPN sem sudo
      # Sem "adbusers": o grupo só existia via `programs.adb.enable`, removido
      # nesta revisão do nixpkgs (systemd 258 cuida do uaccess). Declará-lo aqui
      # falharia na ativação, porque o grupo não é criado por ninguém.
      "kvm"                              # Emulador Android. Hoje /dev/kvm já é 0666
                                         # e funciona sem isto; o grupo é garantia
                                         # se a regra udev mudar.
    ];

    packages = with pkgs; [
      # === System / Dev ===
      git git-lfs wget openssl age zlib libgcc
      unzip                              # `hyperframes doctor` cobra um extrator
                                         # de archive; era a única dependência
                                         # faltando na máquina.
      docker nodejs python3
      dotnetCorePackages.sdk_9_0-bin
      rustc rustup
      emacs vim vscode jetbrains.rider
      chromium google-chrome

      # claude-code NÃO entra aqui — vem do npm, em ~/.local/bin.
      #
      # Não é preferência: a CLI do Claude Code trava o acesso a modelo por
      # versão dela mesma. Pedir o Opus 5.5 na 2.1.223 (a desta revisão do
      # nixpkgs, publicada em 2026-08-05) devolve erro do servidor, não um
      # fallback silencioso:
      #
      #   400 Claude Code 2.1.223 does not support this model;
      #       version 2.1.280 or newer is required.
      #
      # O Opus 5.5 saiu em 2026-09-22. O nixpkgs pinado parou na 2.1.223 e o
      # nixos-unstable que o flake.lock trava estava na 2.1.278 — duas versões
      # abaixo do mínimo. Perseguir isso pelo lock significaria atualizar o
      # input unstable a cada lançamento de modelo da Anthropic, arrastando
      # junto android-studio, gimp e openlogi.
      #
      # Com o `environment.localBinInPath` acima, /etc/set-environment emite
      # `export PATH="$HOME/.local/bin:$PATH"` — o npm vem na frente. Atualizar
      # é `npm i -g @anthropic-ai/claude-code`, e o auto-update da própria CLI
      # volta a funcionar, porque ~/.local é gravável e o /nix/store não é.
      #
      # O binário é um ELF de distro; quem o faz rodar aqui é o `programs.nix-ld`
      # já ligado mais acima.
      #
      # gemini-cli também vem do npm (`npm i -g @google/gemini-cli`), pelo
      # mesmo motivo de ritmo: em 2026-10-13 o upstream estava na 0.63.0, o
      # pinned na 0.42.0 e o unstable do lock na 0.47.0.
      codex

      # opencode do unstable: o pinned traz 1.15.10, o unstable do lock a
      # 2.0.32 (mais nova até que o `opencode-ai` do npm, na 1.19.5 em
      # 2026-11-16) — por isso não segue o caminho npm do claude-code.
      unstable.opencode
      tmux
      pciutils
      mesa-demos
      alsa-utils
      gh

      # === Android / Embedded ===
      # Studio do canal unstable, NÃO o do pinned. Motivo concreto: o
      # voxi-android pina AGP 9.1.1, e o comentário no libs.versions.toml dele diz
      # que 9.1.1 é "o que o Android Studio 2026.1 abre sem reclamar". O pinned
      # traz 2025.3.4 Patch 1, que recusa o sync por versão de AGP não suportada.
      # O unstable traz 2026.1. Mesmo padrão do `unstable.gimp` abaixo.
      # (O build por CLI funciona nas duas; isto é só a GUI.)
      unstable.android-studio
      android-studio-tools

      # AGP 9 roda em JDK 17+ e o projeto compila para bytecode 17
      # (sourceCompatibility/jvmTarget = 17). A JBR que vem dentro do Studio é uma
      # 21 e existe só DENTRO do FHS env dele — não serve para `./gradlew` no
      # terminal, onde hoje `java` nem resolve. Daí o JDK explícito.
      #
      # NÃO adicione `gradle`: o projeto usa o wrapper, que baixa o 9.3.1. O
      # pkgs.gradle desta revisão é 8.14.4 e seria a versão errada.
      jdk17

      # adb e fastboot. O android-studio-tools NÃO os inclui, e `programs.adb`
      # não existe mais nesta revisão — o systemd 258 já resolve a permissão do
      # dispositivo, então basta ter o binário no PATH.
      android-tools

      android-fhs                        # ver helper no topo do arquivo
      arduino-ide

      # === Design / CAD / Maker ===
      freecad kicad easyeda2kicad
      code-cursor
      mkcert pnpm vlc
      ffmpeg-full
      prusa-slicer
      unstable.rayforge                  # NixOS/nixpkgs#565514
      unstable.uvtools                   # NixOS/nixpkgs#576909
      premerge.photocraft                # NixOS/nixpkgs#571418 (antes do merge)
      premerge.vectorcraft               # NixOS/nixpkgs#571429 (antes do merge)
      premerge.filmcraft                 # NixOS/nixpkgs#571426 (antes do merge)
      premerge.lightcraft                # NixOS/nixpkgs#571423 (antes do merge)
      premerge.pdfcraft                  # NixOS/nixpkgs#571437 (antes do merge)
      premerge.effectcraft               # NixOS/nixpkgs#571432 (antes do merge)
      premerge.designcraft               # NixOS/nixpkgs#571440 (antes do merge)
      premerge.figcraft                  # NixOS/nixpkgs#576112 (draft, antes do merge)
      unstable.wordcraft                 # 0.6.1; PR #575546 atualiza para 0.9.0
      unstable.deckcraft                 # 0.6.1; PR #575882 atualiza para 0.8.0
      unstable.gridcraft                 # 0.8.0, já integrado ao nixpkgs

      # === Media ===
      lmms
      blender                            # 3D; usa a GPU NVIDIA (CUDA/OptiX)
      obs-studio                         # Captura/streaming

      # Backend de captura do HyperFrames — ver helper no topo do arquivo.
      # Precisa estar NESTA lista, não só na sessionVariable: é o que torna o
      # store path uma raiz de GC. Sem isso, o primeiro `nix-collect-garbage`
      # apaga o binário e todo render passa a falhar.
      hyperframes-headless-shell

      # Transcrição do HyperFrames (legenda a partir de áudio/vídeo). A CLI
      # procura `whisper-cli` no PATH, que é justamente o que este pacote
      # entrega. A doc dele manda compilar do fonte com cmake; não precisa.
      # Build de CPU de propósito: a variante CUDA compila o mundo e 24
      # núcleos dão conta. Os modelos .bin ficam fora do Nix, baixados sob
      # demanda para ~/.cache.
      whisper-cpp

      # === Communication ===
      thunderbird discord telegram-desktop signal-desktop
      remmina                            # Cliente RDP para acessar o Windows na rede local
      trayscale                          # GUI do Tailscale (GTK4); ícone no tray via namarupa
      rustdesk                            # Acesso remoto pelo iPhone, fora do caminho do Steam Link

      # === Gaming ===
      mangohud protonup-ng lutris heroic bottles godot
      pcsx2                              # Emulador de PS2 (precisa da BIOS do console)
      kytyps5                            # Emulador de PS5 (overlays/kytyps5)
      chiaki-ng                          # Remote Play de PS4/PS5 (cliente livre)

      # Companion dos periféricos Logitech (HID++). NÃO existe na revisão
      # pinada do `nixpkgs` — entrou depois, então só o canal unstable tem.
      # Por isso o prefixo; sem ele o rebuild falha com "undefined variable".
      unstable.openlogi

      # === Utilities ===
      xclip
      wl-clipboard                       # Pantheon/GTK: complemento ao xclip
      mission-center
      transmission_4
      bruno
      libreoffice
      scribus

      # === Editor / Utils que vieram do KDE ===
      # Continuam funcionando no Pantheon (são só apps Qt).
      kdePackages.kate
      kdePackages.isoimagewriter

      # === Impressão 3D / Laser ===
      meerk40t
      (wrapGL orca-slicer  "orca-slicer")   # ver helper `wrapGL` no topo
      (wrapGL bambu-studio "bambu-studio")  # ver helper `wrapGL` no topo

      # === Outros ===
      # ollama: vem do services.ollama abaixo (servidor + CLI, com CUDA)
      unstable.lmstudio                  # do unstable: o runtime de LLM evolui
                                         # rápido e o pinado ficou na 0.4.15
      peazip
      krita
      inkscape
      unstable.gimp                      # do canal unstable, sempre o mais novo
    ];
  };

  # ==========================================================
  # GAMING SYSTEM
  # ==========================================================
  programs.steam = {
    enable = true;
    gamescopeSession.enable = true;       # Sessão gamescope no LightDM
  };

  programs.gamemode.enable = true;

  # ==========================================================
  # TAILSCALE
  # ==========================================================
  # Rede privada entre as máquinas do Marcos. Uso principal: SSH até o
  # MacBook para compilar, testar e subir o voxi-ios (Xcode só roda em macOS).
  # Preferido a ngrok/porta aberta: nada fica exposto na internet pública.
  # Primeiro uso: `sudo tailscale up` e logar na mesma conta do Mac.
  # `openFirewall` libera só a UDP 41641 (conexão direta P2P); sem ela o
  # tráfego cai no relay DERP, que funciona mas é mais lento.
  services.tailscale = {
    enable = true;
    openFirewall = true;
    # Deixa o usuário controlar o tailscaled sem sudo — é o que permite ao
    # Trayscale (GUI) conectar, trocar de conta e ver os peers.
    extraSetFlags = [ "--operator=kanagawamarcos" ];
  };

  # Sobe no boot (padrão do módulo): o SSH de entrada, abaixo, depende dele.
  # Se o Steam Link ficar ruim, desligue pelo Trayscale ou `tailscale down`.

  # Ícone na barra de cima para ver se está ligado. Abre só no tray, sem a
  # janela; quem desenha o ícone é o namarupa (ver "Tray do wingpanel").
  systemd.user.services.trayscale = {
    description = "Trayscale (ícone do Tailscale na barra)";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    wants = [ "indicator-application.service" ];
    after = [ "graphical-session.target" "indicator-application.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.trayscale}/bin/trayscale --hide-window";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # ==========================================================
  # SSH DE ENTRADA (só pelo Tailscale)
  # ==========================================================
  # O caminho inverso: do MacBook para cá, para compilar o Android e usar o
  # Claude Code neste PC de longe. A porta 22 só abre na interface do
  # Tailscale; pelo Wi-Fi/cabo e pela internet ela segue fechada.
  # Só entra a chave do Mac: sem senha e sem root. Depende do tailscaled
  # ligado e do PC acordado.
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "kanagawamarcos" ];
    };
  };
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];
  users.users.kanagawamarcos.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKQK49WgHG5AUTGZI0IQt7QWfWItGEveQv9ur/rQhEB9 macbook-pro"
  ];

  # ==========================================================
  # NORDVPN
  # ==========================================================
  # Cliente oficial (CLI `nordvpn` + GUI `nordvpn-gui`). O nixpkgs pinado não
  # tem nem o pacote nem o módulo, então ambos vêm do canal unstable: o módulo
  # é importado lá em cima em `imports` e o pacote vem de `pkgs.unstable`.
  # O módulo liga o systemd-resolved (o nordvpnd configura DNS por ele).
  # Primeiro uso: `nordvpn login` (abre OAuth no navegador) e `nordvpn c`.
  # Meshnet não é suportado no NixOS.
  services.nordvpn = {
    enable = true;
    package = pkgs.unstable.nordvpn;
  };

  # Tray do wingpanel para apps com StatusNotifierItem (Trayscale, Discord…).
  # O wingpanel do Pantheon 8 não mostra esses ícones sozinho; o antigo
  # `wingpanel-indicator-ayatana` foi removido do nixpkgs (não funciona do
  # Pantheon 8 em diante) e o próprio aviso de remoção aponta este aqui.
  services.desktopManager.pantheon.extraWingpanelIndicators = [
    pkgs.wingpanel-indicator-namarupa
  ];

  # O namarupa só desenha; quem registra os ícones no D-Bus
  # (org.kde.StatusNotifierWatcher) é este serviço, e o autostart que ele traz
  # vale só para Unity/GNOME. Sem ele, nenhum ícone aparece na barra.
  systemd.user.services.indicator-application = {
    description = "Registro de ícones do tray (StatusNotifierWatcher)";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "dbus";
      BusName = "org.kde.StatusNotifierWatcher";
      ExecStart = "${pkgs.indicator-application-gtk3}/libexec/indicator-application/indicator-application-service";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # ==========================================================
  # LLM LOCAL
  # ==========================================================
  # O pacote `ollama` sozinho só entrega o CLI: sem `ollama serve` rodando,
  # todo comando falha ao conectar. O serviço sobe o servidor em
  # 127.0.0.1:11434 e já põe o CLI no PATH. A variante CUDA usa a NVIDIA;
  # o `ollama` puro roda só em CPU. Os modelos ficam em /var/lib/ollama.
  services.ollama = {
    enable = true;
    package = pkgs.ollama-cuda;
  };

  # ==========================================================
  # PERIFÉRICOS
  # ==========================================================
  # O openlogi não funciona só com o binário no PATH: ele fala com o mouse
  # Logitech via /dev/hidraw* e /dev/uinput, que nascem root-only. O pacote já
  # traz a regra de udev pronta (lib/udev/rules.d/70-openlogi.rules, com
  # TAG+="uaccess", sem precisar de grupo), mas `environment.systemPackages` e
  # `users.users.*.packages` NÃO ativam regra de udev — só esta opção ativa.
  #
  # Sem isto o app abre e simplesmente não acha o dispositivo.
  services.udev.packages = [ pkgs.unstable.openlogi ];

  # O agente em background, que é quem aplica DPI/botões/bateria.
  #
  # A unit é escrita à mão aqui de propósito. O pacote traz a dele, mas em
  # share/systemd/user/, e o `systemd.packages` do NixOS só varre
  # etc/systemd/user e lib/systemd/user (nixos/lib/systemd-lib.nix) — o
  # caminho do openlogi não é visto, e o resultado é uma unit VAZIA, sem
  # ExecStart, que falha ao iniciar. Isto aqui é uma cópia do upstream.
  systemd.user.services.openlogi-agent = {
    description = "OpenLogi background agent (Logitech HID++ device control)";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.unstable.openlogi}/bin/openlogi-agent";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Remapeia os botões do G502 X gravando na memória do próprio mouse (Piper /
  # ratbagctl). O libratbag não reconhece o receiver Lightspeed (046d:c547), só
  # o mouse no CABO (046d:c098): configurar plugado, depois usar sem fio.
  # Uso atual: botão do polegar = Alt+K, push-to-talk do Claude Code
  # (~/.claude/keybindings.json). Guia e script para regravar o mouse:
  # docs/g502x-ditado-claude.md e apps/g502x-ditado/configurar.sh.
  services.ratbagd.enable = true;

  # Acesso remoto pelo iPhone. O processo roda dentro da sessão Wayland já
  # autenticada — evita o serviço global do RustDesk, que não recebe o portal
  # de screencast do Wayland. Não cria VPN nem altera a rota do Steam Link.
  systemd.user.services.rustdesk = {
    description = "RustDesk remote desktop host";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.rustdesk}/bin/rustdesk --server";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Screenshots: o Gala salva em ~/Pictures/Screenshots e este serviço copia
  # o arquivo recém-criado para o clipboard Wayland. Assim Print, Shift+Print
  # e Alt+Print preservam os dois comportamentos, sem usar um atalho duplicado
  # que o compositor poderia descartar.
  systemd.user.services.screenshot-keybindings = {
    description = "Configura screenshots salvos pelo Gala";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings screenshot "['Print']"
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings area-screenshot "['<Shift>Print']"
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings window-screenshot "['<Alt>Print']"
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings screenshot-clip '@as []'
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings area-screenshot-clip '@as []'
      ${pkgs.glib}/bin/gsettings set io.elementary.desktop.wm.keybindings window-screenshot-clip '@as []'
      ${pkgs.dconf}/bin/dconf write /io/elementary/screenshot/folder-dir "'/home/kanagawamarcos/Pictures/Screenshots'"
    '';
  };

  systemd.user.services.screenshot-to-clipboard = {
    description = "Copia screenshots salvos para o clipboard";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 2;
    };
    script = ''
      set -eu
      screenshot_dir="$HOME/Pictures/Screenshots"
      ${pkgs.coreutils}/bin/mkdir -p "$screenshot_dir"

      ${pkgs.inotify-tools}/bin/inotifywait -m --quiet \
        -e close_write -e moved_to --format '%w%f' "$screenshot_dir" |
      while IFS= read -r screenshot; do
        case "$screenshot" in
          *.png) mime_type=image/png ;;
          *.jpg|*.jpeg) mime_type=image/jpeg ;;
          *) continue ;;
        esac
        ${pkgs.wl-clipboard}/bin/wl-copy --type "$mime_type" < "$screenshot"
      done
    '';
  };

  # SolidCraft: ~/SolidCraft sincronizada nos dois sentidos com o bucket
  # versionado kanagawa-solidcraft, igual no Mac e no Windows. Sincroniza a cada
  # salvamento e a cada 5 min, para trazer o que veio das outras máquinas. O
  # script é cópia de kanagawa-infra/solidcraft/sync.sh. A credencial, restrita
  # ao bucket, fica em ~/.config/solidcraft-sync, fora deste repo.
  # Restauração e detalhes: docs/solidcraft-s3.md.
  systemd.user.services.solidcraft-s3 = {
    description = "Sincroniza os projetos do SolidCraft com o S3";
    wantedBy = [ "default.target" ];
    path = [ pkgs.rclone pkgs.libnotify ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
    };
    script = ''
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/SolidCraft"
      ${pkgs.inotify-tools}/bin/inotifywait -m -r --quiet \
        -e close_write -e moved_to -e moved_from -e delete "$HOME/SolidCraft" |
      while true; do
        # Falha não derruba o laço: o script avisa e a próxima volta tenta de novo.
        ${pkgs.bash}/bin/bash ${./apps/solidcraft-sync/sync.sh} || true

        # Acorda no próximo salvamento ou depois de 5 min.
        rc=0
        read -r -t 300 _ || rc=$?
        if [ "$rc" = 0 ]; then
          # Junta a rajada de eventos de um mesmo salvamento.
          while read -r -t 2 _; do :; done
        elif [ "$rc" -le 128 ]; then
          exit 1 # o inotifywait morreu; o systemd reinicia
        fi
      done
    '';
  };

  # ==========================================================
  # BROWSERS
  # ==========================================================
  # Backend de voz local do Ledor. A unit é acionada por socket para cada
  # sessão gráfica; assim não há daemon ocioso quando ninguém está logado.
  services.speechd.enable = true;

  programs.firefox.enable = true;

  # LocalSend (alternativa ao AirDrop com o iPhone). Pelo módulo, e não
  # como pacote solto, porque ele abre a porta 53317 TCP/UDP no firewall;
  # sem isso o iPhone não acha o PC.
  programs.localsend.enable = true;

  # ==========================================================
  # SYSTEM PACKAGES
  # ==========================================================
  environment.systemPackages = with pkgs; [
    piper                              # GUI do ratbagd (botões do G502 X; só pelo cabo)
    # Secure Boot: gerar/registrar chaves e conferir assinaturas (Lanzaboote).
    sbctl
    efibootmgr

    # Interface reproduzível para a configuração canônica deste repositório.
    (writeShellScriptBin "nixos" ''
      case "$1" in
        build)
          if [ "$#" -eq 1 ]; then
            exec /run/wrappers/bin/sudo ${config.system.build.nixos-rebuild}/bin/nixos-rebuild \
              switch --flake /home/kanagawamarcos/Git/dotenv#nixos
          fi
          ;;
        clean)
          shift
          exec /run/wrappers/bin/sudo ${pkgs.nix}/bin/nix-collect-garbage -d "$@"
          ;;
      esac

      echo "Uso: nixos {build|clean [opções do nix-collect-garbage]}" >&2
      exit 64
    '')

    # No escopo do sistema, para que a regra Polkit do GParted também seja
    # instalada; assim ele abre normalmente pelo menu no Pantheon/Wayland.
    gparted
    epsonscan2WithNetwork                 # "Epson Scan 2" no menu de aplicativos
    simple-scan                            # interface livre SANE para digitalizar em PDF/imagem
    epsonScannerLauncher                   # atalho "Scanner Epson L3250" no menu
    openmausbot
    openmausbot-desktop
    ledor                               # leitor de EPUBs; ver helper no topo
    vim
    wget
    git
  ];

  # ==========================================================
  # ENVIRONMENT VARIABLES
  # ==========================================================
  environment.variables = {
    # Desativa o colar com botão do meio. No Pantheon (GTK) isso
    # pesa ainda mais do que pesava no KDE.
    GTK_ENABLE_PRIMARY_PASTE = "false";

    # GBM_BACKEND="dri" NÃO vai aqui — como global ele derrubava o
    # desktop. Agora é aplicado só ao orca-slicer/bambu-studio pelo
    # helper `wrapGL` lá em cima.
  };

  environment.sessionVariables = {
    STEAM_EXTRA_COMPAT_TOOLS_PATHS =
      "\${HOME}/.steam/root/compatibilitytools.d";

    # Onde o Android Studio instala o SDK. Precisa estar no ambiente para o
    # Gradle achar a plataforma android-37.1 sem `local.properties` — que é
    # por-máquina e está no .gitignore do voxi-android.
    ANDROID_HOME     = "\${HOME}/Android/Sdk";
    ANDROID_SDK_ROOT = "\${HOME}/Android/Sdk";

    # Backend de captura do HyperFrames. Sem isto a CLI tenta baixar o
    # próprio chrome-headless-shell, que não roda no NixOS (ELF de distro),
    # e então cai no modo screenshot do Chrome do sistema. Ver o helper
    # `hyperframes-headless-shell` no topo do arquivo.
    HYPERFRAMES_BROWSER_PATH =
      "${hyperframes-headless-shell}/bin/chrome-headless-shell";

    # Notas da config antiga, mantidas por contexto:
    # NIXOS_OZONE_WL = "1";
    #   -> faz apps Electron/Chromium rodarem em Wayland nativo. A
    #      sessão AQUI É WAYLAND (ver nota no bloco do Pantheon), então
    #      ligar isto é tecnicamente possível — mas segue desativado de
    #      propósito: era justamente esta variável que quebrava o
    #      kdenlive na config antiga. Os apps Electron rodam via
    #      Xwayland, que funciona. Só mexa se tiver um motivo.
    # KWIN_DRM_USE_EGL_STREAMS = "0";
    #   -> era específico do KWin/KDE. Não existe mais razão no Pantheon.
  };

  # ==========================================================
  # SYSTEM VERSION (NUNCA ALTERAR LEVEMENTE)
  # ==========================================================
  # 26.05 = versão em que ESTA máquina foi instalada.
  # A config antiga tinha 25.11; copiar aquele valor para cá estaria
  # ERRADO — este campo descreve a instalação, não o nixpkgs.
  system.stateVersion = "26.05";
}
