{ pkgs, ... }:

{

  # Set regulatory domain
  boot.extraModprobeConfig = ''
    options cfg80211 ieee80211_regdom=US
  '';

  hardware = {
      wirelessRegulatoryDatabase = true;
      firmware = with pkgs; [
      wireless-regdb
      linux-firmware
      ];
    };

}