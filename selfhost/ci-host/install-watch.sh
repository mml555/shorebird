#!/bin/bash
# Installs gha-watch for the user running this (oem on ci-build). No root, no sudo.
# Copies bin/gha-watch to ~/.local/bin, adds a cron entry (every 10 minutes), makes an
# empty 0600 ~/.config/gha-watch.env for the optional GH_TOKEN, and adds a login snippet
# that prints the current warnings. Idempotent: rerun after changing bin/gha-watch.
# Remove: delete the "# gha-watch" cron line (crontab -e), the "# gha-watch begin/end"
# block in ~/.profile or ~/.bash_profile, and ~/.local/bin/gha-watch.
set -euo pipefail
# The watcher, its cron line and the login snippet belong on ci-build. On a Mac this
# would add a cron entry nobody wants (and BSD install has no -D), so refuse first.
if [[ $(uname -s) != Linux ]]; then
  echo "install-watch: this installs gha-watch on ci-build (Linux), as oem; this machine is $(uname -s), so nothing was changed." >&2
  echo "install-watch: run it there, from a checkout on ci-build: ssh ci-build 'cd ~/sb-ci-host && git pull --ff-only && bash selfhost/ci-host/install-watch.sh'" >&2
  exit 2
fi
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mkdir -p "$HOME/.local/bin"
install -m 0755 "$here/bin/gha-watch" "$HOME/.local/bin/gha-watch"

# Never rewrite a crontab we could not read: only "no crontab" means start empty.
if cur=$(crontab -l 2>&1); then
  :
elif [[ $cur == *"no crontab for"* ]]; then
  cur=
else
  echo "install-watch: crontab -l failed ($cur); not touching the crontab" >&2
  exit 1
fi
line="*/10 * * * * $HOME/.local/bin/gha-watch >/dev/null 2>&1 # gha-watch"
{ [[ -n $cur ]] && grep -v '# gha-watch$' <<<"$cur" || true; echo "$line"; } | crontab -

cfg=${XDG_CONFIG_HOME:-$HOME/.config}/gha-watch.env
if [[ ! -e $cfg ]]; then
  mkdir -p "$(dirname "$cfg")"
  (umask 077; : >"$cfg")
fi

# Show the warnings to a human at login (interactive shells only). Bash reads the first of
# these that exists. The block is replaced on every run, so an old version is updated.
prof=$HOME/.profile
for f in "$HOME/.bash_profile" "$HOME/.bash_login"; do [[ -e $f ]] && { prof=$f; break; }; done
touch "$prof"
if grep -q '^# gha-watch begin' "$prof"; then
  sed -i.orig '/^# gha-watch begin/,/^# gha-watch end/d' "$prof" && rm -f "$prof.orig"
fi
# Start the block on its own line even when the file does not end in a newline.
[[ -s $prof && -n $(tail -c1 "$prof") ]] && echo >>"$prof"
cat >>"$prof" <<'SNIP'
# gha-watch begin
case $- in *i*) [ -x "$HOME/.local/bin/gha-watch" ] && "$HOME/.local/bin/gha-watch" --show ;; esac
# gha-watch end
SNIP
echo "installed: $HOME/.local/bin/gha-watch, cron every 10 min, warnings in ~/.local/state/gha-watch/{current,warnings.log}"
