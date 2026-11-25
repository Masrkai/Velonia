# Langs/julia.nix
{
  pkgs,
  options,
  ...
}: {
  environment.systemPackages = [pkgs.julia-bin];

  programs.nix-ld.enable = true;
}
# Note on using julia, since nix can't reliably manage julia packages.
# you are sadly needed to provide a shell and to provide a nix-ld inside the expression.
# in the current state of things (26.05) release there is no support for package/library
# installation like python, there is a way but it's so immature and using it with GC
# always results in rebuilding and that's not okay in my playbook
