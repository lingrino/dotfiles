#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

cm=$(command -v chezmoi)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
src=$tmp/source

# include new files and skip deleted files
while IFS= read -r -d '' file; do
    [[ -f $file ]] || continue
    mkdir -p "$src/$(dirname "$file")"
    cp "$file" "$src/$file"
done < <(git ls-files -z --cached --others --exclude-standard -- .chezmoiroot home)

cat >"$tmp/op" <<'OP'
#!/bin/sh
test "$1" = read || exit 1
touch "$HOME/vault-read"
# test keys with and without trailing newlines
case "$*" in
    *publickey*) printf 'fixture\n\n' ;;
    *) printf fixture ;;
esac
OP
chmod +x "$tmp/op"

render() {
    env -i HOME="$dest" USER=fixture PATH="$tmp:/usr/bin:/bin" OP_SERVICE_ACCOUNT_TOKEN=fixture \
        "$cm" --no-tty --no-pager --destination "$dest" --config "$config" "$@"
}

check_spacing() {
    local bad
    bad=$(render dump --format=json | jq -r --rawfile config "$config" '
        .["chezmoi.yaml"] = {contents: $config}
        | to_entries[]
        | select(.value.contents // "" | length > 0)
        | select(.value.contents | startswith("\n") or contains("\n\n\n")
            or endswith("\n\n") or (endswith("\n") | not) or test("[ \t]+\n"))
        | .key
    ')
    if [[ -n $bad ]]; then
        printf 'Unexpected whitespace in %s files\n%s\n' "$machine" "$bad" >&2
        exit 1
    fi
}

check_local() {
    local source=$dest/.local/share/dotfiles live=$dest/.config/local
    mkdir -p "$source/"{exact_git,exact_bin}
    printf '[user]\n    name = fixture-{{ .machine }}\n' >"$source/exact_git/config.tmpl"
    printf '#!/bin/sh\n' >"$source/exact_bin/executable_tool"
    render apply --exclude=scripts "$live"
    grep -q 'name = fixture-work' "$live/git/config"
    [[ -x $live/bin/tool && ! -L $live/git/config ]]

    # changes should show up in the diff before they go live
    printf '[user]\n    name = fixture-updated\n' >"$source/exact_git/config.tmpl"
    rm "$source/exact_bin/executable_tool"
    render diff --recursive "$live" >"$tmp/preview"
    grep -q 'fixture-updated' "$tmp/preview"
    grep -q 'name = fixture-work' "$live/git/config"
    render apply --exclude=scripts "$live"
    cmp "$source/exact_git/config.tmpl" "$live/git/config"
    [[ ! -e $live/bin/tool ]]

    # keep local files out of the repo even with a recursive add
    render add --dry-run --verbose "$live" >"$tmp/add" 2>&1 || true
    grep -q 'ignoring .config/local' "$tmp/add"
    if grep -q 'fixture-updated' "$tmp/add"; then
        echo "chezmoi add would expose private settings" >&2
        exit 1
    fi

    mv "$source" "$tmp/hidden"
    if render apply --exclude=scripts "$live" >"$tmp/missing" 2>&1; then
        echo "The work profile accepted a missing local source" >&2
        exit 1
    fi
    grep -q 'Restore the local Git config' "$tmp/missing"
    cmp "$tmp/hidden/exact_git/config.tmpl" "$live/git/config"
    mv "$tmp/hidden" "$source"
}

cd "$src"
for machine in personal mini work; do
    dest=$tmp/$machine
    config=$dest/.config/chezmoi/chezmoi.yaml
    mkdir -p "$dest/.config/"{chezmoi,git,unrelated}
    touch "$dest/.config/git/stale" "$dest/.config/unrelated/keep"

    printf 'data:\n  machine: %s\n' "$machine" >"$config"
    render init --source "$src" --apply=false

    if [[ $machine == work ]]; then
        check_local
    fi

    check_spacing
    render cat "$dest/.config/homebrew/Brewfile" | cmp - "$src/home/.chezmoitemplates/Brewfile_$machine"
    render diff --dry-run --exclude= >"$tmp/diff"
    grep -q '^diff --git a/.config/git/stale ' "$tmp/diff"
    if grep -q '^diff --git a/.config/unrelated' "$tmp/diff"; then
        echo "Unexpected change outside managed directories" >&2
        exit 1
    fi

    if [[ $machine == work ]]; then
        [[ ! -e $dest/vault-read ]]
        grep -q '^+  path = ../local/git/config$' "$tmp/diff"
        if grep -Eq '^\+(brew bundle cleanup|brew upgrade|set_name |set_dns )|^diff --git a/\.(aws|ssh)/' "$tmp/diff"; then
            echo "Unexpected work profile change" >&2
            exit 1
        fi
    else
        [[ -e $dest/vault-read ]]
        grep -q '^+brew bundle cleanup ' "$tmp/diff"
    fi
    echo "$machine passed"
done
