{ pkgs, ... }:
{
  home.packages = [
    pkgs.google-antigravity-cli # comando: agy
  ];

  home.file = {
    ".gemini/config/skills/learn-anything/SKILL.md".source = ./skills/learn-anything/SKILL.md;
    ".gemini/config/skills/commit-message/SKILL.md".source = ./skills/commit-message/SKILL.md;
  };
}
