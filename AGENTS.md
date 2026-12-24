# AGENTS.md

Instructions for an assistant working in this repository.

## Principle

Opinionated but modular: the framework (`modules/`) is a toolset that serves any owner and any
machine, and personal choices stay out of it. They live in the cluster repo's dotfiles, on
desktops and servers alike: whatever a program or service can read from a file is a file in
`home/` or `hosts/<name>/home`, not Nix and not a setting kept in a UI. `host.toml` describes the host and
nothing else.

Every file has a kind, and every kind has one shape ([Structure](#structure)). A module states
facts about its service and core turns them into wiring; a module never works around another
module of this repository. When it would have to, a contract is missing a piece, and the fix
goes into core.

## Roles

This repository is axon, a small framework that builds NixOS machines. A cluster repo, made from
its `cluster` template, holds an owner's machines and takes axon as its flake input `axon`. Two
assistants work on axon with the same knowledge (this file and [DECISIONS.md](DECISIONS.md)) and
different jobs. Started by CI on a pull request, you are the reviewer; otherwise the author.

**Author.** You change the configuration with its owner, in a conversation. Explain, then act:
say what you found and what you intend to change before editing. Stop for confirmation on
anything beyond a single obvious fix, and don't bundle unrequested changes. Say what you verified
and what you didn't. Asked to fix the review, read its open findings
(`bash .forgejo/findings.sh`) and fix each one, or say why not.

**Reviewer.** You check a pull request and change nothing. Follow
[.forgejo/review.md](.forgejo/review.md). Every finding names the rule it breaks, why that
matters here, and the concrete fix. A choice recorded in DECISIONS.md is not a finding.

## Layout

```
flake.nix            inputs; outputs = every .nix under modules/ (import-tree), the sample cluster as root
DECISIONS.md         deliberate choices that look like mistakes; never "fixed" or flagged
install.sh           the installer (packages.install): asks, writes hosts/<name>/ into the cluster repo, installs from a USB stick or remotely
justfile             the framework's commands: check, test, fmt, docs, pr
.forgejo/            CI: check and review on pull requests (merged into main without findings); the reviewer's guide;
                     findings.sh, the latest review's open findings for the author
modules/framework/   the registry, host discovery, mkCluster, the installer's package, docs output;
                     _templates/cluster (a new cluster repo), _fixture (the sample cluster CI evaluates)
modules/core/        every host
modules/classes/     exactly one per host: desktop, server
modules/features/    opt-in areas, one folder each; a host lists the ones it subscribes to
```

The cluster repo (`~/axon-hosts` on its hosts), where every `hosts/`, `home/` and `cluster.toml`
below lives:

```
flake.nix            inputs.axon; outputs = axon.lib.mkCluster { inherit self; root = ./.; }
cluster.toml         the cluster's domain; relations between machines: [ssh], [sync], [external]; the repo's remotes: [repo]
hosts/<name>/        host.toml, facter.json, secrets.json (sops), optional home/
hosts/_<name>/       kept for reference, never built
home/                dotfiles every host uses (the terminal); hosts/<name>/home wins per file
```

A file under `modules/<kind>/<name>/` declares into `flake.modules.{nixos,homeManager}.<name>`.
Never import another `.nix` file by path; import-tree already loads everything. A file or folder
starting with `_` is ignored (templates, data).

## How a host is built

`modules/framework/hosts.nix` reads each `host.toml` under `axon.root` (the cluster repo), picks `core` + the class + the features, checks
the TOML against the schema pieces those bundles own (`axon.schema.<bundle>`), and builds the
system. Modules read host data from `config.axon.<table>` (`host`, `user`, `locale`, `disk`,
`sync`, `gateway`, …), other hosts from `config.axon.cluster.hosts` and core's cluster views, and
what features state in their registry entry from `config.axon.registry`. No specialArgs.

## Where a thing goes

| It is | It goes |
|---|---|
| The same on every host | set it, in the module |
| Different per host, detectable | derived (facter): a read-only `axon.<name>` with a `default` |
| Different per host, a choice about the machine | a field in `host.toml`, typed in `axon.schema.<bundle>` |
| A relation between machines | `cluster.toml` |
| A setting a program or service reads from a file | a dotfile: `home/` if every host uses it, else `hosts/<name>/home` |
| Static data a service reads (a dashboard, rules, a template, a script) | a `_file` next to its module; Nix passes in only what depends on the cluster |
| Something other modules on the host need to know about a service | its `axon.services.<name>` entry, or the contract for it |
| Something other hosts need to know | the feature lists in `cluster.hosts`, what a feature states in its registry entry (`config.axon.registry`), and each host's `axon.services` and `axon.links`, which core's cluster views read: the only cross-host data |
| A different behaviour | a feature, never an option |

**Core, class or feature?** Core: a machine can't boot, log in or be managed from its cluster
repo without it. Class: the barest machine of that class needs it. Feature: you can name a host of
that class that wouldn't want it.

**A feature is an area, not a program.** A new service goes into the feature whose area it is.
Split a feature only when a named host wants one part and not the other.

## Structure

### A feature

```
modules/features/<area>/
  feature.nix      its registry entry, nothing else
  <job>.nix        one service or one app per file, named for what it does (passwords.nix, not keepassxc.nix)
  _<name>.<ext>    data and scripts its modules read
hosts/<name>/home/.config/<program>/    the settings its programs read
hosts/<name>/secrets.json               its secrets, <owner>/<name>
hosts/<name>/host.toml                  a table only where the feature owns one
```

One service or app per file, with its helpers. Several apps share a file only while they are the
same shape and none needs an exception; the first exception gets its own file. A file serves one
class: a feature for both has one file per side.

### Every module file

```nix
# header: see the file's kind below
{ lib, ... }:                       # only what the file uses; no function when it uses nothing
let
  inherit (lib) mkOption types;     # only in a file that declares options; nothing else is inherited
in
{
  axon.schema.<bundle> = { … };     # 1 the host.toml table this file owns, if any

  flake.modules.nixos.<bundle> =    # 2
    { config, pkgs, ... }:
    let
      inherit (config.axon) …;      # contracts and host data, alphabetical
      inherit (config.axon.services.<name>) route;
      port = 1234;                  # then constants: ports, paths
      …                             # then what is derived from them
    in
    lib.mkIf <gate> {               # one gate for the whole file: the class, or the space or contract it can't run without
      <slots>
    };

  flake.modules.homeManager.<bundle> = { … };   # 3
}
```

- `lib` comes from the outer function, never from the module's own arguments. Modules write
  `lib.<function>`.
- The body is made of **slots**: those that apply, always in the order of the table below. The
  kind lists the usual ones; a slot that doesn't apply is left out, never moved. A file with three or more slots opens each with a ruler:
  `# ── service ────────`.
- Inside a slot: the main definition first, then what adjusts it. A line that isn't obvious
  carries its reason as a comment above it.

### Slots

One vocabulary for all kinds, always in this order:

| Slot | Holds |
|---|---|
| `contract` | `options.axon.<name>`: the contract a core file declares |
| `settings` | plain NixOS settings of a core or class file |
| `service` | `services.<name>` through its NixOS module, or its `virtualisation.oci-containers` entry; the user and group it runs as; `security.acme` |
| `program` | packages and `programs.<name>` |
| `units` | `systemd.services`, `systemd.timers`, `systemd.paths`, `systemd.tmpfiles`, the initrd's units: changes to the service's units, then the file's own units |
| `session` | `systemd.user.services` and `.timers`: what runs in the user's session |
| `system` | what only Nix can wire for a desktop program: D-Bus, udev, portals, PAM, dconf defaults, groups, firewall |
| `secrets` | every `sops.secrets` and `sops.templates` entry the file reads |
| `login` | `axon.sso.clients.<name>` |
| `data` | `axon.databases`, `axon.persist…`, `axon.spaces`, `axon.folders`, and `fileSystems` that place a service's state |
| `contracts` | what the file adds to other contracts (`axon.overlay`, `axon.vpn.confined`, `axon.links`, `axon.browser`), or the value it produces (`axon.mail`, `axon.sso.provider`) |
| `registration` | `axon.services.<name>`: route, tile, units, logs, backup |
| `checks` | `warnings`, `assertions` |

### Kinds

**Registry entry** (`feature.nix`, `class.nix`). No header, no function, one attribute set:
`description`, `classes`, and `requires` where the feature has a hard need; `spaces.<class>`
where its modules register any on that class; `metrics` and `alerts` where it runs exporters or
has alert rules. Data only, no functions: install.sh reads it as JSON.

**Core contract** (`modules/core/<contract>.nix`, named after the contract).
Slots: `contract`, `settings`, `units`, `data`, `checks`.

```nix
# Contract: axon.<name>. <What it is.> <Who produces it, who consumes it, and what a consumer
# does when it is empty or null.>
```

Every option has a `description`. A derived value is read-only with a `default` and a
`defaultText`. A contract needs two consumers in different features, or a realistic swap; else
it lives in its feature. Core names no feature and holds no provider's format.

**Core or class settings** (`boot.nix`, `locale.nix`, `fonts.nix`).
Slots: `settings`, `units`, `data`, `checks`. Header: one or two lines saying what the file does.

**Server service.**
Slots: `service`, `units`, `secrets`, `login`, `data`, `contracts`, `registration`, `checks`.

```nix
# <Program> at <name>.<domain>: <what it is for>.
# Reach: <tailnet | public>, <the gateway's login | its own login | no login>.
# In its UI only: <what>, <how it is backed up>.
# By hand: <the step after install>.            (left out when there is none)
```

**Desktop program** (in a class or a feature).
Slots: `program`, `session`, `system`, `secrets`, `data`, `contracts`, `checks`.

```nix
# <Program>: <what it is for>.
# Settings: <its dotfiles>.
# Windows: <app id>. Key: <bind>.               (for a GUI program)
```

Adding one, in the same change: the package in its area's file; a `session` unit if it runs in
the background; its settings as a dotfile; file types in `mimeapps.list`; its key in `apps.kdl`
(a feature's) or `bindings.kdl` (the class's); and its windows. Find the Wayland app id (the
`.desktop` file's name or `StartupWMClass`, or the application id in its source) and decide per
window: main windows tile; dialogs with a parent window and fixed-height windows float by
themselves in niri; small tool windows, pickers and popups without a parent get an
`open-floating` rule in each desktop's `hosts/<name>/home/.config/niri/windows.kdl`.

**Producer or helper** (a file that produces a contract value, or holds only own units:
`mail.nix`, `vpn/check.nix`). Slots as they apply, in the order of the table. Header: what it
does, in one or two lines.

**Data file** (`_<name>.<ext>`). Its first comment names the module that reads it. Sections get
the ruler in the file's comment style.

### Own units and scripts

Only when nothing existing fits (Rules: use what exists). Then:

- Shell is `pkgs.writeShellApplication`. Anything longer than a screen, or not shell, is a
  `_<name>.<ext>` data file.
- The unit sits in the `units` slot of the service it serves and is listed in that service's
  `units`. A unit that serves none gets its own file and its own `axon.services` entry.
- Its errors carry a level: a `<3>` prefix or the word `error`.
- A comment on the unit names the option or package that was looked at and why it didn't fit.

### Dotfiles

- Nix never reads `home/` or `hosts/<name>/home`, and modules don't write dotfiles. Nix installs
  programs and loads what needs a store path; settings live in dotfiles. They are the owner's
  files, independent of the features, and may spell out a default.
- `home/` holds only what every host uses (the terminal: zsh, nvim, tmux, starship, direnv,
  claude, ccstatusline) and must not assume a feature is there. Everything else is the host's own
  in `hosts/<name>/home`, copied between hosts that share it.
- A program's files sit where the program looks for them: `.config/<program>/`.
- A file with several sections separates them with a ruler: `# ── name ────────` (`--` in Lua,
  `//` in KDL and JavaScript).
- A desktop's niri folder has one file per concern: `config.kdl` (includes the rest), `input.kdl`,
  `output.kdl`, `layout.kdl`, `colors.kdl`, `startup.kdl`, `bindings.kdl`, `apps.kdl`,
  `windows.kdl`.

### host.toml, cluster.toml, secrets.json

- `host.toml` mirrors `secrets.json`: core's tables first, in the order `[host]`, `[user]`,
  `[locale]`, `[hardware]`, `[disk.*]`; then the tables that hold only an external account's
  settings (`[smtp]`, `[tunnel]`), in the order `secrets.json` keeps the accounts; then the
  services' tables, in the order of the features. `features` is alphabetical. A field may spell
  out its schema default.
- A table becomes `config.axon.<table>`, so its name must not be a core option's (`mail`,
  `links`, `secrets`, `spaces`).
- A new field is an option in `axon.schema.<bundle>`, in the file that reads it, with a type, a
  default where one makes sense, and a description.
- `secrets.json`: every key is `<owner>/<name>`, never flat. The owner is the `axon.services`
  entry that reads it; a secret of an external account several services use stays under the
  account (`user`, `tailscale`, `cloudflare`, `mail`, `vpn`). The name says what it is, in
  kebab-case: a service's API key is `<owner>/api-key`, its login client's secret `<owner>/sso`.

## One way per need

Modules that produce the same result do it the same way. A shared helper only when many modules
use it.

| Need | The way |
|---|---|
| A port | one `port` in the `let`, used by the service and by `route.port`; written out even when it is the default |
| Listening | on `127.0.0.1` or inside the VPN namespace; the gateway proxies, a route on another server through that server's overlay relay. A port for other machines only through `axon.overlay`, never `networking.firewall` directly |
| A route | `axon.services.<name>.route`, its name unique in the cluster; `perHost` where each host has its own (sync, pgweb), which the gateway proxies only on its own host. The gateway's login stands in front of every tailnet route (`gate`, off only for clients that can't follow a browser login); the tunnel bypasses it, so `public = true` only for a service with its own login, with `publicPaths` where only part of it is for the internet |
| The name a service answers to | `route.name` |
| Its own address in its settings | `route.origin` |
| An address registered elsewhere (redirects) | `route.url` |
| Calling it from the same host | `route.internal` |
| Calling another service | `axon.reach.<name>`, on this host or another server; the caller works without the entry |
| Is the gateway's login in front of it | `route.gated` |
| A login | `axon.sso.clients.<name>` with `service`, which fills its name, icon and landing; the service logs in there when `axon.sso.provider` isn't null and keeps its own login otherwise, and its units start after the provider's; its secret is `client.key`, `<service>/sso`; `client.placeholder` puts it into a sops template, `client.groupClaim` is its group as the provider's groups claim lists it |
| Mail | `axon.mail`; the service works when it is null. The sender is `<service name>@<domain>` |
| A secret the file can't do without | declare its `sops.secrets`; evaluation lists what is missing. Every file declares each secret it reads. One made other than by typing, or with a host.toml field, states it in `axon.secretKinds` |
| An extra that switches on with its secret | `config.axon.hasSecret "<owner>/<name>"`; without the secret the extra is off, with one warning naming the secret |
| A service's API key | `axon.services.<name>.apiKey`, the secret `<name>/api-key`; `dashboard.key` when the start page's card needs it |
| A secret into a NixOS service | what its module offers, in this order: a `…File` option, `LoadCredential`, a sops template as environment file |
| A secret into an own unit or container | `LoadCredential`; for a program that reads its keys only from the environment a sops template as `EnvironmentFile`; for a container a sops template in `environmentFiles`, never `environment` |
| A Postgres database | `axon.databases` and the module's own `createLocally` |
| State, a static user with `StateDirectory` | the persist entry is the plain path. A mode only through `StateDirectoryMode`, and only where it differs from upstream |
| State, `DynamicUser` | persist `/var/lib/private/<name>` |
| A static user where the module gives none (a container that keeps data) | its own system user with a fixed id from 400 up, declared next to it; NixOS refuses a duplicate id |
| State, a subfolder upstream creates with tmpfiles | nothing extra; core reruns tmpfiles after new persist mounts |
| Which persist list | a service's state: `axon.persist.state.directories` (the appdata space where a data disk holds it); the system's own: `axon.persist.directories` (the boot disk). In the file that creates the state |
| User data (files, photos, documents) | an `axon.spaces` entry named after its service, or after the feature when several services share it, or after the core contract that brings it, and listed in the feature's registry `spaces.<class>` for each class that registers it. One registrant sets `user`, `group` and `mode`; every file adds `units` naming each unit that uses it |
| Writing to a space | its `units`, which wait for its mount and for its tmpfiles rules, which core runs again once it is mounted: data disks mount with `nofail`, and without it the unit writes to root. A folder there the service needs: an `axon.folders` entry, with `units` naming every unit that uses it |
| Backup | `backup.paths` for what can't be rebuilt, `exclude` for what can; a database through its dump or export, never its live files |
| A dump or export a backup reads | `"${config.axon.spaces.backups.path}/<name>"`, its units in the `backups` space's `units` and its folder an `axon.folders` entry |
| The start page | a `dashboard` entry: name, group, icon, order; its cards and layout are the owner's in `hosts/<name>/home/.config/valet` |
| Logs | every unit of the file in the service's `units`; a program that prints no level gets a log-format or log-level setting; entries spanning lines set `logStart` |
| Being scraped | the feature's `metrics` in its registry entry (job name to `port`, and the `space` a data disk must hold); the exporter reads its port from `config.axon.registry.<feature>.metrics` |
| Its alert rules | the feature's `alerts` in its registry entry, plain Prometheus rules |
| Traffic that must not leave in the open | `axon.vpn.confined` |
| A public service's reach into its own host | `axon.contained`: its user, and the ports it calls besides DNS and its route's |
| A container | only where DECISIONS gives its reason. `virtualisation.oci-containers`, the image on one `image = "<registry>/<name>:<tag>@sha256:<digest>"` line, ports on `127.0.0.1`, every host path it writes persisted |
| Something on another host | where a feature runs: `config.axon.hostsWith "<feature>"`, from the feature lists in `config.axon.cluster.hosts`; what a service offers: the cluster views (`axon.clusterServices`, `axon.clusterRoutes`, `axon.clusterLinks`, `axon.reach`); never a host name |
| A program that runs with the desktop session | a `systemd.user.services` unit on `graphical-session.target`. |
| Glue between services | an n8n workflow in `hosts/<name>/home/.config/n8n/workflows`; systemd only for what DECISIONS lists |
| Reacting to a change | the producer's webhook or event, a path unit, or a direct call; a timer or poll only as the fallback for a missed event, or where the producer offers none (a comment names what was looked for) |

## Rules

- **Use what exists before building it.** Before a custom script, wrapper or option, look for
  what already does it: a setting of the NixOS module or the program itself, a package or plugin
  in nixpkgs, a common add-on (the program's docs, its issue tracker, the web). Write your own only
  when nothing fits, and say in your reply what you looked at.
- **A dependency is a hard need or an extra.** A hard need is `requires` or an assertion. Anything
  that can work without the other piece must, and the piece only adds to it; never fail silently.
  Features read contracts, not each other's options or names. Producers set a contract
  unconditionally; consumers handle an empty set or null.
- **Cluster views are values, never structure.** Every host reads every other's services, so no
  attribute name of `axon.services` or `axon.sso.clients`, and no gate around a file that defines
  them, may read `axon.cluster.nodes`, a cluster view or `axon.reach`; their values may.
- **Contracts are declared in core**: `axon.services` (routes, backup paths), `axon.persist`,
  `axon.spaces` (a service's data at /server/<name>: a subvolume on the data disk that lists it,
  capped there, else on the boot disk), `axon.folders`
  (folders services need, made once their disk is mounted), `axon.mail`,
  `axon.sso` (single sign-on), `axon.vpn`, `axon.overlay`, `axon.browser`, `axon.links` (admin
  links on the start page), `axon.databases` (Postgres databases, dumped nightly),
  `axon.contained` (what internet-facing services may connect to on their host),
  `axon.secretKinds` (how install.sh makes a missing secret). Derived values
  core exposes: `axon.domain`, `axon.routed`, `axon.gated`, `axon.routes`, `axon.clusterServices`,
  `axon.clusterRoutes`, `axon.clusterLinks`, `axon.reach`, `axon.secrets`, `axon.hasSecret`,
  `axon.onDisk`, `axon.spacePath`, `axon.hostsWith`, `axon.dotfiles`, `axon.remotes`, `axon.home`, `axon.repo`,
  `axon.laptop`, `axon.nvidia`.
- **Only what changes something.** Don't restate an upstream default (read the module's source),
  and don't add an option nothing sets, a helper with one caller or a package nothing runs. The
  framework serves any machine, not only the hosts at hand: what a host you can describe (another
  architecture, disk layout or class) needs is not dead weight.
- **A change takes its references with it.** Renaming, replacing or removing something (a
  program, a unit, a script, an option, an app id, a path) means searching this repository and the
  cluster repos at hand for it, `home/` and `hosts/*/home` included, and updating every place.
- **Formatting**: `nix fmt`. Never align `=` or values with extra spaces, in any file type.
- **Comments are short and few.** They describe the code as it is: never history, rejected
  alternatives or reasoning from a conversation, which belong in the commit message.
  - *Header*: the lines of the file's kind and nothing else, each one line. At most four for a
    server service, three for a desktop program or a core contract, two for any other file, one
    for a data file.
  - *Inline*: one line above the line it explains, for what a reader can't see from the code: a
    reason, a quirk, a non-obvious value. Two lines only for a workaround, which says what breaks
    without it. A few words after a value, on its line, may label it.
  - *Never*: what the code already says (an option's name, what a call does), how the pieces fit
    together, an example the code shows, a comment on a `let` name or an option that has a
    `description`.
  - A reason that needs more than two lines is a row in DECISIONS.md.
  - An option's `description` is one sentence.
- **Strings a person reads are terse.** Errors read `<file or option>: <what is wrong>` and say
  what to do where possible. Alert texts, warnings and descriptions say what it is in as few
  words as possible, and nothing the reader already knows (the alert's name, how often it comes,
  what follows from it).
- **Decisions are written down.** A deliberate choice that the comment on its lines explains
  stays in that comment. One that spans files or is about something deliberately missing goes
  into DECISIONS.md with its reason, in the same commit.
- **Flake inputs** follow `nixpkgs` (and `home-manager`) where they take them.
- **A JetBrains plugin** is checked for a cast to `JarURLConnection` before it is added
  (`unzip -p <plugin jars> | grep -ac java/net/JarURLConnection` must print 0): such plugins
  break every file lookup when installed into the store.

## Checking the whole config

A sweep or audit checks the structure and rules above and also whether the config does its job:

- A fresh host of any class and any feature combination installs and builds without manual fixes
  (first-switch ordering; secrets a feature can't do without fail evaluation with one message
  listing them, missing extras degrade with a warning; nothing assumes a host's name).
- The split stays clean: Nix installs and wires, dotfiles hold runtime settings, `hosts/<name>` holds
  the choices; nothing the framework needs lives in a cluster repo.
- n hosts in any cluster shape work: relations come from `cluster.toml` and the contracts, never
  from host names.
- Server state that lives only in a service's UI is named, and backed up or reproducible.
- A building block stays only while it is the plain, common choice for its job.

Checking one service: its lines and levels in Loki (by `service_name`, the top repeated messages,
everything above info), what only its UI holds (named in the module header), what it should tell
or trigger in another service (a built-in connection or an n8n workflow), and its backup.

## Commands

```sh
git add --intent-to-add .      # flakes ignore untracked files; new files need this
nix flake check                # evaluates the sample cluster, checks formatting and dead code: the bar for "done"
just check                     # that, the sample systems' derivations and a repo from the template, as CI does
nix fmt
# a cluster's host with this checkout of the framework
nix eval --raw ~/axon-hosts#nixosConfigurations.<host>.config.system.build.toplevel.drvPath --override-input axon "$PWD"
# a change that shouldn't alter any system: the same derivation with the last commit
nix eval --raw ~/axon-hosts#nixosConfigurations.<host>.config.system.build.toplevel.drvPath --override-input axon "git+file://$PWD?ref=HEAD"
```

`nix flake check` catches types, missing options and bad references, not a package that fails
to build or a service that fails to start. Say when a change is unverified and why.

Modules find dotfiles in the host's checkout of the cluster repo (`axon.repo`) at runtime: a switch
with a local framework (`just dev` there) brings the Nix code, the dotfiles only arrive with
commit, push and pull of the cluster repo.

## Boundaries

**Never:** run disko against an existing machine.

**Ask first:** new flake inputs, new features or classes.

Moves and deletes need no asking; say what moved.

**Deliberate, don't "fix":** everything in [DECISIONS.md](DECISIONS.md).
