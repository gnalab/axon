# Caddy: every proxied route in the cluster at <name>.<domain> on the tailnet, behind the login where gated.
# One wildcard certificate from Let's Encrypt via a Cloudflare DNS challenge covers them all.
{ lib, ... }:
{
  flake.modules.nixos.gateway =
    { config, ... }:
    let
      inherit (config.axon)
        clusterRoutes
        domain
        host
        hostsWith
        reach
        ;
      inherit (config.axon.registry.gateway.metrics.caddy) port;

      ph = config.sops.placeholder;
      login = config.axon.services.login.route;
      gateways = lib.attrNames (hostsWith "gateway");
      scraped = lib.elem "metrics" host.features && hostsWith "monitoring" != { };
    in
    {
      # ── service ────────
      services.caddy = {
        enable = true;
        globalConfig = lib.mkIf scraped ''
          metrics {
            per_host
          }
        '';
        virtualHosts = {
          "*.${domain}" = {
            useACMEHost = domain;
            extraConfig = "abort";
          };
        }
        // lib.mapAttrs' (
          name: service:
          lib.nameValuePair service.route.host {
            useACMEHost = domain;
            extraConfig =
              lib.optionalString service.route.gated ''
                forward_auth ${login.address}:${toString login.port} {
                  uri /oauth2/auth
                  @login status 401
                  handle_response @login {
                    redir * ${login.url}/oauth2/start?rd={scheme}://{host}{http.request.uri_escaped}
                  }
                }
              ''
              + ''
                # services that trust Cloudflare's client-address header must not take it from a
                # tailnet client; the tunnel bypasses Caddy, so here it is always the real peer
                reverse_proxy ${reach.${name}} {
                  header_up Cf-Connecting-IP {remote_host}
                  ${lib.optionalString service.route.tls ''
                    transport http {
                      tls_server_name ${service.route.host}
                    }
                  ''}
                }
              '';
          }
        ) clusterRoutes
        # on every address; the firewall opens it on the overlay only
        // lib.optionalAttrs scraped {
          "http://:${toString port}" = {
            # no access log of Prometheus's scrapes
            logFormat = null;
            extraConfig = "metrics";
          };
        };
      };

      security.acme = {
        acceptTerms = true;
        certs.${domain} = {
          inherit domain;
          extraDomainNames = [ "*.${domain}" ];
          dnsProvider = "cloudflare";
          dnsResolver = "1.1.1.1:53";
          environmentFile = config.sops.templates."cloudflare.env".path;
        };
      };

      # ── secrets ────────
      sops.secrets."cloudflare/dns-token" = { };
      sops.templates."cloudflare.env".content = ''
        CF_DNS_API_TOKEN=${ph."cloudflare/dns-token"}
      '';

      # ── data ────────
      axon.persist.state.directories = [
        {
          directory = "/var/lib/caddy";
          user = "caddy";
          group = "caddy";
          mode = "0700";
        }
        "/var/lib/acme"
      ];

      # ── contracts ────────
      axon.overlay.tcpPorts = [
        80
        443
      ]
      ++ lib.optional scraped port;

      axon.links.Cloudflare.url = "https://dash.cloudflare.com";

      # ── checks ────────
      assertions = [
        {
          assertion = lib.length gateways == 1;
          message = "${
            lib.concatMapStringsSep ", " (name: "hosts/${name}/host.toml") gateways
          }: only one host may list the gateway feature; keep it on one";
        }
      ];
    };
}
