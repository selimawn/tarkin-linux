# ASUS Tarkin, MT8189. Depthcharge loads the external kernel and initramfs.
{ pkgs, ... }:
{
  nixpkgs.hostPlatform = "aarch64-linux";
  system.stateVersion = "26.05";
  boot.kernel.enable = false;
  boot.initrd.enable = false;
  boot.loader.external.enable = true;
  boot.loader.external.installHook = pkgs.writeShellScript "tarkin-boot" "exit 0";
  system.systemBuilderCommands = ''
    ln -s /opt/tarkin $out/kernel-modules
  '';
  fileSystems."/" = {
    device = "/dev/disk/by-partuuid/7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b004";
    fsType = "ext4";
  };
  # The external MT8189 kernel has a 39-bit VA and at most 24 mmap bits.
  environment.etc."sysctl.d/55-nixos-aslr-entropy.conf".enable = false;
  boot.kernel.sysctl."vm.mmap_rnd_bits" = 24;
  # ChromeOS uses a static usermode helper. Preload the firewall's kernel
  # modules before nftables starts, including the IPv4/IPv6 reverse path check.
  environment.etc."modules-load.d/tarkin.conf".text = ''
    nf_tables
    nft_fib_inet
    nft_fib_ipv4
    nft_fib_ipv6
    nft_ct
    nft_reject_inet
    nft_limit
    nft_log
  '';
  powerManagement.cpuFreqGovernor = "schedutil";
  boot.extraModprobeConfig = "options mt7925e disable_aspm=1";
  networking.networkmanager.settings."connection-tarkin-mt7925" = {
    match-device = "driver:mt7925e";
    "wifi.powersave" = 2;
  };
  networking.nftables.enable = true;
  networking.hostName = "tarkin";
  networking.networkmanager.enable = true;
  time.timeZone = "Europe/Paris";
  i18n.defaultLocale = "fr_FR.UTF-8";
  console.keyMap = "fr";
  users.users.tarkin = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "audio" "video" ];
    hashedPasswordFile = "/etc/tarkin-password.hash";
  };
  environment.systemPackages = [
    pkgs.nano pkgs.iw
    (pkgs.writeShellScriptBin "cgpt" ''
      exec ${pkgs.stdenv.cc.bintools.dynamicLinker} --library-path ${pkgs.lib.getLib pkgs.util-linux}/lib /opt/tarkin/cgpt "$@"
    '')
    (pkgs.writeShellScriptBin "tarkin-boot" ''
      exec ${pkgs.runtimeShell} /opt/tarkin/tarkin-boot "$@"
    '')
  ];
  nix.nixPath = [
    "nixpkgs=https://releases.nixos.org/nixos/26.05/nixos-26.05.16309.505a3d0ea1cf/nixexprs.tar.xz"
    "nixos-config=/etc/nixos/configuration.nix"
  ];
}
