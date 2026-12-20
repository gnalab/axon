# The schema of host.toml and cluster.toml, checked by hosts.nix before NixOS evaluates, so a
# mistake points at the file.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;

  inherit (config.axon) classes features;

  bootDisk = {
    options = {
      devices = mkOption {
        type = types.nonEmptyListOf types.str;
        description = "The boot disk, preferably by id: exactly one, wiped at install.";
      };
      swap = mkOption {
        type = types.ints.unsigned;
        default = 8;
        description = "Swap in GiB: RAM + 2 allows hibernation, 0 means none.";
      };
      reserve = mkOption {
        type = types.ints.unsigned;
        default = 0;
        description = "GiB left unallocated at the end of the disk, for another OS.";
      };
    };
  };

  extraDisk = {
    options = {
      devices = mkOption {
        type = types.nonEmptyListOf types.str;
        description = "Disks by id, never wiped; the first one carries the filesystem.";
      };
      profile = mkOption {
        type = types.enum (lib.attrNames config.axon.profiles);
        default = "single";
        description = "btrfs data profile; metadata is kept off parity profiles.";
      };
      spaces = mkOption {
        type = types.attrsOf (
          types.either (types.enum [ true ]) (types.strMatching "[0-9]+[KMGTP]|[0-9]{1,3}%")
        );
        example = {
          media = "7T";
          immich = "20%";
          appdata = true;
        };
        description = "The spaces it holds, each at /server/<name>, to the most it may hold (a size in powers of 1024, a share of this filesystem, or true for no limit); a space no disk lists lives on the boot disk.";
      };
    };
  };
in
{
  axon.schema.core =
    { config, ... }:
    {
      options = {
        host = {
          name = mkOption {
            type = types.str;
            readOnly = true;
            description = "The directory name under hosts/, set by the framework.";
          };
          dir = mkOption {
            type = types.path;
            readOnly = true;
            internal = true;
            description = "hosts/<name> inside the flake source, for files read at evaluation.";
          };
          class = mkOption {
            type = types.enum (lib.attrNames classes);
            description = "What kind of machine this is.";
          };
          features = mkOption {
            type = types.listOf (types.enum (lib.attrNames features));
            default = [ ];
            description = "Opt-in features, by directory name under modules/features.";
          };
          state = mkOption {
            type = types.strMatching "[0-9]{2}\\.[0-9]{2}";
            description = "NixOS release the host was installed with, written once and never changed.";
          };
          key = mkOption {
            type = types.str;
            description = "SSH host public key, written once by the installer.";
          };
        };

        user = {
          name = mkOption {
            type = types.strMatching "[a-z_][a-z0-9_-]{0,30}";
            description = "Login name of the one person who uses this host.";
          };
          email = mkOption {
            type = types.str;
            description = "Git identity: author and committer of commits.";
          };
          key = mkOption {
            type = types.str;
            description = "SSH public key: login to other hosts and commit signing.";
          };
        };

        hardware.quirks = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "nixos-hardware module names, for model-specific fixes facter can't detect.";
        };

        locale = {
          timezone = mkOption {
            type = types.str;
            default = "UTC";
            description = "Time zone, e.g. Europe/Berlin.";
          };
          language = mkOption {
            type = types.str;
            default = "en_US.UTF-8";
            description = "Locale for messages and the system language.";
          };
          formats = mkOption {
            type = types.str;
            default = config.locale.language;
            defaultText = "locale.language";
            description = "Locale for dates, numbers and units.";
          };
          keyboard = mkOption {
            type = types.str;
            default = "us";
            description = "xkb layout, used on the console and the desktop.";
          };
          variant = mkOption {
            type = types.str;
            default = "";
            description = "xkb variant of the layout, e.g. nodeadkeys; empty for the plain layout.";
          };
        };

        disk = mkOption {
          description = "disk.boot is the system disk; every other disk.<name> is a btrfs filesystem labelled <name>.";
          type = types.submodule {
            freeformType = types.attrsOf (types.submodule extraDisk);
            options.boot = mkOption {
              type = types.submodule bootDisk;
              description = "The system disk: ESP, swap and the root/nix/persist/home subvolumes.";
            };
          };
        };
      };
    };

  axon.clusterSchema = {
    options = {
      domain = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Services are published as <service>.<domain>.";
      };
      ssh = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        description = "Member to the hosts its user key may log in to.";
      };
      sync = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        description = "Folder to the members that share it; in the syncthing space where a data disk holds it, else in ~/<folder>.";
      };
      external = mkOption {
        default = { };
        description = "Members that take part in relations but are not built from the cluster repo.";
        type = types.attrsOf (
          types.submodule {
            options = {
              key = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "User SSH public key, for [ssh].";
              };
              sync = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Syncthing device id, for [sync].";
              };
            };
          }
        );
      };
      repo = {
        remotes = mkOption {
          type = types.attrsOf types.str;
          default = { };
          description = "Remote name to git URL for the cluster repo; the system git config gives the checkout these remotes.";
        };
        origin = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "The remote that is origin, pulled from and pushed to; the others are mirrors that origin pushes the reviewed branches to.";
        };
      };
    };
  };

  flake.modules.nixos.core =
    { config, ... }:
    {
      options.axon.home = mkOption {
        type = types.str;
        readOnly = true;
        default = config.users.users.${config.axon.user.name}.home;
        defaultText = "the home folder of user.name";
        description = "The user's home folder.";
      };

      options.axon.repo = mkOption {
        type = types.str;
        readOnly = true;
        default = "${config.axon.home}/axon-hosts";
        defaultText = "<home>/axon-hosts";
        description = "Where the checkout lives on the machine: a convention, not configuration.";
      };

      options.axon.hostsWith = mkOption {
        type = types.functionTo (types.attrsOf types.raw);
        readOnly = true;
        default =
          feature: lib.filterAttrs (_: data: lib.elem feature data.host.features) config.axon.cluster.hosts;
        defaultText = "feature: the cluster's hosts that list it";
        description = "A feature to the cluster's hosts that list it, by name.";
      };
    };
}
