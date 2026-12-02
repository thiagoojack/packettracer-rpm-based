#!/bin/bash
#
# setup.sh - Start the Cisco Packet Tracer installer
#
# Autor: Thiago Jack <thiagoojack@gmail.com>
#
#  ----------------------------------------------------------------
#   This program permits you can Install or Uninstall Cisco Packet
#   Tracer in RPM based systems.
#
#   This program looks for Cisco Packet Tracer installer in the
#   HOME directory and provides the user with a list of installers
#   to choose from and install.


# Initialization of variables

BACKTITLE='Cisco Packet Tracer Installer'
DEF_PACKAGE_MANAGER=0
DEPS=(
  'qt5-qtmultimedia.x86_64'   \
  'qt5-qtwebengine.x86_64'    \
  'qt5-qtnetworkauth.x86_64'  \
  'qt5-qtwebsockets.x86_64'   \
  'qt5-qtwebchannel.x86_64'   \
  'qt5-qtscript.x86_64'       \
  'qt5-qtlocation.x86_64'     \
  'qt5-qtsvg.x86_64'          \
  'qt5-qtspeech'              \
)
INSTALLER_BASENAME=''
IS_RHEL_BASED=0
LOCALIZED_VERSIONS=()
OS_VERSION=`sed -n '/^NAME/p' /etc/os-release |\
            cut -f2 -d '=' |\
            sed 's/"// g'`
PACKAGE_MANAGER=''
PATH_TO_PT=''
PTDIR='/opt/pt'
RHEL_LIKE=(
  'Fedora Linux'              \
  'Red Hat Enterprise Linux'  \
  'CentOS Linux'              \
  'Rocky Linux'               \
  'Alma Linux'                \
)
SUSE=(
  'SUSE Linux'            \
  'OpenSUSE Leap'         \
  'OpenSUSE Tumbleweed'   \
)


# The LOCALIZED_VERSIONS variable will be store a list of installers
# versions localized in HOME direcotory.

# Functions

install() {
  if [ -e /opt/pt ]; then
    echo "Removing old version of Packet Tracer from /opt/pt"
    sudo rm -rf /opt/pt
    sudo rm -rf /usr/share/applications/cisco-pt.desktop
    sudo rm -rf /usr/share/applications/cisco-ptsa.desktop
    sudo rm -rf /usr/share/applications/cisco7-pt.desktop
    sudo rm -rf /usr/share/applications/cisco7-ptsa.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-pt.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-ptsa.desktop
    sudo update-mime-database /usr/share/mime
    sudo gtk-update-icon-cache --force /usr/share/icons/gnome

    sudo rm -f /usr/local/bin/packettracer
    sudo rm -f /usr/share/icons/hicolor/48x48/apps/cisco-pt.png
  fi

  rm -rf packettracer
  mkdir packettracer || return 1
  echo "Extracting files..."
  sleep 2
  ar -x "$PATH_TO_PT" --output=packettracer || return 1
  tar -xf packettracer/control.tar.xz --directory=packettracer || return 1
  tar -xf packettracer/data.tar.xz --directory=packettracer || return 1

  # Newer packages (9.x) ship only an AppImage; older ones also have usr/
  if [ -f packettracer/opt/pt/packettracer.AppImage ]; then
    install_appimage || return 1
  else
    install_classic || return 1
  fi

  sudo rm -rf packettracer
}

