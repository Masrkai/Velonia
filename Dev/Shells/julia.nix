{pkgs ? import <nixpkgs> {}}:
(pkgs.buildFHSEnv {
  name = "julia-fhs";
  targetPkgs = pkgs:
    with pkgs; [
      julia-bin
      libGL glib cairo pango fontconfig freetype
      xorg.libX11 xorg.libXt xorg.libXrender xorg.libXext
      zlib openssl dejavu_fonts liberation_ttf
    ];
  runScript = "julia";
}).env
