# Repackages Anthropic's official Claude Desktop .deb as an RPM.
# Do not run rpmbuild on this directly: build.sh extracts the .deb into a
# staging tree and passes its path as %%{stagedir} and the version as
# %%{deb_version}. No Anthropic file is ever stored in this repository.

%{!?stagedir: %{error: stagedir is not set; run ./build.sh instead of rpmbuild}}
%{!?deb_version: %{error: deb_version is not set; run ./build.sh instead of rpmbuild}}

# Prebuilt Electron binaries: no debuginfo, no stripping, no build-id links.
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
# The version comes from the .deb, so there is no changelog to date the build from.
%global source_date_epoch_from_changelog 0
# Fedora's default zstd level 19 takes ~9 min on this 700 MB payload; the RPM
# is built and installed on the same machine, so fast beats small.
%global _binary_payload w3T.zstdio

%global appdir %{_prefix}/lib/claude-desktop

Name:           claude-desktop
Version:        %{deb_version}
Release:        1%{?dist}
Summary:        Desktop application for Claude
License:        LicenseRef-Proprietary
URL:            https://claude.ai
ExclusiveArch:  x86_64

# The bundle ships its own Chromium libraries (libffmpeg, libvulkan, ...);
# automatic dependency scanning would make RPM claim to provide them.
AutoReqProv:    no

# One line per Depends entry of the .deb, translated to Fedora names.
Requires:       gtk3
Requires:       libnotify
Requires:       nss
Requires:       xdg-utils
Requires:       at-spi2-core
Requires:       libdrm
Requires:       mesa-libgbm
Requires:       libxcb
Requires:       libsecret
# Debian: kde-cli-tools | kde-runtime | trash-cli | libglib2.0-bin | gvfs (all give "move to trash")
Requires:       glib2
Requires:       glibc >= 2.34
Requires:       libXtst
Requires:       libuuid
Requires:       pipewire-libs
Requires:       xdg-desktop-portal
# xapp is not in the .deb list; it is the portal backend Fedora Cinnamon uses.
Requires:       (xdg-desktop-portal-gtk or xdg-desktop-portal-gnome or xdg-desktop-portal-kde or xdg-desktop-portal-xapp)

# The .deb's Recommends, translated to Fedora names.
Recommends:     alsa-lib
Recommends:     libayatana-appindicator-gtk3
Recommends:     ca-certificates
Recommends:     gnome-keyring
Recommends:     bubblewrap
Recommends:     socat
Recommends:     openssh-clients
Recommends:     qemu-system-x86
Recommends:     edk2-ovmf
Recommends:     virtiofsd

%description
Claude Desktop, repackaged unchanged from Anthropic's official Debian package
for Fedora. Not an official Anthropic build.

%prep
test -x %{stagedir}%{appdir}/claude-desktop

%build

%install
cp -a %{stagedir}/usr %{buildroot}/
# Debian-only metadata.
rm -rf %{buildroot}%{_datadir}/lintian
# The Chromium sandbox helper must be setuid root, as in the .deb.
chmod 4755 %{buildroot}%{appdir}/chrome-sandbox

# The .deb's postinst copies these into place at install time; here the
# package owns them, so rpm removes them on uninstall (replaces its postrm).
install -Dpm 0644 %{buildroot}%{appdir}/resources/gnome-search-provider/com.anthropic.Claude.search-provider.ini \
    %{buildroot}%{_datadir}/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini
install -Dpm 0644 %{buildroot}%{appdir}/resources/gnome-search-provider/com.anthropic.Claude.SearchProvider.service \
    %{buildroot}%{_datadir}/dbus-1/services/com.anthropic.Claude.SearchProvider.service
install -Dpm 0644 %{buildroot}%{appdir}/resources/linux-mime/com.anthropic.Claude.xml \
    %{buildroot}%{_datadir}/mime/packages/com.anthropic.Claude.xml

# The postinst links /usr/bin/ccd only when the build ships the launcher;
# build.sh sets with_ccd when it finds resources/bin/ccd in the .deb.
%if 0%{?with_ccd}
ln -s ../lib/claude-desktop/resources/bin/ccd %{buildroot}%{_bindir}/ccd
%endif

# Fedora's shared-mime-info, desktop-file-utils and hicolor-icon-theme file
# triggers refresh their caches, so no %%post/%%postun scriptlets are needed.

%files
%defattr(-,root,root,-)
%{_bindir}/claude-desktop
%if 0%{?with_ccd}
%{_bindir}/ccd
%endif
%{appdir}
%{_datadir}/applications/com.anthropic.Claude.desktop
%{_datadir}/icons/hicolor/*/apps/claude-desktop.png
%{_datadir}/pixmaps/claude-desktop.png
%{_datadir}/doc/claude-desktop
%{_datadir}/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini
%{_datadir}/dbus-1/services/com.anthropic.Claude.SearchProvider.service
%{_datadir}/mime/packages/com.anthropic.Claude.xml
