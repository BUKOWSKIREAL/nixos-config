{ writeShellApplication, fzf, gawk, git, jq, curl }:

writeShellApplication {
  name = "nix-apps";
  runtimeInputs = [ fzf gawk git jq curl ];
  text = builtins.readFile ./nix-apps.sh;
}
