# n8n at automation.<domain>: workflows that tie the services together.
# Reach: tailnet, the gateway's login and n8n's own.
# In its UI only: all but the workflows, in its database and key, backed up with its state folder.
# By hand: make the owner account on the first visit.
{ lib, ... }:
{
  flake.modules.nixos.automation =
    { config, pkgs, ... }:
    let
      inherit (config.axon) host hostsWith reach;
      inherit (config.axon.services.automation) route;
      state = "/var/lib/private/n8n";
      monitor = lib.findFirst (_: true) null (lib.attrNames (hostsWith "monitoring"));
      # n8n's DynamicUser can't read the checkout under the user's 0700 home: root copies the files
      # here first, later ones replacing earlier ones of the same name
      copied = "/run/n8n-import";
      dirs = map (home: "${home}/.config/n8n/workflows") (lib.reverseList config.axon.dotfiles);

      secret = name: "${name}/api-key";
      # every service's API key in secrets.json, also of one on another host
      keys = lib.attrNames (lib.filterAttrs (_: area: area ? "api-key") config.axon.secrets);
      envName = name: suffix: "${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name)}_${suffix}";

      copy = pkgs.writeShellApplication {
        name = "n8n-copy-workflows";
        text = ''
          shopt -s nullglob
          for dir in ${lib.escapeShellArgs dirs}; do
            for file in "$dir"/*.json; do
              install -m 0444 "$file" ${copied}/
            done
          done
        '';
      };
      # an import overwrites UI edits; a deleted file's workflow stays in n8n
      load = pkgs.writeShellApplication {
        name = "n8n-import";
        runtimeInputs = [
          config.services.n8n.package
          pkgs.jq
        ];
        text = ''
          shopt -s nullglob
          # n8n skips such a file with only a warning, and gives one without an id a new copy each time
          for file in ${copied}/*.json; do
            if ! jq -e 'type == "object" and (.id | type) == "string" and has("nodes") and has("connections")' "$file" >/dev/null; then
              # critical, so it is mailed: the workflow isn't running
              echo "<2>$(basename "$file"): not a workflow with id, nodes and connections, skipped"
              rm "$file"
            fi
          done
          files=(${copied}/*.json)
          if [ ''${#files[@]} -gt 0 ]; then
            # it deactivates every workflow it imports
            n8n import:workflow --separate --input=${copied}
            for file in "''${files[@]}"; do
              if jq -e '.active == true' "$file" >/dev/null; then
                n8n publish:workflow --id="$(jq -r .id "$file")"
              fi
            done
          fi
        '';
      };
    in
    {
      # ── service ────────
      services.n8n = {
        enable = true;
        environment = {
          N8N_LISTEN_ADDRESS = "127.0.0.1";
          N8N_WEBHOOK_URL = route.origin;
          # the gateway: client addresses come from X-Forwarded-For
          N8N_PROXY_HOPS = 1;
          # its AI workflow builder, on by default, asks for a model; none is set up
          N8N_DISABLED_MODULES = "instance-ai";
          # its text lines carry no level, so its warnings and errors would count as info
          N8N_LOG_FORMAT = "json";
          # workflow nodes read the API keys and addresses below as {{ $env.X }}
          N8N_BLOCK_ENV_ACCESS_IN_NODE = false;
          # its current default; unset, it warns on every start that the default turns false later
          N8N_UNVERIFIED_PACKAGES_ENABLED = true;
          AXON_HOST = host.name;
        }
        # every service's address, also of one on another server
        // lib.mapAttrs' (name: url: lib.nameValuePair (envName name "URL") url) reach
        # Prometheus has no route: its host answers on the overlay
        // lib.optionalAttrs (monitor != null) {
          PROMETHEUS_URL = "http://${
            if monitor == host.name then "127.0.0.1" else monitor
          }:${toString config.services.prometheus.port}";
        };
      };
      # n8n's build tool only; marked insecure, it stops n8n from evaluating. The line goes once
      # n8n builds with a newer pnpm
      nixpkgs.config.permittedInsecurePackages = [ "pnpm-11.27.0" ];

      # ── units ────────
      # on every start, or n8n keeps the workflows it started with; a failed import (-) doesn't stop it
      systemd.services.n8n.serviceConfig = {
        EnvironmentFile = lib.mkIf (keys != [ ]) config.sops.templates."n8n.env".path;
        RuntimeDirectory = "n8n-import";
        ExecStartPre = [
          "+${lib.getExe copy}"
          "-${lib.getExe load}"
        ];
        # the import takes about 5 s per workflow
        TimeoutStartSec = "10min";
      };
      systemd.paths.n8n-workflows = {
        wantedBy = [ "paths.target" ];
        pathConfig.PathChanged = dirs;
      };
      systemd.services.n8n-workflows = {
        description = "Restart n8n on new workflow files";
        serviceConfig = {
          Type = "oneshot";
          # its restart imports them first
          ExecStart = "${pkgs.systemd}/bin/systemctl restart n8n.service";
        };
      };

      # ── secrets ────────
      sops.secrets = lib.genAttrs (map secret keys) (_: { });
      sops.templates."n8n.env" = lib.mkIf (keys != [ ]) {
        content = lib.concatMapStrings (
          name: "${envName name "API_KEY"}=${config.sops.placeholder.${secret name}}\n"
        ) keys;
        restartUnits = [ "n8n.service" ];
      };

      # ── data ────────
      axon.persist.state.directories = [ state ];

      # ── registration ────────
      axon.services.automation = {
        units = [
          "n8n"
          "n8n-workflows"
        ];
        route = {
          port = 5678;
          health = "/healthz";
        };
        dashboard = {
          name = "n8n";
          group = "Infrastructure";
          icon = "n8n.svg";
          key = true;
        };
        backup.paths = [ state ];
      };

      # ── checks ────────
      warnings =
        lib.optional (!reach ? alerts)
          "hosts/${host.name}/host.toml: n8n reaches no Alertmanager, so its failed workflows and reminders aren't mailed; list monitoring here or on a server behind the gateway";
    };
}
