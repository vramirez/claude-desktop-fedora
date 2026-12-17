# claude-desktop-fedora

Build a Fedora RPM of Claude Desktop from Anthropic's official Linux `.deb`.

Anthropic ships Claude Desktop for Linux as a `.deb` for Debian and Ubuntu.
This repo turns that same `.deb` into an RPM you can install with `dnf`.

> This is not an Anthropic project. It contains **no Anthropic files**: only
> scripts. The official `.deb` is downloaded from Anthropic, and the RPM is
> built on your own machine.

## Quick start

One command downloads the latest `.deb`, builds the RPM and installs it:

```bash
git clone https://github.com/vramirez/claude-desktop-fedora.git
cd claude-desktop-fedora
./build.sh --download --install
```

- `--download` gets the newest `.deb` from Anthropic's apt repo
  (`downloads.claude.ai`) and checks its SHA256 against the repo index.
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

Run `./build.sh --download --install` again.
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
- About 2 GB of free space in `/tmp` while building

## License

The scripts in this repo are MIT licensed. Claude Desktop itself is
proprietary software from Anthropic and is covered by Anthropic's terms.
