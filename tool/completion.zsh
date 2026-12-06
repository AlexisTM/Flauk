# Source from ~/.zshrc. zsh's make completion only reads targets written in the
# Makefile; this makes it ask make itself, so flauk's generated targets complete too.
zstyle ':completion:*:*:make:*:targets' call-command true
