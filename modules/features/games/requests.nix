# Questarr at game-requests.<domain>: requests games, searches the indexers and fetches them through qBittorrent.
# Reach: tailnet, the gateway's login and Questarr's own.
# In its UI only: its links to the indexers and qBittorrent, import and release-profile settings and requests, in its state folder, backed up.
# By hand: in its settings, Library Root /server/games/staging, Transfer Mode Copy, Naming Pattern `{Platform}/{Title} ({Year})`, auto-delete after import.
{ lib, ... }:
{
  flake.modules.nixos.games =
    { config, pkgs, ... }:
    let
      inherit (config.axon) hasSecret host spaces;
      inherit (config.axon.services.game-requests) route;
      port = 5100;
      uid = 402;
      state = "/var/lib/questarr";
      staging = "${spaces.games.path}/staging";
      library = "${spaces.games.path}/library";
      downloads = "${spaces.media.path}/downloads";
      twitch = [
        "twitch/client-id"
        "twitch/client-secret"
      ];
      igdb = lib.all hasSecret twitch;
      ph = config.sops.placeholder;
      units = [
        "docker-questarr"
        "games-pack"
      ];

      pack = pkgs.writeShellApplication {
        name = "games-pack";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.gnutar
        ];
        runtimeEnv = {
          STAGING = staging;
          LIBRARY = library;
          SPACE = spaces.games.path;
          LIMIT = lib.defaultTo "" spaces.games.limit;
        };
        text = builtins.readFile ./_pack.sh;
      };
    in
    lib.mkIf (lib.elem "downloads" host.features) {
      # ── service ────────
      virtualisation.oci-containers.containers.questarr = {
        image = "ghcr.io/doezer/questarr:v1.7.1@sha256:503af612f9eba796707585bdf83b7db1d65a53a95d325bb44f5c31e47150624e";
        # reaches Prowlarr on 127.0.0.1 and qBittorrent in the VPN namespace, as the arr apps do
        networks = [ "host" ];
        environment = {
          HOST = "127.0.0.1";
          PORT = toString port;
          PUID = toString uid;
          PGID = toString config.users.groups.games.gid;
          APP_URL = route.origin;
          # the gateway proxies from 127.0.0.1; its login's rate limit then counts per client
          TRUST_PROXY = "loopback";
        };
        environmentFiles = lib.optional igdb config.sops.templates."questarr.env".path;
        volumes = [
          "${state}:/app/data"
          "${staging}:${staging}"
          # qBittorrent's finished downloads, at the path it reports them by
          "${downloads}:${downloads}:ro"
        ];
      };

      users.users.questarr = {
        isSystemUser = true;
        inherit uid;
        group = "games";
      };

      # ── units ────────
      # Questarr imports a folder per game (a file for a single-file release) and can't archive; GameVault lists only files
      systemd.services.games-pack = {
        description = "Pack Questarr's imported games for GameVault";
        serviceConfig = {
          Type = "oneshot";
          User = "questarr";
          Group = "games";
          # GameVault removes what it lists through the group
          UMask = "0002";
          ExecStart = lib.getExe pack;
        };
      };

      # Questarr has no event after an import: a new folder starts it, and the script waits until it settles
      systemd.paths.games-pack = {
        wantedBy = [ "paths.target" ];
        # the watch must sit on the space, not on the folder under its mount point
        unitConfig.RequiresMountsFor = [ staging ];
        pathConfig.PathChanged = [
          staging
          "${staging}/PC"
        ];
      };

      # what arrives while it runs, or in another platform's folder
      systemd.timers.games-pack = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "10min";
          OnUnitActiveSec = "1h";
        };
      };

      # ── secrets ────────
      sops.secrets = lib.mkIf igdb (lib.genAttrs twitch (_: { }));
      sops.templates."questarr.env" = lib.mkIf igdb {
        content = ''
          IGDB_CLIENT_ID=${ph."twitch/client-id"}
          IGDB_CLIENT_SECRET=${ph."twitch/client-secret"}
        '';
        restartUnits = [ "docker-questarr.service" ];
      };

      # ── data ────────
      axon.persist.state.directories = [
        {
          directory = state;
          user = "questarr";
          group = "games";
          mode = "0750";
        }
      ];

      axon.spaces.games = { inherit units; };
      axon.spaces.media.units = [ "docker-questarr" ];

      axon.folders = {
        ${staging} = {
          user = "questarr";
          group = "games";
          mode = "2770";
          inherit units;
        };
        ${library}.units = [ "games-pack" ];
        ${downloads}.units = [ "docker-questarr" ];
      };

      # ── registration ────────
      axon.services.game-requests = {
        inherit units;
        # /api/health answers only GET without a login, and the probes send HEAD
        route.port = port;
        dashboard = {
          name = "Questarr";
          group = "Games";
          order = 2;
          icon = "questarr.png";
          key = true;
        };
        backup.paths = [ state ];
      };

      # ── checks ────────
      warnings =
        lib.optional (!igdb)
          "hosts/${host.name}/secrets.json: no twitch/client-id and twitch/client-secret, so Questarr asks for them in its UI; add them with `just secrets ${host.name}`";
    };
}
