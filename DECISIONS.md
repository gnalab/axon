# Decisions

Choices that look like mistakes or gaps but are deliberate. Don't "fix" them, and don't flag them
in a review. A choice that the comment on its own lines explains stays in that comment; this file
holds the ones that span several files or are about something deliberately missing.

To change one, change it here in the same commit, with the new reason.

## Security and access

| Decision | Why |
|---|---|
| `PasswordAuthentication = true` | a lost key must not lock you out of a machine you can't walk to |
| No LUKS | chosen; hibernation into a plain swap partition |
| Services run native first; a container only where the native path fails or upstream ships only an image, its reason in its own row (Docker: rootful on servers for those services, rootless for the sandbox on every host with `dev`) | NixOS modules bring the user, state, hardening and database setup a container needs as glue; on unstable they lag upstream little. No account joins the docker group, which is root by another name, and published ports bind 127.0.0.1 only, as Docker's rules pass the firewall. The sandbox (dev/_sandbox.sh) mounts the nix daemon's socket and, read-only, the host's store, which is world-readable there and never holds secrets; root in it is the user outside, so what it writes to the current folder is the user's and the nix daemon sees the user's uid |
| No Watchtower or Portainer: container images change only through Renovate's pull requests | every image is pinned to a digest, so what runs is what the repository says, reviewed like any other change |
| JetBrains IDEs trust every project (`idea.trust.all.projects`) | chosen by the owner; there is no per-path setting |
| Kanidm (gateway/accounts.nix) is the one login for every service that has a login; there is no other identity provider | one account and one passkey per person for everything |
| Tailnet routes get the gateway's login by default (`route.gate`); without login.nix's secrets evaluation fails where a provider runs, and they stay open with a warning where none does | with a provider, the gate keeps tailnet members who aren't admins out of the admin tools; without one, nobody but the owner can log in to the tailnet |
| Public routes, and git, docs, cache, budget, photos, games and Home Assistant, never get the gateway's login (`route.gate`, gateway/login.nix) | the tunnel bypasses the gateway, so on a public route it would guard only the tailnet; git, nix, Paperless's apps, Immich's apps, GameVault's client and the HA Companion app reach the other six without a browser and can't follow a login; Wallos (budget) is the family's, and the gateway's login admits admins only |
| Only the internet-facing services (Jellyfin, Nextcloud's PHP, Kanidm) are contained (core/contained.nix): the firewall matches their user's new connections to the host and to other overlay members, and logs and rejects them; nginx, cloudflared (a DynamicUser) and every other local service keep trusting local callers (services set to trust them in their UIs, SABnzbd, qBittorrent, pgweb, n8n's webhooks), which include every caller through a server's overlay relay (core/overlay.nix), as it arrives from 127.0.0.1 | a taken-over internet-facing process is the likely way in; the others' callers are set in their UIs and run trusted code. A tailnet policy that lets only servers reach a relayed port makes a relayed caller the gateway or another server. IPAddressDeny filters both directions, so it would also block the gateway's requests to them. A port they may call, such as Nextcloud's 443 to the gateway, reaches every route there as a tailnet client does: gated routes still ask for the gateway's login, the others for their own |
| The tailnet logs in through Kanidm (gateway/tailnet-login.nix), which runs on a tailnet member | one login for everything; Tailscale needs Kanidm only to log in, so with key expiry off on the gateway an outage blocks new logins, not the network |
| Loki (monitoring/logs.nix) takes pushes and queries on the tailnet without a login | every host's Alloy pushes to it machine to machine, and people read the logs in Grafana; :3100 has no route, so a tailnet policy that lets members reach only 80, 443 and 53 on servers leaves it to tagged hosts |
| Prometheus (monitoring/metrics.nix) takes queries on the tailnet without a login and has no route | Grafana and the start page read it machine to machine; :9090 has no route, so a tailnet policy that lets members reach only 80, 443 and 53 on servers leaves it to tagged hosts |
| Scoping a user (media/requests.nix, `_scope-filter.py`) only hides titles in Jellyfin, and their Jellyfin links in Seerr | it shows a scoped user what they requested or put on their watchlist; it is not access control |
| Jellyfin keeps its own login, and Seerr, which logs in with Jellyfin accounts, follows it | TV and native apps can't do OpenID Connect; they sign in with Quick Connect |
| Vaultwarden's master password stays separate from Kanidm | it encrypts the vault; a login elsewhere can't replace it |
| n8n (automation/workflows.nix), unfree under its Sustainable Use License, keeps its own login behind the gate, and its workflow nodes may read its environment, where the API keys are | single sign-on is a paid feature; workflows are files in the checkout that take keys as `$env`, not credentials kept in the UI |
| A Reminder alert with a `recipient` label is mailed to that address instead of the owner's (monitoring/_alert-mail.py) | each person hears about their own reminders; so a reminder may go to any address a workflow sets, and anything that can post to Alertmanager can send one |

## Repository

| Decision | Why |
|---|---|
| Dotfiles are linked by our own `dotfiles-sync` (core/home.nix), not home-manager's file management | Nix never reads `home/`; files are live links into the checkout, edited in place, no rebuild |
| `dev` is pushed to Forgejo without review | daily work; the review sits at the merge into `main` |
| The review bot merges into `main` fast-forward only (.forgejo/review.sh) | no merge commits: `main` holds the owner's commits as made, so the GitHub mirror credits the account; Forgejo's merge commits carry the merger's Forgejo address, which GitHub can't link. Needs the style allowed in the repo settings and `dev` never behind `main` |
| core reads other hosts' `[forge] cache` key (core/nix.nix) | every host trusts the cluster's binary cache from its first build; the key is per host data, so it can't come from the feature lists alone |
| Only `main` and `dev` reach the mirrors, and cluster repos take axon from GitHub (`github:gnalab/axon`) | the forge may sit on a tailnet behind a sign-in, which a host's first build and Renovate can't pass (Renovate gives nix GitHub tokens only); Forgejo's push mirrors are set in its UI, not here |
| The public flake's `axon.root` is the sample cluster (modules/framework/_fixture), with placeholder keys and values | CI evaluates the modules the way a cluster repo does; `mkCluster` builds a cluster repo's flake from its own root, so no cluster sees the sample hosts |
| Core detects only general hardware classes (core/facter.nix: laptop, GPU and CPU vendor); a vendor's or model's support comes from nixos-hardware profiles in `[hardware] quirks`, the closest one where the exact model has none, and power-profiles-daemon and TLP yield to asusd when a quirk enables it (core/hardware.nix) | no per-vendor detection to keep in core; nixos-hardware already holds each model's fixes. asusd switches the platform profile itself, and a second daemon races it |

## Secrets

| Decision | Why |
|---|---|
| `defaultSopsFormat = "yaml"` on `.json` files, `validateSopsFiles = false` | sops-nix's JSON reader rejects the nested keys these files use |
| `secrets.json` is encrypted only to post-quantum age keys (a key file per host in /persist, the user's key inside `secrets.json`), not to the SSH keys | ssh-to-age has no post-quantum form; a stored copy of a file encrypted to X25519 opens once quantum computers break X25519, the files sit in a git repo, and a file is only as safe as its weakest recipient |
| `secrets.json` holds what the owner enters (`just secrets <host>`, install.sh) or lets install.sh generate, plus the user's keys install.sh makes; no module generates a value into it, and evaluation names what is missing | chosen: every secret is the owner's call, made once at install or by hand, never by the Nix config |

## Services

| Decision | Why |
|---|---|
| Only Kanidm, Jellyfin and Nextcloud's share links (`route.publicPaths`: the share page, its assets and public DAV) are public through the tunnel; everyone else is on the tailnet | Kanidm logs the tailnet in, so a new device needs it first; TVs have no Tailscale; share links reach people outside. Nextcloud still takes HTTP Basic auth on every request, slowed by its throttler; the paths leave out its login form, SSO start, web UI, the users' WebDAV and sync clients |
| DNS records for public routes are made by hand at the DNS provider; gateway/tunnel.nix makes none | the framework holds no DNS provider token; a new public route needs its tunnel record (`cloudflared tunnel route dns`), a tailnet-only one none |
| GameVault (games/library.nix) runs as a container on the host's network, so it listens on every interface and the firewall keeps its port to the host | not in nixpkgs, and upstream ships only the image; a bridged container can't reach Kanidm through the gateway, whose ports the firewall opens only to the tailnet |
| Questarr (games/requests.nix) runs as a container and keeps its own login behind the gateway's | not in nixpkgs, and upstream ships only the image; it has no OpenID Connect |
| Wallos (files/budget.nix) runs as root in a container on the host's network, its nginx kept on 127.0.0.1 and PHP-FPM on a Unix socket by our own config files | not in nixpkgs, and upstream ships only the image; a bridged container can't reach Kanidm through the gateway, whose ports the firewall opens only to the tailnet; the image's start script needs root to give its folders to the wallos user and to run cron |
| Home Assistant (family/hub.nix) runs as root in its container, against the rule of one user per container | the official image's process supervisor needs root; the NixOS module would run it as a user but can't install HACS, which the household cards come from |
| Home Assistant (family/hub.nix) has no Kanidm login (axon.sso), only its own accounts with TOTP | the only add-on (hass-oidc-auth) can't log in inside the Companion app (a code entered in the browser instead), its button fails on HA 2026.10+ (issue #446), and roles follow Kanidm only at first login |
| Vaultwarden's admin page exists only while `secrets.json` holds `vault/admin-token` (passwords/vault.nix) | it is needed only to invite the family; off otherwise, so the route has no admin login to attack |
| Radarr's and Sonarr's quality profiles and custom formats are a dotfile for Recyclarr (downloads/profiles.nix); indexers, download clients and root folders stay in the UIs | profiles are choices worth keeping in git; the rest holds credentials or rarely changes |
| qBittorrent's hardlinks into the library fail (it writes 0644) | btrfs shares the data anyway, so no space is lost |
| qBittorrent downloads straight into the media space, with no temp folder in the downloads space (downloads/torrents.nix) | Questarr 1.6.0 counts qBittorrent's `moving` state as done and imports a game while its files are still being moved, so only part of it arrives |
| A server feature may sit on any server: the gateway proxies every server's routes through that server's overlay relay (`tailscale serve --tcp`, core/overlay.nix), and a route's name is unique in the cluster except where `perHost` (sync, pgweb, IT Tools), which only the gateway's own host publishes. Kanidm still registers only its own host's logins | Tailscale Services would need a definition per service in the admin console; a per-host route on two servers would take one name |
| Every host reads every other host's services when it evaluates (core/services.nix): one host whose services fail to evaluate, or whose host.toml doesn't parse, breaks every host, and a server's change also changes the gateway's and monitoring's systems; `just deploy` without a host deploys every server, with one it names the other hosts that changed | the gateway, the start page and monitoring are built from every server's routes; the cluster is one repository, evaluated as one |
| One host runs monitoring (asserted, monitoring/metrics.nix) | Grafana and Alertmanager would take the same routes twice, and each server's alerts would come twice |
| Forge sits with the gateway (asserted, forge/forgejo.nix) | `forgejo@git.<domain>` lands on the gateway's host's sshd; the relay carries only the web |
| Seerr is in the media feature, always beside Jellyfin (media/requests.nix); downloads and Questarr need the media space on their own host, with a warning where Jellyfin sits elsewhere | Moonbase and Jellyfin Enhanced in Jellyfin call the scope filter on 127.0.0.1, the only Seerr port contained Jellyfin may call; the servers share no storage yet |
| Glue between services (an event or a schedule calling their APIs) is an n8n workflow in `hosts/<name>/home/.config/n8n/workflows`; systemd keeps always-on servers and proxies (scope-filter), what alerting depends on (alert-mail), host-local probes and metrics (vpn-check, space-metrics, gpu-metrics), and moving files on a disk (games-pack) | one place to see, run and debug the glue; what must work when n8n is down, or reads the host itself or moves its files, stays in systemd |
| Nextcloud is file storage only | no calendar, contacts or other apps |
| One relay login (mail feature, `mail/login`) sends every service's mail, each from `<its axon.services name>@<cluster domain>` | a relay accepts any sender on a domain it verified, so one secret serves all; the sender names the service, and no personal address is used |
| Postgres and SQLite are the only databases, no MySQL or MariaDB. Postgres (axon.databases) where many users or processes write at once, the app requires it, or the data is long-lived and important: Immich, Nextcloud, Paperless, Forgejo. SQLite where one process writes little and it is the app's default: the arr apps, Seerr, Bazarr, Grafana, Vaultwarden, n8n, Home Assistant, and Jellyfin, Kanidm and Wallos, which support nothing else | two engines to run, back up and know; Postgres takes concurrent writers and dumps while running, SQLite needs no server where the load is light |
| The health card's storage rows (gateway/_overview/health.mjs) read a space's use from its btrfs qgroup (metrics/spaces.nix), not from the app's own numbers | apps show the whole disk's size, as btrfs limits don't change what statfs reports |
| Valet's graphs, health and watch statistics are own plugins (gateway/_overview), not Grafana panels embedded in the page | Firefox truncates the cached chunks of Grafana's embeds at random (NS_ERROR_FILE_CORRUPTED), so panels fail to load; native cards load with the page and look like the rest |
| Valet's services and links (gateway/overview.nix) come from Nix as JSON files its own plugins read (cluster-services, cluster-links); its other cards and the layout are the owner's config.yaml | which services and links exist is the cluster's (axon.services, axon.links), and Nix doesn't write dotfiles |
| Paperless runs without Tika and Gotenberg (files/documents.nix): Office files and mails aren't parsed | the documents are PDFs and scans; Tika 2.9 is end of life and would parse untrusted files; to bring them back: `configureTika = true` and Gotenberg off port 3000 (AdGuard) |
| Avahi only comes with printing | nothing else needs it since the `.local` names went |
| Nextcloud's phone region and Paperless's OCR languages are host.toml fields (`[files] phoneRegion`, `ocr`; files/cloud.nix, documents.nix), not dotfiles, though they are the household's choice | the NixOS module always writes the phone region (empty by default) into override.config.php, which outranks what `.config/nextcloud/config.json` imports; Paperless builds Tesseract with exactly its OCR languages, so a runtime file would install all of them; deriving them from the time zone needs a zone-to-language table nobody keeps (tzdata maps zones to countries only) |

## Backups and monitoring

| Decision | Why |
|---|---|
| Grafana's start dashboard (monitoring/dashboards.nix) and the Alloy config (metrics/logs.nix) are built in Nix, not `_files` | half of each depends on the cluster (disks, Postgres, the unit-to-service map); Nix helpers read better than an exported dashboard |

## Desktop

| Decision | Why |
|---|---|
| Desktops get the Bitwarden extension and gnome-keyring when a server in the cluster lists `passwords`, KeePassXC otherwise (passwords/client.nix, passwords/passwords.nix); no Bitwarden desktop app | one vault the server syncs to every device, without a synced database file's conflicts; KeePassXC where nothing serves one; the owner wants only the extension |
| Zen's cookie allow list, extensions and mods are host.toml fields (`[zen]`, browser/policies.nix, extensions.nix, mods.nix), not dotfiles, though they are personal choices; the framework adds only uBlock Origin, local files and the cluster's domain | Zen takes cookie exceptions and force-installed extensions only as enterprise policy, which Nix writes into its package; the zen-browser flake installs mods only from a Nix option |
| `kanshi` is installed on every desktop, though a desktop with fixed displays doesn't use it | for laptops and other hosts whose displays change; a fixed layout is in niri's own output config |
| A worn mouse wheel's stray reverse ticks go through our own filter (input/wheel.nix, `_wheel-debounce.c`): once `.config/wheel-debounce/config` exists, udevmon (interception-tools, root) grabs every device with a wheel and clones it through the filter, which runs as nobody and passes devices the file doesn't name unchanged; the file names devices and windows only | libinput debounces only buttons, hwdb sets only click angles, niri, keyd, input-remapper, makima and evsieve can't drop an event by time, dewobble isn't packaged; the jobs stay fixed in Nix so nothing the user edits runs as root. udevmon never restarts a job: a crashed filter leaves the mouse unfiltered until it is replugged or the unit restarts, a hung one freezes it |
