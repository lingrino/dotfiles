# dotfiles

configured with [twpayne/chezmoi](https://github.com/twpayne/chezmoi)

## setup

from the repo root, run `chezmoi init --source "$PWD"` and choose a machine.

- `personal` and `mini` use `dot` to pull and apply. they check for unmanaged
  files and clean up packages outside the Brewfile.
- `work` uses `dot` to apply the local checkout. it keeps extra packages
  and leaves unrelated files alone outside `exact_` directories.

the first update on personal and mini needs the new machine flags. run these
commands once in fish.

```fish
dot --apply=false
chezmoi init
chezmoi diff --exclude=
```

check the removals, including the old `~/.config/homebrew/Brewfile_*` copies,
then run `chezmoi apply`. after that, use `dot` as usual.

## local files

on work, keep private files in `~/.local/share/dotfiles/` and back them up
separately. restore this directory before applying on a new machine. it needs
`exact_git/config` or `exact_git/config.tmpl`.

edit the files there using the usual chezmoi names. `chezmoi diff` previews
changes and `dot` installs them under `~/.config/local/`. the installed directory
is exact. see the [template](home/private_dot_config/.chezmoiexternal.yaml.tmpl)
for how it works. diffs and archives can contain private data.

## tests

run `tests/profiles.sh` to check all three machines in temporary home
directories with a fake 1Password CLI.