install_appimage() {
  # Take the license text and icon out of the AppImage
  local appimage="$PWD/packettracer/opt/pt/packettracer.AppImage"
  local file
  for file in license.txt app.png pt-manage.sh; do
    (cd packettracer && "$appimage" --appimage-extract "$file" > /dev/null) || return 1
  done

  if ! eula_accepted && ! ask_eula; then
    sudo rm -rf packettracer
    echo "EULA not accepted. Packet Tracer was not installed." >&2
    return 1
  fi
  clear

  echo "Copying files..."
  sudo cp -r packettracer/opt / || return 1

  echo "Installing dependencies..."
  sudo $PACKAGE_MANAGER install -y fuse-libs || return 1

  sudo install -Dm644 packettracer/squashfs-root/app.png \
    /usr/share/icons/hicolor/48x48/apps/cisco-pt.png || return 1

  # The EULA was accepted above, so don't let the package ask again
  sudo DEBIAN_FRONTEND=noninteractive ./packettracer/postinst || return 1

  # postinst runs as root and leaves root-owned files in the user's home
  local user user_home dir
  user=${SUDO_USER:-$USER}
  user_home=$(getent passwd "$user" | cut -d: -f6)
  for dir in "$user_home/.local/share/icons" "$user_home"/.local/share/applications/CiscoPacketTracer*.desktop; do
    if [ -e "$dir" ]; then
      sudo chown -R "$user:$(id -gn "$user")" "$dir" || return 1
    fi
  done

  # postinst normally creates a menu entry for the user who ran sudo.
  # Only add a system-wide one if it did not, to avoid duplicates.
  if compgen -G "$user_home/.local/share/applications/CiscoPacketTracer-*.desktop" > /dev/null; then
    return 0
  fi

  sudo tee /usr/share/applications/cisco-pt.desktop > /dev/null <<DESKTOP || return 1
[Desktop Entry]
Type=Application
Name=Cisco Packet Tracer
Exec=/usr/local/bin/packettracer --no-sandbox %f
Icon=cisco-pt
Terminal=false
Categories=Education;Network;
DESKTOP
}

# The package only asks for the EULA if the user has no marker file for this
# version yet; use the same check as its pt-manage.sh
eula_accepted() {
  local version user_home
  version=$(sed -n 's/^ptver=//p' packettracer/squashfs-root/pt-manage.sh)
  user_home=$(getent passwd "${SUDO_USER:-$USER}" | cut -d: -f6)
  [ -n "$version" ] &&
    [ -f "$user_home/.local/.packettracer/eula-Cisco_Packet_Tracer_$version" ]
}

# Show the license notice and the current documents it links to
ask_eula() {
  local license=packettracer/squashfs-root/license.txt
  local eula=packettracer/eula.txt
  local url

  sudo $PACKAGE_MANAGER install -y curl poppler-utils || return 1
  cp "$license" "$eula" || return 1

  for url in $(grep -oE 'https://www\.cisco\.com/[^")[:space:]]+' "$license"); do
    printf '\n\n===== %s =====\n\n' "$url" >> "$eula"
    if ! { curl -fsSL -m 30 -o packettracer/doc.pdf "$url" &&
           pdftotext -layout packettracer/doc.pdf - >> "$eula" 2> /dev/null; }; then
      echo "Could not load this document. Please read it at the address above before accepting." >> "$eula"
    fi
  done

  dialog --backtitle "$BACKTITLE on $OS_VERSION" \
    --title 'License (arrows/PgDn to scroll, Enter when done)' \
    --exit-label 'Continue' --textbox "$eula" 0 0 || return 1

  dialog --backtitle "$BACKTITLE on $OS_VERSION" \
    --yes-label 'Accept' --no-label 'Decline' --defaultno \
    --yesno 'Do you accept the Cisco EULA and the supplemental terms for Packet Tracer?' 7 60
}

install_classic() {
  echo "Copying files..."
  sleep 2
  sudo cp -r packettracer/usr packettracer/opt / || return 1
  sudo sed -i 's/packettracer/packettracer --no-sandbox args/' /usr/share/applications/cisco-pt.desktop || return 1
  sudo ./packettracer/postinst || return 1

  if [ $IS_RHEL_BASED == 1 ]; then
    echo "Installing dependencies for RHEL based..."
    sleep 1
    sudo dnf install -y epel-release compat-openssl11 || return 1
  fi

  echo "Installing dependencies..."
  sleep 2
  sudo $PACKAGE_MANAGER install -y "${DEPS[@]}" || return 1
}

locate_installers() {
  c=1
  for installer in $(sudo find /home -type f -name 'CiscoPacketTracer*'); do
    INSTALLER_BASENAME=`basename $installer`
    version=$(cut -f2 -d "_" <<< $INSTALLER_BASENAME)
    LOCALIZED_VERSIONS[$c]=$version
    LOCALIZED_INSTALLERS[$c]=$installer
    ((c++))
  done
}

