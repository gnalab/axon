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

# dotfiles are links into the checkout: each file goes in read-only by its real path
config="${XDG_CONFIG_HOME:-$HOME/.config}"
opts=()
mirror() {
  local from=$1 to=$2 rel target
  [ -d "$from" ] || return 0
  while IFS= read -r rel; do
    target="$to/$rel"
    # via --settings, so it wins over ~/.claude/settings.json, which stays writable for a session
    [ "$from/$rel" = "$config/claude/settings.json" ] && target=/home/sandbox/.config/claude/settings.json
    opts+=(--volume "$(readlink -f "$from/$rel"):$target:ro")
  done < <(find -L "$from" -type f -printf '%P\n')
}
mirror "$config/claude" /home/sandbox/.claude
# the status line Claude Code runs keeps its own place
mirror "$config/ccstatusline" /home/sandbox/.config/ccstatusline
# git's global ignore only: its config would sign commits with a key that isn't in here
[ -e "$config/git/ignore" ] \
  && opts+=(--volume "$(readlink -f "$config/git/ignore"):/home/sandbox/.config/git/ignore:ro")

# keys tools in here need (CONTEXT7_API_KEY=…), kept outside the dotfiles: they go public
secrets="$config/sandbox/secrets.env"
[ -f "$secrets" ] && opts+=(--env-file "$secrets")

args=("$@")
if [ "${1:-}" = claude ]; then
  args=(claude)
  [ -e "$config/claude/settings.json" ] \
    && args+=(--settings /home/sandbox/.config/claude/settings.json)
  # "=": the option takes several values and would swallow a subcommand (setup-token)
  [ -e "$config/claude/mcp.json" ] && args+=(--mcp-config=/home/sandbox/.claude/mcp.json)
  args+=("${@:2}")
fi

# the host's store, read-only, and its daemon: builds share the host's cache
exec docker run --rm -it \
  "${DNS[@]}" \
  --volume /nix/store:/nix/store:ro \
  --volume /nix/var/nix/daemon-socket:/nix/var/nix/daemon-socket \
  --volume "$PWD:$PWD" \
  --volume "$state:/home/sandbox" \
  "${opts[@]}" \
  --workdir "$PWD" \
  "$IMAGE_NAME" "${args[@]:-bash}"
