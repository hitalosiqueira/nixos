{ pkgs, ... }:
{
  home.packages = [
    pkgs.google-antigravity-cli # comando: agy
  ];

  home.file = {
    ".gemini/config/GEMINI.md".source = ./GEMINI.md;
    ".gemini/config/skills/learn-anything/SKILL.md".source = ./skills/learn-anything/SKILL.md;
    ".gemini/config/skills/commit-message/SKILL.md".source = ./skills/commit-message/SKILL.md;
    ".gemini/config/skills/vault-projects/SKILL.md".source = ./skills/vault-projects/SKILL.md;
  };
}
