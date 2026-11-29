# ThinkPad-only workaround for rtw89 Wi-Fi state after suspend.
{ config, lib, pkgs, ... }:

lib.mkIf config.hardware.isThinkPad {
  # Unload the driver before sleep, reload it after resume
  systemd.services.rtw89-sleep = {
    description = "Reload rtw89 Wi-Fi driver around suspend";
    before = [ "sleep.target" ];
    wantedBy = [ "sleep.target" ];
    unitConfig.StopWhenUnneeded = true;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.kmod}/bin/modprobe -r rtw89_8852ae";
      ExecStop = [
        "${pkgs.coreutils}/bin/sleep 1"
        "${pkgs.kmod}/bin/modprobe rtw89_8852ae"
      ];
    };
  };

  # Reduce the chance of the bad state in the first place
  boot.extraModprobeConfig = ''
    options rtw89_core disable_ps_mode=y
    options rtw89_pci disable_aspm_l1=y disable_aspm_l1ss=y disable_clkreq=y
  '';

  networking.networkmanager.wifi.powersave = false;
}