remove_old_version() {
  if [ -e /opt/pt ]; then
    echo "Removing old version of Packet Tracer from /opt/pt"
    sudo rm -rf /opt/pt
    sudo rm -rf /usr/share/applications/cisco-pt.desktop
    sudo rm -rf /usr/share/applications/cisco-ptsa.desktop
    sudo rm -rf /usr/share/applications/cisco7-pt.desktop
    sudo rm -rf /usr/share/applications/cisco7-ptsa.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-pt.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-ptsa.desktop
    sudo update-mime-database /usr/share/mime
    sudo gtk-update-icon-cache --force /usr/share/icons/gnome

    sudo rm -f /usr/local/bin/packettracer
    sudo rm -f /usr/share/icons/hicolor/48x48/apps/cisco-pt.png
  fi
}

show_menu() {
  dialog --stdout \
  --backtitle "$BACKTITLE on $OS_VERSION" \
  --menu 'Select an option:'\
  0 0 0                     \
  $(
    c=1
    for arg in "$@"; do
      echo $c $arg;
      ((c++))
    done
  )
}

uninstall() {
  if [ -e /opt/pt ]; then
    # Remove the per-user menu entry and icons created by the AppImage
    if [ -f /opt/pt/packettracer.AppImage ]; then
      sudo /opt/pt/packettracer.AppImage --pt-deactivate
    fi

    sudo rm -rf /opt/pt
    sudo rm -rf /usr/share/applications/cisco-pt.desktop
    sudo rm -rf /usr/share/applications/cisco-ptsa.desktop
    sudo rm -rf /usr/share/applications/cisco7-pt.desktop
    sudo rm -rf /usr/share/applications/cisco7-ptsa.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-pt.desktop
    sudo xdg-desktop-menu uninstall /usr/share/applications/cisco-ptsa.desktop
    sudo update-mime-database /usr/share/mime
    sudo gtk-update-icon-cache --force /usr/share/icons/gnome

    sudo rm -f /usr/local/bin/packettracer
    sudo rm -f /usr/share/icons/hicolor/48x48/apps/cisco-pt.png
  fi
}

# Identify Operating System to define package manager
# to be used to install dependencies
for os in "${RHEL_LIKE[@]}"; do
  if [ "$OS_VERSION" == "$os" ]; then
    PACKAGE_MANAGER="dnf"

    if [[ $os == "CentOS Linux" ]] || [[ $os == "Rocky Linux" ]]; then
      IS_RHEL_BASED=1
    fi

  else
    for os in "${SUSE[@]}"; do
      if [ "$OS_VERSION" == "$os" ]; then
        PACKAGE_MANAGER="zypper"
      fi
    done
  fi
done

sudo $PACKAGE_MANAGER install -y dialog

while : ; do

  dialog \
  --backtitle "$BACKTITLE on $OS_VERSION" \
  --msgbox "Welcome to $BACKTITLE!" 6 40
    
  main_menu=`show_menu Install/Upgrade Uninstall`

  [ $? -ne 0 ] && break

  case "$main_menu" in
    1 ) locate_installers
        select_version=`show_menu "${LOCALIZED_INSTALLERS[@]}"`

        [ $? -eq 1 ] && break
        
        PATH_TO_PT="${LOCALIZED_INSTALLERS[$((select_version))]}"

        dialog --backtitle "$BACKTITLE on $OS_VERSION" \
        --yesno "Do you want to install the \
        ${LOCALIZED_VERSIONS[$select_version]} \
        version of Cisco Packet Tracer?" \
        6 60
        
        if [ $? = 0 ]; then
          if install; then
            dialog --backtitle "$BACKTITLE on $OS_VERSION"\
            --title 'Nice!'\
            --msgbox "Cisco Packet Tracer ${LOCALIZED_VERSIONS[$((select_version))]} was installed." \
            6 40
          else
            echo "Installation failed. See the error messages above." >&2
            exit 1
          fi
          break
        fi
      ;;
    2 ) dialog --backtitle "$BACKTITLE on $OS_VERSION" \
        --yesno 'Do you realy want to uninstall Cisco Packet Tracer?'\
        0 0

        if [ $? = 0 ]; then
          uninstall
          dialog --backtitle "$BACKTITLE on $OS_VERSION"\
          --title 'Uninstalled'\
          --msgbox 'Cisco Packet Tracer was uninstalled.' \
          6 40
        fi
        break
      ;;
    0 ) break ;;
  esac
      
done
