#! /bin/zsh

# Parse command-line flags
USE_CA_BUNDLE=false
while [[ $# -gt 0 ]]; do
  case $1 in
    --ca-bundle)
      USE_CA_BUNDLE=true
      shift
      ;;
    *)
      shift
      ;;
  esac
done

if [ -z "$(xcode-select --print-path 2> /dev/null)" ];
then
  # inform softwareupdate to fetch command line tools
  touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress

  # list software updates and return the latest command line tools (skipping potential beta listed first)
  PRODUCT=$(softwareupdate --list | grep "^\*.* Command Line Tools" | tail -n 1 | sed 's/^[^C]* //')

  # download and install command line tools
  softwareupdate --install --no-scan "$PRODUCT"

  # remove temporary file
  rm /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
fi

# create default config dir for nix-darwin
NIX_DARWIN_DIR="/etc/nix-darwin"
sudo mkdir -p "$NIX_DARWIN_DIR"
sudo chown $(id -nu):$(id -ng) "$NIX_DARWIN_DIR"
# /etc is root-owned, so give this user a writable sibling for isolated worktrees.
NIX_DARWIN_WORKTREES_DIR="${NIX_DARWIN_DIR}.worktrees"
sudo mkdir -p "$NIX_DARWIN_WORKTREES_DIR"
sudo chown "$(id -nu):$(id -ng)" "$NIX_DARWIN_WORKTREES_DIR"
find "$NIX_DARWIN_DIR" -mindepth 1 -delete

# create system certificate authority bundle to account for an HTTPS-intercepting man in the middle proxy
CERT_FILE=""
if [ "$USE_CA_BUNDLE" = true ]; then
  CERT_DIR="/usr/local/share/ca-certificates"
  CERT_FILE="$CERT_DIR/cacerts.crt"
  sudo mkdir -p "$CERT_DIR"
  sudo chown $(id -nu):$(id -ng) "$CERT_DIR"
  security export -t certs -p -k /System/Library/Keychains/SystemRootCertificates.keychain > "$CERT_FILE"
  security export -t certs -p -k /Library/Keychains/System.keychain >> "$CERT_FILE"

  # tell nix to use the created bundle instead of its own
  export NIX_SSL_CERT_FILE=$CERT_FILE
fi

if ! type "nix" > /dev/null; then
  # download and install nix
  if [ -z "$CERT_FILE" ]; then
    curl -fsSL https://install.lix.systems/lix | sh -s -- install --enable-flakes --no-confirm
  else
    curl -fsSL https://install.lix.systems/lix | sh -s -- install --enable-flakes --no-confirm --ssl-cert-file "$CERT_FILE"
  fi

  . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
fi

sudo mv /etc/bashrc /etc/bashrc.before-nix-darwin
sudo mv /etc/zshrc /etc/zshrc.before-nix-darwin
sudo mv /etc/nix/nix.conf /etc/nix/nix.conf.before-nix-darwin

cd "$NIX_DARWIN_DIR"

# install nix-darwin using flakes, rebuild the system and switch to the new generation
nix --extra-experimental-features "nix-command flakes" shell nixpkgs#git -c git clone https://github.com/epiccoolguy/autonix /etc/nix-darwin
sudo -H nix --extra-experimental-features "nix-command flakes" run nix-darwin#darwin-rebuild -- switch --flake /etc/nix-darwin

# generate a Secure Enclave-backed SSH key if one does not already exist
SSH_DIR="$HOME/.ssh"
SSH_KEY="$SSH_DIR/id_ecdsa_sk"
SSH_RK_KEY="$SSH_KEY"_rk
SSH_COMMENT="$(id -nu)@$(scutil --get LocalHostName)"
if [ ! -f "${SSH_KEY}" ]; then
  echo 'Generating Secure Enclave SSH key (Touch ID will be required for each use)...'
  mkdir -p "$SSH_DIR"
  chmod 700 "$SSH_DIR"
  # create a non-exportable P-256 key in the Secure Enclave requiring biometrics (skip if identity already exists)
  # label must be "ssh" — ssh-keychain.dylib filters by this label (SSH_KEYCHAIN_LABEL defaults to "ssh")
  if ! sc_auth list-ctk-identities | grep -q " ssh "; then
    sc_auth create-ctk-identity -l ssh -k p-256-ne -t bio
  fi
  # download the key handle from the Secure Enclave into ~/.ssh/id_ecdsa_sk_rk
  echo 'When prompted for a PIN, press Enter (empty) - Touch ID is the authenticator, no PIN is used.'
  (cd "$SSH_DIR" && SSH_SK_PROVIDER=/usr/lib/ssh-keychain.dylib ssh-keygen -K -N "")
  mv "$SSH_RK_KEY" "${SSH_KEY}"
  mv "$SSH_RK_KEY.pub" "${SSH_KEY}.pub"
  # update the key comment to be descriptive (the sc_auth label "ssh" cannot be used as a comment directly)
  ssh-keygen -c -C "${SSH_COMMENT}" -f "${SSH_KEY}" -P ""
  echo "SSH public key: $(cat ${SSH_KEY}.pub)"
  echo 'Add the above public key to GitHub or any other services before using SSH.'
fi

echo 'Done setting up the system. Restart the shell for the "switch" command to become available.'
