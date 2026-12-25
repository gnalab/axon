# Read by modules/features/dev/sandbox.nix: the sandbox command.

# the user's rootless daemon; DOCKER_HOST is only set where a shell started this
export DOCKER_HOST="${DOCKER_HOST:-unix://${XDG_RUNTIME_DIR:-/run/user/$UID}/docker.sock}"

# load this version's image once and drop older ones; docker refuses one a running sandbox holds
if ! docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
  "$IMAGE_STREAM" | docker load >/dev/null
  docker image ls sandbox --format '{{.Repository}}:{{.Tag}}' | grep -vxF "$IMAGE_NAME" \
    | xargs -r docker image rm >/dev/null 2>&1 || true
fi

# the container's home: Claude's login, shell history
state="${XDG_DATA_HOME:-$HOME/.local/share}/sandbox"
mkdir -p "$state"

config="${XDG_CONFIG_HOME:-$HOME/.config}"
project=$(basename "$PWD")

# the agents' files from a folder of their own (claude-dir holds its path): shared/ for every project,
# projects/<name>/ as this project's .claude; only for a project that has a folder there
agents=""
if [ -f "$config/sandbox/claude-dir" ]; then
  dir=$(head -n 1 "$config/sandbox/claude-dir")
  if [ ! -d "$dir" ]; then
    echo "sandbox: $config/sandbox/claude-dir: $dir doesn't exist" >&2
    exit 1
  fi
  [ -d "$dir/projects/$project" ] && agents=$(readlink -f "$dir")
fi

# dotfiles are links into the checkout: each file goes in read-only by its real path
opts=()
mirror() {
  local from=$1 to=$2 skip=${3:-} rel target
  [ -d "$from" ] || return 0
  while IFS= read -r rel; do
    [[ -n $skip && $rel =~ $skip ]] && continue
    target="$to/$rel"
    # via --settings, so it wins over ~/.claude/settings.json, which stays writable for a session
    [ "$from/$rel" = "$config/claude/settings.json" ] && target=/home/sandbox/.config/claude/settings.json
    opts+=(--volume "$(readlink -f "$from/$rel"):$target:ro")
  done < <(find -L "$from" -type f -printf '%P\n')
}
# a file can't be mounted inside a read-only folder, nor two on one place: the agents' folder wins
mirror "$config/claude" /home/sandbox/.claude "${agents:+^(CLAUDE\.md$|(agents|rules|forms|memory)/)}"
# the status line Claude Code runs keeps its own place
mirror "$config/ccstatusline" /home/sandbox/.config/ccstatusline
# git's global ignore only: its config would sign commits with a key that isn't in here
[ -e "$config/git/ignore" ] \
  && opts+=(--volume "$(readlink -f "$config/git/ignore"):/home/sandbox/.config/git/ignore:ro")

# keys tools in here need (CONTEXT7_API_KEY=…), kept outside the dotfiles: they go public
secrets="$config/sandbox/secrets.env"
[ -f "$secrets" ] && opts+=(--env-file "$secrets")

if [ -n "$agents" ]; then
  # whole folders, so a session can't add files beside them; the rest of ~/.claude stays writable
  opts+=(--volume "$agents/shared/CLAUDE.md:/home/sandbox/.claude/CLAUDE.md:ro")
  for name in agents rules forms memory; do
    opts+=(--volume "$agents/shared/$name:/home/sandbox/.claude/$name:ro")
  done
  # exchange stays the host's: files arrive there by sync
  mkdir -p "$PWD/.claude/exchange"
  opts+=(
    --volume "$agents/projects/$project:$PWD/.claude"
    --volume "$PWD/.claude/exchange:$PWD/.claude/exchange"
    --env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1
  )
fi

# extra folders for one project, read-only: a line `<project> <folder on the host> <folder in here>`
mounts="$config/sandbox/mounts"
if [ -f "$mounts" ]; then
  while read -r name from to || [ -n "$name" ]; do
    [ "$name" = "$project" ] || continue
    from=${from/#\~/$HOME}
    to=${to/#\~//home/sandbox}
    if [ -z "$to" ] || [ ! -d "$from" ]; then
      echo "sandbox: $mounts: '$name $from $to' needs a folder on the host that exists, then one in here" >&2
      exit 1
    fi
    opts+=(--volume "$(readlink -f "$from"):$to:ro")
  done <"$mounts"
fi

args=("$@")
if [ "${1:-}" = claude ]; then
  args=(claude)
  [ -e "$config/claude/settings.json" ] \
    && args+=(--settings /home/sandbox/.config/claude/settings.json)
  # "=": the option takes several values and would swallow a subcommand (setup-token)
  [ -e "$config/claude/mcp.json" ] && args+=(--mcp-config=/home/sandbox/.claude/mcp.json)
  args+=("${@:2}")
fi

# --init: tini as PID 1 reaps finished processes, which claude as PID 1 leaves as zombies
# the host's store, read-only, and its daemon: builds share the host's cache
exec docker run --rm -it --init \
  "${DNS[@]}" \
  --volume /nix/store:/nix/store:ro \
  --volume /nix/var/nix/daemon-socket:/nix/var/nix/daemon-socket \
  --volume "$PWD:$PWD" \
  --volume "$state:/home/sandbox" \
  "${opts[@]}" \
  --workdir "$PWD" \
  "$IMAGE_NAME" "${args[@]:-bash}"
