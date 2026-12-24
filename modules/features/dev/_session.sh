# Read by modules/features/dev/sessions.nix: the session command.

usage() {
  cat <<'EOF'
Lend the current folder to a server: Mutagen keeps it in sync with ~/sessions/<name> there,
where Claude runs in tmux (`sandbox claude --rc`), so the work goes on with this machine off and can be picked up from
another one. The tmux session's first window holds a chat over a small lazygit pane (then a shell); each
further chat gets a window.

  session start [name]   from the project folder: link it, open the session there, attach
  session attach [name]  back into the session; reopens it with a fresh chat if it ended
  session chat [name]    one more chat in the running session (old ones: /resume in Claude)
  session join <name>    on another machine: a copy in ~/sessions/<name>, linked to the same one
  session leave [name]   end that copy (do this before `end` on the first machine)
  session end [name]     wait for the last changes, unlink, stop Claude, remove the server's copy
  session list

The server is the first one this host may SSH to that lists dev; SESSION_SERVER picks another.
EOF
}

server=${SESSION_SERVER:-$DEFAULT_SERVER}
cmd=${1:-}
[ $# -gt 0 ] && shift

# Mutagen and tmux both want plain names
name=$(basename "${1:-$PWD}" | tr -c '[:alnum:]-\n' '-')
case $name in [[:alpha:]]*) ;; *) name="s-$name" ;; esac
remote="sessions/$name"

link() {
  if mutagen sync list "$name" >/dev/null 2>&1; then
    echo "session: $name is linked already; session attach $name" >&2
    exit 1
  fi
  # Mutagen makes the folder, not its parents
  ssh "$server" "mkdir -p \"\$HOME/sessions\""
  mutagen sync create --name "$name" --label session="$name" \
    "${IGNORED[@]/#/--ignore=}" \
    "$1" "$server:$remote"
  mutagen sync flush "$name"
}
# remotes from outside the folder's .git/config (a system include) don't travel with it; git on the server
# includes ~/sessions/.gitconfig, which gives them to this session's copy
share_remotes() {
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || return 0
  git -C "$1" config --show-scope --get-regexp '^remote\.' | awk '$1 != "local" { print $2, $3 }' |
    ssh "$server" "f=\"\$HOME/sessions/.$name.gitconfig\"; rm -f \"\$f\"
      while read -r k v; do git config -f \"\$f\" --add \"\$k\" \"\$v\"; done
      [ ! -e \"\$f\" ] || git config -f \"\$HOME/sessions/.gitconfig\" 'includeIf.gitdir:~/sessions/$name/.path' \"\$f\""
}
# on the server, in the session's folder; "=": exact, or `axon` finds `axon-docs`. Each window goes there itself:
# the folder tmux's server was started in may be deleted since, and then 3.7 to 3.8a open every window in that, despite -c
go="cd \"\$HOME/$remote\" &&"
chat="tmux new-window -t '=$name:' -n claude '$go sandbox claude --rc'"
open="tmux has-session -t '=$name' 2>/dev/null || {
  tmux new-session -d -s '$name' -n claude '$go sandbox claude --rc' &&
  tmux split-window -d -v -l 5 -t '=$name:claude' '$go { command -v lazygit >/dev/null && lazygit; exec \$SHELL; }'; }"
on_server() {
  exec ssh -t "$server" "cd \"\$HOME/$remote\" && { $1; } && exec tmux attach -t '=$name'"
}

case $cmd in
  start)
    link "$PWD"
    share_remotes "$PWD"
    on_server "$open"
    ;;
  attach) on_server "$open" ;;
  chat) on_server "$chat" ;;
  join)
    [ $# -gt 0 ] || { echo "session join: which session? (session list)" >&2; exit 2; }
    mkdir -p "$HOME/$remote"
    link "$HOME/$remote"
    on_server "$open"
    ;;
  leave)
    mutagen sync flush "$name"
    mutagen sync terminate "$name"
    rm -rf "${HOME:?}/$remote"
    ;;
  end)
    mutagen sync flush "$name"
    mutagen sync terminate "$name"
    ssh "$server" "tmux kill-session -t '$name' 2>/dev/null; rm -rf \"\$HOME/$remote\" \"\$HOME/sessions/.$name.gitconfig\"
      git config -f \"\$HOME/sessions/.gitconfig\" --remove-section 'includeIf.gitdir:~/sessions/$name/' 2>/dev/null || true"
    ;;
  list)
    mutagen sync list --label-selector session
    ssh "$server" "tmux ls 2>/dev/null || echo 'no sessions on $server'"
    ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
