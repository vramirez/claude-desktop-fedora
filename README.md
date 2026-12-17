# claude-desktop-fedora

Build a Fedora RPM of Claude Desktop from Anthropic's official Linux `.deb`.

Anthropic ships Claude Desktop for Linux as a `.deb` for Debian and Ubuntu.
This repo turns that same `.deb` into an RPM you can install with `dnf`.

> This is not an Anthropic project. It contains **no Anthropic software**:
> only scripts, plus Anthropic's public signing key to verify downloads. The
> official `.deb` is downloaded from Anthropic, and the RPM is built on your
> own machine.

## Quick start

One command downloads the latest `.deb`, builds the RPM and installs it:

```bash
git clone https://github.com/vramirez/claude-desktop-fedora.git
cd claude-desktop-fedora
./build.sh --download --install
```

- `--download` gets the newest `.deb` from Anthropic's apt repo
  (`downloads.claude.ai`). See [How downloads are verified](#how-downloads-are-verified).
- The `.deb` is saved to `/tmp`. Use `--dest DIR` to save it somewhere else.
  If the same file is already there, it is not downloaded again.
- Leave out `--install` to only build. The RPM is written to `dist/`.

### Use a `.deb` you already have

If you downloaded the `.deb` yourself from
[claude.ai/download](https://claude.ai/download), pass its path instead:

```bash
./build.sh --install ~/Downloads/claude-desktop_amd64.deb
```

`build.sh` also accepts a URL to the `.deb` instead of a file path.

## Update

To see if a newer version is out, without downloading or building:

```bash
./build.sh --check
```

```
Latest:    19.28495.1 (GPG-verified index)
Installed: 19.28495.1
Up to date.
```

It exits with `100` if an update is available (like `dnf check-update`),
`0` if not, and `1` on an error such as a bad signature. In a script, update
only on `100` and pass errors on:

```bash
rc=0; ./build.sh --check || rc=$?
case $rc in
    100) ./build.sh --download --install ;;
    0) ;;
    *) exit "$rc" ;;
esac
```

To update, run `./build.sh --download --install` again.
`dnf` sees a higher version and upgrades in place.

## Uninstall

```bash
sudo dnf remove claude-desktop
```

## What matches the `.deb`

| `.deb` feature | In the RPM |
|---|---|
| App in `/usr/lib/claude-desktop`, `claude-desktop` command | Same files, unchanged |
| Menu entry, icons, `claude://` link handler (needed for sign-in) | Same |
| Chromium sandbox helper (setuid root) | Same |
| GNOME Shell search provider | Same (owned by the package) |
| `.mcpb`, `.dxt`, `.skill` file types | Same (owned by the package) |
| `ccd` terminal launcher | Linked when the `.deb` ships it |
| Dependencies and recommended packages | Same list, Fedora package names |

## What is different, and why

| `.deb` feature | In the RPM | Why |
|---|---|---|
| AppArmor profile | Left out | Fedora uses SELinux and does not block the sandbox |
| Adds Anthropic's apt repo for auto-updates | Left out | No RPM repo is available. Update by rebuilding |
| Lintian overrides | Left out | Debian-only |

The package also accepts `xdg-desktop-portal-xapp`, the portal used by
Fedora Cinnamon, as well as the GTK, GNOME and KDE portals the `.deb` lists.

## How downloads are verified

`--download` checks the same chain of trust that `apt` checks on Debian:

1. The repo's `Release` file must have a good GPG signature from
   Anthropic's signing key, and it must not be past its `Valid-Until` date.
2. The `Packages` list must match the SHA256 listed in `Release`.
3. The `.deb` must match the SHA256 listed in `Packages`. The hash is
   checked on a private copy, and the build uses that copy, so a file
   swapped in a shared folder like `/tmp` can't slip in after the check.

If any step fails, the build stops. A `.deb` that fails its check is deleted.

The public key is in [`keys/claude-desktop-archive.asc`](keys/claude-desktop-archive.asc).
It was copied from the official `.deb`, which embeds it for its own apt
setup. `build.sh` accepts the signature only if the key that made it has
this fingerprint, even if other keys are added to the file:

```
31DD DE24 DDFA B679 F42D  7BD2 BAA9 29FF 1A7E CACE
Anthropic Claude Code Release Signing <security@anthropic.com>
```

To test these checks and `--check` (needs network):

```bash
tests/test-download.sh
```

## Check a build

```bash
tests/check-rpm.sh dist/claude-desktop-*.rpm ~/Downloads/claude-desktop_amd64.deb
```

The script checks that:

- every file in the `.deb` is in the RPM
- the sandbox helper is setuid root
- the search provider and file types are packaged
- every required package exists in your enabled repos

## Requirements

- Fedora on x86_64 (the `.deb` is amd64 only)
- `rpm-build` and `binutils` (`build.sh` installs them if missing)
- `gpg` and `gpgv` for `--download` (part of every Fedora install)
- About 2 GB of free space in `/tmp` while building

## License

The scripts in this repo are MIT licensed. Claude Desktop itself is
proprietary software from Anthropic and is covered by Anthropic's terms.
