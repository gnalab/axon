# Cluster

The machines of one cluster, built with [axon](https://github.com/gnalab/axon):
`hosts/<name>/` is one machine (`host.toml`, `facter.json`, `secrets.json`, its own dotfiles in
`home/`), `cluster.toml` how the machines relate, `home/` the dotfiles every host uses.

## Start

```sh
nix flake init -t github:gnalab/axon#cluster && git init -b main && git add --intent-to-add .
nix run .#install        # this machine, booted from the NixOS installer
nix run .#install -- -r  # another machine, over SSH
```

The installer asks, writes `hosts/<name>/`, commits it, then installs. On a machine booted from
the NixOS installer it needs this repository on the stick and the network (Wi-Fi: `nmtui`); where
flakes are off, `nix --extra-experimental-features 'nix-command flakes' run .#install`. Over SSH
(`-r`), it runs from any machine with Nix.

## Everyday

```sh
just  # list everything
just switch  # rebuild and activate
just check  # evaluate every host
just update  # move to the newest axon
just upgrade  # that, committed and pushed, the servers deployed, this host switched
just docs  # the host.toml / cluster.toml reference
```
