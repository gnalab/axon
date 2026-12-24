# Forgejo at git.<domain>: git repositories, also over SSH as forgejo@git.<domain>.
# Reach: tailnet, its own login with sign-up off; axon.sso's for its admins once linked.
# In its UI only: users, tokens, push mirrors and Actions secrets, in its database, dumped nightly.
# By hand: `sudo -u forgejo forgejo --work-path <state dir> admin user create --admin --username <name> --email <address> --random-password`.
{ lib, ... }:
{
  flake.modules.nixos.forge =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        host
        hostsWith
        remotes
        routed
        services
        spaces
        sso
        ;
      route = services.git.route;
      port = 3030;
      source = "Kanidm";
      cfg = config.services.forgejo;
      client = sso.clients.forgejo;
      # attachments, avatars, LFS objects, packages
      data = "${cfg.stateDir}/data";
      mirrors = lib.unique (
        lib.mapAttrsToList (_: remote: remote.host) (lib.filterAttrs (_: remote: remote.mirror) remotes)
      );
    in
    {
      # ── service ────────
      services.forgejo = {
        enable = true;
        stateDir = spaces.forgejo.path;
        database.type = "postgres";
        settings = {
          server = {
            HTTP_ADDR = "127.0.0.1";
            HTTP_PORT = port;
            DOMAIN = route.name;
            ROOT_URL = "${route.origin}/";
          };
          service = {
            DISABLE_REGISTRATION = true;
            REQUIRE_SIGNIN_VIEW = true;
          };
          session.COOKIE_SECURE = routed;
          log = {
            # no router log, a line per request; errors still reach the default log
            LOGGER_ROUTER_MODE = "";
            # at info it logs a database ping for every health check
            LEVEL = "Warn";
          };
        };
      };
      # git over SSH logs in as forgejo every few seconds; with a user manager for each login, a
      # switch meets one that is stopping, fails its user activation and deploy-rs rolls back
      security.pam.services.sshd.rules.session.forgejo = {
        order = config.security.pam.services.sshd.rules.session.systemd.order - 1;
        # success skips the next rule, pam_systemd
        control = "[success=1 default=ignore]";
        modulePath = "${config.security.pam.package}/lib/security/pam_succeed_if.so";
        args = [
          "user"
          "="
          cfg.user
          "quiet"
        ];
      };

      # ── program ────────
      # the admin command line
      environment.systemPackages = [ cfg.package ];

      # push mirrors log in over SSH as forgejo unless their address names a user, and forges only
      # take git. It applies to every user on this host; git is the SSH login on every forge
      programs.ssh.extraConfig = lib.concatMapStrings (host: ''
        Host ${host}
          User git
      '') mirrors;

      # ── units ────────
      # the login source, before every start; the CLI takes its secret only on the command line
      systemd.services.forgejo = lib.mkIf (sso.provider != null) {
        path = [ pkgs.gawk ];
        preStart = lib.mkAfter ''
          login_source() {
            local secret id
            secret=$(<${client.secret}) || return
            id=$(forgejo admin auth list | awk '$2 == "${source}" { print $1 }')
            local args=(
              --name ${source}
              --provider openidConnect
              --key ${client.id}
              --secret "$secret"
              --auto-discover-url ${client.issuer}/.well-known/openid-configuration
              --scopes profile
              --scopes email
            )
            if [ -n "$id" ]; then
              forgejo admin auth update-oauth --id "$id" "''${args[@]}"
            else
              forgejo admin auth add-oauth "''${args[@]}"
            fi
          }
          login_source || echo "login source ${source} left as it was" >&2
        '';
      };

      # ── login ────────
      axon.sso.clients.forgejo = {
        service = "git";
        landing = "${route.url}/user/oauth2/${source}";
        redirects = [ "${route.url}/user/oauth2/${source}/callback" ];
        group = "admins";
      };

      # ── data ────────
      axon.databases = [ cfg.database.name ];

      axon.spaces.forgejo = {
        inherit (cfg) user group;
        mode = "0750";
        units = [ "forgejo" ];
      };

      # ── registration ────────
      axon.services.git = {
        units = [
          "forgejo"
          "forgejo-secrets"
        ];
        route = {
          inherit port;
          gate = false;
          health = "/api/healthz";
        };
        dashboard = {
          name = "Forgejo";
          group = "Infrastructure";
          icon = "forgejo.svg";
          # its token reads repository, issue, notification, user; "All" access, as n8n lists push mirrors
          key = true;
        };
        # the custom dir holds the key that encrypts secrets in the database
        backup = {
          paths = [
            cfg.repositoryRoot
            cfg.customDir
            data
          ];
          # rebuilt by Forgejo
          exclude = [
            "${data}/indexers"
            "${data}/repo-archive"
          ];
        };
      };

      # ── checks ────────
      # forgejo@git.<domain> reaches the gateway's host, whose sshd is the one that serves git
      assertions = [
        {
          assertion = hostsWith "gateway" == { } || lib.elem "gateway" host.features;
          message = "hosts/${host.name}/host.toml: forge must sit with the gateway on ${lib.concatStringsSep ", " (lib.attrNames (hostsWith "gateway"))}; list it there";
        }
      ];
    };
}
