# axon

NixOS for a cluster of machines, as data plus a small framework. Opinionated but modular: the
framework is a toolset for any owner and any machine; personal choices live in dotfiles, on
desktops and servers alike; a host's `host.toml` describes the host and nothing else.

- The machines live in a cluster repo of your own, which takes axon as its flake input: a machine
  is a folder there, `hosts/<name>/host.toml` says what it is, `facter.json` what hardware it has,
  `secrets.json` (sops) what it must keep secret.
- `cluster.toml` says how machines relate: who may log in where, which folders sync between whom,
  and where the cluster repo is pushed (the checkout's remotes, through the system git config).
- `modules/` is found, not wired: core for every host, one class (`desktop` or `server`), and the
  features a host subscribes to, one folder each under `modules/features/`.
- Dotfiles are the owner's files, independent of the features: `home/` holds the terminal every
  host uses, `hosts/<name>/home` the rest of that host's (copied between hosts that share it) and
  wins per file. Both are linked live into `$HOME`; Nix never reads them.

Working on it with an assistant: [AGENTS.md](AGENTS.md); choices that are deliberate:
[DECISIONS.md](DECISIONS.md).

## A cluster

```sh
mkdir axon-hosts && cd axon-hosts
nix flake init -t github:gnalab/axon#cluster && git init -b main && git add --intent-to-add .
nix run .#install -- -r root@<address>  # another machine over SSH, through nixos-anywhere
nix run .#install                       # this machine, booted from the NixOS installer
```

The installer asks, writes `hosts/<name>/` and `cluster.toml`, commits them, then wipes and
installs; the new host gets the cluster repo as `~/axon-hosts`. Over SSH (`-r`) it runs from any
machine with Nix, and a running Linux there is switched into the installer in RAM first. On a
machine booted from the NixOS installer USB, the cluster repo has to be on the stick (copy it
there; keep it off public places, it holds the secrets) and the machine online (Wi-Fi: `nmtui`);
where flakes are off, run `nix --extra-experimental-features 'nix-command flakes' run .#install`.

In the cluster repo, `just` lists the everyday commands (switch, deploy, check, update, upgrade, secrets,
docs).

## Post-quantum keys: moving an existing host

`secrets.json` is encrypted to post-quantum age keys: the host's in
`/persist/var/lib/sops-nix/key.txt`, the user's as the secret `user/age-key`. A host installed
before then has SSH-derived keys and fails evaluation on that secret. Move every host before the
cluster's `axon` input moves past this change; on the host, in `~/axon-hosts`, while it still runs
the old system (its `SOPS_AGE_KEY_CMD` opens the file):

```sh
nix shell nixpkgs#age nixpkgs#jq
sudo install -d -m 700 /persist/var/lib/sops-nix
sudo $(command -v age-keygen) -pq -o /persist/var/lib/sops-nix/key.txt
age-keygen -pq -o ~/age.key
# .sops.yaml: this host's two keys become these, the user's first
age-keygen -y ~/age.key; sudo $(command -v age-keygen) -y /persist/var/lib/sops-nix/key.txt
export SOPS_AGE_KEY_FILE=~/age.key
sops updatekeys -y hosts/<host>/secrets.json
# a new data key: copies of the old file can't open the new one
sops rotate -i hosts/<host>/secrets.json
jq -Rs . ~/age.key | sops set --value-stdin hosts/<host>/secrets.json '["user"]["age-key"]'
```

Then switch with the new framework (`just dev <axon checkout or flake reference>`, such as
`github:gnalab/axon/dev`; the old one can't open the file now, so until the cluster's `axon`
input moves, only that way), delete `~/age.key`, and commit and push. Git history keeps the old file, which the old keys still open: change the values that matter.

## Working on axon

```sh
just check  # the flake, the sample cluster and the cluster template, as CI does
just test <host>  # a host of ~/axon-hosts, built with this checkout
just pr  # open the pull request from dev into main
```

## A new project

```sh
nix flake init -t github:gnalab/axon#devshell && direnv allow
```
