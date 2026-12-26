#!/bin/bash

set -e

echo "🚀 Starting Debian setup..."

# Check if running on Debian/Ubuntu
if [[ ! -f /etc/debian_version ]]; then
  echo "❌ This script is only for Debian-based systems"
  exit 1
fi

# Existing on-disk location of the Obsidian vault (can be passed as $1 or prompted
# interactively). This is the real directory -- it must already exist; setup never
# creates it. It gets symlinked to the stable path ~/src/obsidian, which is what all
# downstream wiring below references.
OBSIDIAN_VAULT_SOURCE="${1:-}"

# Function to prompt for yes/no
prompt_yes_no() {
  local prompt="$1"
  local response
  while true; do
    read -p "$prompt (y/n): " response
    case "$response" in
    [Yy]*) return 0 ;;
    [Nn]*) return 1 ;;
    *) echo "Please answer y or n." ;;
    esac
  done
}

git_global_excludes_needs_setup() {
  if ! command -v git &>/dev/null; then
    return 0
  fi

  local excludes_file
  excludes_file=$(git config --global --get core.excludesfile 2>/dev/null || true)

  if [[ -z "$excludes_file" ]] || [[ ! -f "$excludes_file" ]]; then
    return 0
  fi

  local entry
  for entry in ".DS_Store" ".env" ".zvec-grep/"; do
    if ! grep -Fxq "$entry" "$excludes_file"; then
      return 0
    fi
  done

  return 1
}

configure_git_global_excludes() {
  if ! command -v git &>/dev/null; then
    echo "Skipping Git global excludes setup because Git is not installed"
    return
  fi

  local excludes_file
  excludes_file=$(git config --global --get core.excludesfile 2>/dev/null || true)

  if [[ -z "$excludes_file" ]]; then
    excludes_file="$HOME/.config/git/ignore"
  fi

  if [[ -e "$excludes_file" && ! -f "$excludes_file" ]]; then
    echo "Skipping Git global excludes setup because $excludes_file is not a regular file"
    return
  fi

  mkdir -p "$(dirname "$excludes_file")"
  touch "$excludes_file"

  local entry
  for entry in ".DS_Store" ".env" ".zvec-grep/"; do
    grep -Fxq "$entry" "$excludes_file" || printf '\n%s\n' "$entry" >>"$excludes_file"
  done

  git config --global core.excludesfile "$excludes_file"
  echo "Configured Git global excludes: $excludes_file"
}

git_global_hooks_dir() {
  echo "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/git-hooks"
}

git_global_hooks_needs_setup() {
  command -v git &>/dev/null || return 1
  [[ "$(git config --global --get core.hooksPath 2>/dev/null || true)" != "$(git_global_hooks_dir)" ]]
}

configure_git_global_hooks() {
  if ! command -v git &>/dev/null; then
    echo "Skipping shared Git hooks because Git is not installed"
    return
  fi

  local hooks_dir current
  hooks_dir=$(git_global_hooks_dir)
  current=$(git config --global --get core.hooksPath 2>/dev/null || true)
  if [[ -n "$current" && "$current" != "$hooks_dir" ]]; then
    echo "Skipping shared Git hooks: core.hooksPath is already set to $current"
    return
  fi

  git config --global core.hooksPath "$hooks_dir"
  echo "Configured shared Git hooks: $hooks_dir (see git-hooks/ in the dotfiles README)"
}

APT_WAIT_TIMEOUT="${APT_WAIT_TIMEOUT:-300}"

apt_lock_processes() {
  pgrep -af '(^|[[:space:]/])(apt|apt-get|aptitude|dpkg)([[:space:]]|$)|apt.systemd.daily|unattended-upgrade($|[[:space:]])' || true
}

wait_for_apt() {
  local waited=0
  local processes

  while true; do
    processes="$(apt_lock_processes)"

    if [[ -z "$processes" ]]; then
      return 0
    fi

    if (( waited == 0 )); then
      echo "Waiting for apt/dpkg to become available..."
    fi

    if (( waited >= APT_WAIT_TIMEOUT )); then
      echo "apt/dpkg is still busy after ${APT_WAIT_TIMEOUT}s:"
      echo "$processes" | sed 's/^/   /'
      echo "Do not delete apt lock files. If a listed process is stale, stop it with sudo and run: sudo dpkg --configure -a"
      return 1
    fi

    sleep 5
    ((waited += 5))
  done
}

echo ""
echo "📋 Let's configure what to install..."
echo ""

# Ask about each component upfront
CONFIGURE_SUDO=false
INSTALL_BUILD_ESSENTIAL=false
INSTALL_CURL=false
INSTALL_RSYNC=false
INSTALL_GIT=false
CONFIGURE_GLOBAL_GIT_EXCLUDES=false
CONFIGURE_GLOBAL_GIT_HOOKS=false
INSTALL_UV=false
INSTALL_EUPORIE=false
INSTALL_GIT_FILTER_REPO=false
INSTALL_GIT_LFS=false
INSTALL_TMUX=false
INSTALL_GH=false
INSTALL_OPENSSH_SERVER=false
INSTALL_BRAVE=false
INSTALL_VSCODE=false
INSTALL_NVM=false
INSTALL_NODE=false
INSTALL_ZVEC_GREP=false
CONFIGURE_ZVEC_GREP=false
INSTALL_CLAUDE_CODE=false
INSTALL_ANTIGRAVITY_CLI=false
REGISTER_TODOIST_MCP=false
INSTALL_PYENV=false
INSTALL_PYTHON=false
INSTALL_GOOGLE_CHROME=false
INSTALL_TRANSMISSION=false
INSTALL_OBSIDIAN=false
INSTALL_SPOTIFY=false
INSTALL_ADB=false
INSTALL_SCRCPY=false
INSTALL_FLAMESHOT=false
INSTALL_I3=false
INSTALL_POLYBAR=false
INSTALL_ROFI=false
INSTALL_PICOM=false
INSTALL_WHATSAPP=false
INSTALL_RCLONE=false
INSTALL_TAILSCALE=false
INSTALL_IMMICH=false
INSTALL_JELLYFIN=false
INSTALL_COPYQ=false
INSTALL_REMMINA=false
INSTALL_WINE=false
INSTALL_NVIM=false
INSTALL_GHOSTTY=false
LINK_DOTFILES=false
INSTALL_LLAMACPP=false
INSTALL_MYSQL=false
INSTALL_DOCKER=false
INSTALL_STARSHIP=false
INSTALL_FZF=false
INSTALL_ZOXIDE=false
INSTALL_RIPGREP=false
INSTALL_FD=false
INSTALL_BAT=false
INSTALL_EZA=false
INSTALL_DELTA=false
INSTALL_BTOP=false
INSTALL_HTOP=false
INSTALL_GLAB=false
INSTALL_NVIDIA_DRIVER=false

# Check if current user needs sudo configuration
CURRENT_USER=$(whoami)
if ! sudo -l &>/dev/null 2>&1 || ! sudo -n true 2>/dev/null; then
  if prompt_yes_no "🔐 Configure sudo access for user '$CURRENT_USER'?"; then
    CONFIGURE_SUDO=true
  fi
else
  echo "✅ User '$CURRENT_USER' already has sudo access"
fi

# Check build-essential
if ! dpkg -l | grep -q "^ii  build-essential"; then
  if prompt_yes_no "🔧 Install build-essential (compiler and build tools)?"; then
    INSTALL_BUILD_ESSENTIAL=true
  fi
else
  echo "✅ build-essential already installed"
fi

# Check NVIDIA proprietary driver (provides nvidia-smi). Debian ships it in
# the non-free component, so this also enables contrib + non-free in sources.list.
if lspci 2>/dev/null | grep -qi 'nvidia'; then
  if ! command -v nvidia-smi &>/dev/null; then
    if prompt_yes_no "🎮 NVIDIA GPU detected. Install nvidia-driver (enables contrib + non-free + non-free-firmware, may require MOK enrollment under Secure Boot, requires reboot)?"; then
      INSTALL_NVIDIA_DRIVER=true
    fi
  else
    echo "✅ nvidia-driver already installed"
  fi
fi

# Check curl
if ! command -v curl &>/dev/null; then
  if prompt_yes_no "📡 Install curl?"; then
    INSTALL_CURL=true
  fi
else
  echo "✅ curl already installed"
fi

# Check rsync
if ! command -v rsync &>/dev/null; then
  if prompt_yes_no "🔄 Install rsync (file sync utility)?"; then
    INSTALL_RSYNC=true
  fi
else
  echo "✅ rsync already installed"
fi

# Check Git
if ! command -v git &>/dev/null; then
  if prompt_yes_no "📚 Install Git?"; then
    INSTALL_GIT=true
  fi
else
  echo "✅ Git already installed"
fi

if [[ "$INSTALL_GIT" == true ]] || command -v git &>/dev/null; then
  if git_global_excludes_needs_setup; then
    if prompt_yes_no "Configure Git global excludes for .DS_Store, .env, and .zvec-grep/?"; then
      CONFIGURE_GLOBAL_GIT_EXCLUDES=true
    fi
  else
    echo "Git global excludes already cover .DS_Store, .env, and .zvec-grep/"
  fi
  if git_global_hooks_needs_setup; then
    if prompt_yes_no "Use the shared Git hooks (commit message and secret checks) for all repositories?"; then
      CONFIGURE_GLOBAL_GIT_HOOKS=true
    fi
  fi
fi

# Check git-filter-repo
if ! command -v git-filter-repo &>/dev/null; then
  if prompt_yes_no "🧹 Install git-filter-repo?"; then
    INSTALL_GIT_FILTER_REPO=true
  fi
else
  echo "✅ git-filter-repo already installed"
fi

# Check git-lfs
if ! command -v git-lfs &>/dev/null; then
  if prompt_yes_no "📦 Install git-lfs (Git Large File Storage)?"; then
    INSTALL_GIT_LFS=true
  fi
else
  echo "✅ git-lfs already installed"
fi

# Check gh (GitHub CLI)
if ! command -v gh &>/dev/null; then
  if prompt_yes_no "Install gh (GitHub CLI)?"; then
    INSTALL_GH=true
  fi
else
  echo "✅ gh already installed"
fi

# Check tmux
if ! command -v tmux &>/dev/null; then
  if prompt_yes_no "💻 Install tmux (terminal multiplexer)?"; then
    INSTALL_TMUX=true
  fi
else
  echo "✅ tmux already installed"
fi

# Check nvim
if ! command -v nvim &>/dev/null; then
  if prompt_yes_no "📝 Install Neovim (text editor)?"; then
    INSTALL_NVIM=true
  fi
else
  echo "✅ Neovim already installed"
fi

# Check openssh-server
if ! systemctl is-enabled ssh &>/dev/null && ! systemctl is-enabled sshd &>/dev/null; then
  if prompt_yes_no "🔐 Install OpenSSH Server (for remote SSH access)?"; then
    INSTALL_OPENSSH_SERVER=true
  fi
else
  echo "✅ OpenSSH Server already installed"
fi

# Check uv
if ! command -v uv &>/dev/null; then
  if prompt_yes_no "🐍 Install uv (Python package manager)?"; then
    INSTALL_UV=true
  fi
else
  echo "✅ uv already installed"
fi

# Check euporie (TUI Jupyter notebook editor, installed as a uv tool)
if ! command -v euporie &>/dev/null; then
  if command -v uv &>/dev/null || [[ "$INSTALL_UV" == true ]]; then
    if prompt_yes_no "📓 Install euporie (terminal Jupyter notebook editor)?"; then
      INSTALL_EUPORIE=true
    fi
  fi
else
  echo "✅ euporie already installed"
fi

# Check llama.cpp
if ! command -v llama-cli &>/dev/null; then
  if prompt_yes_no "🦙 Install llama.cpp (LLM inference engine)?"; then
    INSTALL_LLAMACPP=true
  fi
else
  echo "✅ llama.cpp already installed"
fi

# Check NVM
if [[ ! -d "$HOME/.nvm" ]] || [[ ! -s "$HOME/.nvm/nvm.sh" ]]; then
  if prompt_yes_no "📦 Install NVM (Node Version Manager)?"; then
    INSTALL_NVM=true
    # Ask about Node.js if installing NVM
    if prompt_yes_no "   Install Node.js LTS via NVM?"; then
      INSTALL_NODE=true
    fi
  fi
else
  echo "✅ NVM already installed"
  # Load NVM to check for Node
  export NVM_DIR="$HOME/.nvm"
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"

  # Ask about Node.js if NVM exists but Node doesn't
  if ! command -v node &>/dev/null; then
    if prompt_yes_no "📦 Install Node.js LTS via NVM?"; then
      INSTALL_NODE=true
    fi
  else
    echo "✅ Node.js already installed"
    # Check npm separately
    if ! command -v npm &>/dev/null; then
      echo "⚠️  npm not found (this is unusual - npm usually comes with Node.js)"
      if prompt_yes_no "📦 Reinstall Node.js to get npm?"; then
        INSTALL_NODE=true
      fi
    else
      echo "✅ npm already installed"
    fi
  fi
fi

# Check zvec-grep
if ! command -v zg &>/dev/null; then
  if prompt_yes_no "Install zvec-grep (local search for agents; requires Node.js 22+)?"; then
    INSTALL_ZVEC_GREP=true
  fi
else
  echo "zvec-grep already installed"
fi

if [[ "$INSTALL_ZVEC_GREP" == true ]] || command -v zg &>/dev/null; then
  if prompt_yes_no "Configure zvec-grep for Codex, Claude Code and agy?"; then
    CONFIGURE_ZVEC_GREP=true
  fi
fi

# Check Claude Code CLI
if ! command -v claude &>/dev/null; then
  if prompt_yes_no "🤖 Install Claude Code CLI (Anthropic)?"; then
    INSTALL_CLAUDE_CODE=true
  fi
else
  echo "✅ Claude Code CLI already installed"
fi

# Check Antigravity CLI (agy)
if ! command -v agy &>/dev/null; then
  if prompt_yes_no "Install Google Antigravity CLI (agy)?"; then
    INSTALL_ANTIGRAVITY_CLI=true
  fi
else
  echo "Antigravity CLI (agy) already installed"
fi

if [[ "$INSTALL_CLAUDE_CODE" == true || "$INSTALL_ANTIGRAVITY_CLI" == true ]] || command -v claude &>/dev/null || command -v agy &>/dev/null; then
  if prompt_yes_no "Register the Todoist MCP server with Claude Code and agy?"; then
    REGISTER_TODOIST_MCP=true
  fi
fi

# MCP Agent Mail (local coordination server for coding agents)
INSTALL_AGENT_MAIL=false
if [[ ! -x "$HOME/.local/bin/mcp-agent-mail" ]]; then
  if prompt_yes_no "Install MCP Agent Mail (local agent coordination server)?"; then
    INSTALL_AGENT_MAIL=true
  fi
else
  echo "MCP Agent Mail already installed: $("$HOME/.local/bin/mcp-agent-mail" --version 2>/dev/null)"
fi

# Check OpenAI Codex CLI
INSTALL_CODEX=false
if ! command -v codex &>/dev/null; then
  if prompt_yes_no "🤖 Install OpenAI Codex CLI?"; then
    INSTALL_CODEX=true
  fi
else
  echo "✅ OpenAI Codex CLI already installed"
fi

# Check Bitwarden CLI
INSTALL_BITWARDEN=false
if ! command -v bw &>/dev/null; then
  if prompt_yes_no "🔐 Install Bitwarden CLI?"; then
    INSTALL_BITWARDEN=true
  fi
else
  echo "✅ Bitwarden CLI already installed"
fi

# Check pyenv
if ! command -v pyenv &>/dev/null; then
  if prompt_yes_no "🐍 Install pyenv (Python version manager)?"; then
    INSTALL_PYENV=true
    # Ask about Python if installing pyenv
    if prompt_yes_no "   Install Python via pyenv?"; then
      INSTALL_PYTHON=true
      read -p "   Enter Python version (e.g., 3.13): " PYTHON_VERSION
    fi
  fi
else
  echo "✅ pyenv already installed"
  # Ask about Python if pyenv exists but no global Python set
  if ! pyenv global &>/dev/null || [[ "$(pyenv global)" == "system" ]]; then
    if prompt_yes_no "🐍 Install Python via pyenv?"; then
      INSTALL_PYTHON=true
      read -p "   Enter Python version (e.g., 3.13): " PYTHON_VERSION
    fi
  else
    echo "✅ Python already configured via pyenv: $(pyenv global)"
  fi
fi

# Check starship
if ! command -v starship &>/dev/null; then
  if prompt_yes_no "Install starship (shell prompt)?"; then
    INSTALL_STARSHIP=true
  fi
else
  echo "starship already installed"
fi

# Check fzf
if ! command -v fzf &>/dev/null; then
  if prompt_yes_no "Install fzf (fuzzy finder)?"; then
    INSTALL_FZF=true
  fi
else
  echo "fzf already installed"
fi

# Check zoxide
if ! command -v zoxide &>/dev/null; then
  if prompt_yes_no "Install zoxide (smart directory jumper)?"; then
    INSTALL_ZOXIDE=true
  fi
else
  echo "zoxide already installed"
fi

# Check ripgrep
if ! command -v rg &>/dev/null; then
  if prompt_yes_no "Install ripgrep (fast code search)?"; then
    INSTALL_RIPGREP=true
  fi
else
  echo "ripgrep already installed"
fi

# Check fd
if ! command -v fd &>/dev/null && ! command -v fdfind &>/dev/null; then
  if prompt_yes_no "Install fd (fast file finder, used by Telescope)?"; then
    INSTALL_FD=true
  fi
else
  echo "fd already installed"
fi

# Check bat
if ! command -v bat &>/dev/null && ! command -v batcat &>/dev/null; then
  if prompt_yes_no "Install bat (cat clone with syntax highlighting)?"; then
    INSTALL_BAT=true
  fi
else
  echo "bat already installed"
fi

# Check eza
if ! command -v eza &>/dev/null; then
  if prompt_yes_no "Install eza (modern ls replacement)?"; then
    INSTALL_EZA=true
  fi
else
  echo "eza already installed"
fi

# Check delta
if ! command -v delta &>/dev/null; then
  if prompt_yes_no "Install delta (git diff viewer)?"; then
    INSTALL_DELTA=true
  fi
else
  echo "delta already installed"
fi

# Check btop
if ! command -v btop &>/dev/null; then
  if prompt_yes_no "Install btop (system resource monitor)?"; then
    INSTALL_BTOP=true
  fi
else
  echo "btop already installed"
fi

# Check htop
if ! command -v htop &>/dev/null; then
  if prompt_yes_no "Install htop (interactive process viewer)?"; then
    INSTALL_HTOP=true
  fi
else
  echo "htop already installed"
fi

# Check glab
if ! command -v glab &>/dev/null; then
  if prompt_yes_no "Install glab (GitLab CLI)?"; then
    INSTALL_GLAB=true
  fi
else
  echo "glab already installed"
fi

# GUI Applications
if command -v dpkg &>/dev/null; then
  # Check Brave Browser
  if ! command -v brave-browser &>/dev/null && ! dpkg -l | grep -q brave-browser; then
    if prompt_yes_no "🦁 Install Brave Browser?"; then
      INSTALL_BRAVE=true
    fi
  else
    echo "✅ Brave Browser already installed"
  fi

  # Check Google Chrome
  if ! command -v google-chrome &>/dev/null && ! dpkg -l | grep -q google-chrome; then
    if prompt_yes_no "🌐 Install Google Chrome?"; then
      INSTALL_GOOGLE_CHROME=true
    fi
  else
    echo "✅ Google Chrome already installed"
  fi

  # Check Visual Studio Code
  if ! command -v code &>/dev/null && ! dpkg -l | grep -q "^ii  code"; then
    if prompt_yes_no "💻 Install Visual Studio Code?"; then
      INSTALL_VSCODE=true
    fi
  else
    echo "✅ Visual Studio Code already installed"
  fi

  # Check Transmission
  if ! command -v transmission-gtk &>/dev/null; then
    if prompt_yes_no "📥 Install Transmission (BitTorrent client)?"; then
      INSTALL_TRANSMISSION=true
    fi
  else
    echo "✅ Transmission already installed"
  fi

  # Check Obsidian (official .deb)
  if ! command -v obsidian &>/dev/null && ! dpkg -l | grep -q "^ii  obsidian"; then
    if prompt_yes_no "📝 Install Obsidian (note-taking app)?"; then
      INSTALL_OBSIDIAN=true
    fi
  else
    echo "✅ Obsidian already installed"
  fi

  # Check Spotify
  if ! command -v spotify &>/dev/null && ! dpkg -l | grep -q spotify-client; then
    if prompt_yes_no "🎵 Install Spotify?"; then
      INSTALL_SPOTIFY=true
    fi
  else
    echo "✅ Spotify already installed"
  fi

  # Check ADB
  if ! command -v adb &>/dev/null; then
    if prompt_yes_no "📱 Install Android Platform Tools (ADB)?"; then
      INSTALL_ADB=true
    fi
  else
    echo "✅ Android Platform Tools (ADB) already installed"
  fi

  # Check scrcpy
  if ! command -v scrcpy &>/dev/null; then
    if prompt_yes_no "📱 Install scrcpy (screen mirroring for Android)?"; then
      INSTALL_SCRCPY=true
    fi
  else
    echo "✅ scrcpy already installed"
  fi

  # Check Flameshot
  if ! command -v flameshot &>/dev/null; then
    if prompt_yes_no "📸 Install Flameshot (screenshot tool)?"; then
      INSTALL_FLAMESHOT=true
    fi
  else
    echo "✅ Flameshot already installed"
  fi

  # Check i3 window manager
  if ! command -v i3 &>/dev/null; then
    if prompt_yes_no "🪟 Install i3 (tiling window manager)?"; then
      INSTALL_I3=true
      # Ask about related tools if installing i3
      if ! command -v polybar &>/dev/null; then
        if prompt_yes_no "   Install Polybar (status bar for i3)?"; then
          INSTALL_POLYBAR=true
        fi
      fi
      if ! command -v rofi &>/dev/null; then
        if prompt_yes_no "   Install Rofi (application launcher)?"; then
          INSTALL_ROFI=true
        fi
      fi
      if ! command -v picom &>/dev/null; then
        if prompt_yes_no "   Install Picom (compositor for transparency/effects)?"; then
          INSTALL_PICOM=true
        fi
      fi
    fi
  else
    echo "✅ i3 already installed"
    # Check related tools separately if i3 exists
    if ! command -v polybar &>/dev/null; then
      if prompt_yes_no "📊 Install Polybar (status bar)?"; then
        INSTALL_POLYBAR=true
      fi
    else
      echo "✅ Polybar already installed"
    fi

    if ! command -v rofi &>/dev/null; then
      if prompt_yes_no "🔍 Install Rofi (application launcher)?"; then
        INSTALL_ROFI=true
      fi
    else
      echo "✅ Rofi already installed"
    fi

    if ! command -v picom &>/dev/null; then
      if prompt_yes_no "✨ Install Picom (compositor)?"; then
        INSTALL_PICOM=true
      fi
    else
      echo "✅ Picom already installed"
    fi
  fi

  # Check WasIstLos (community WhatsApp client, formerly whatsapp-for-linux)
  if ! command -v wasistlos &>/dev/null && ! dpkg -l | grep -q "^ii  wasistlos"; then
    if prompt_yes_no "💬 Install WasIstLos (community WhatsApp client)?"; then
      INSTALL_WHATSAPP=true
    fi
  else
    echo "✅ WasIstLos (WhatsApp) already installed"
  fi

  # Check rclone (Google Drive alternative)
  if ! command -v rclone &>/dev/null; then
    if prompt_yes_no "☁️  Install rclone (cloud storage sync tool - supports Google Drive)?"; then
      INSTALL_RCLONE=true
    fi
  else
    echo "✅ rclone already installed"
  fi

  # Check Tailscale
  if ! command -v tailscale &>/dev/null; then
    if prompt_yes_no "🔐 Install Tailscale (mesh VPN)?"; then
      INSTALL_TAILSCALE=true
    fi
  else
    echo "✅ Tailscale already installed"
  fi

  # Check Immich stack (Docker Compose repo, see services/README.md)
  if [[ ! -d "$HOME/src/immich-app" ]]; then
    if prompt_yes_no "🖼️  Clone the Immich stack (self-hosted photos)?"; then
      INSTALL_IMMICH=true
    fi
  else
    echo "✅ Immich stack already cloned"
  fi

  # Check Jellyfin stack (Docker Compose repo, see services/README.md)
  if [[ ! -d "$HOME/src/jellyfin-app" ]]; then
    if prompt_yes_no "🎬 Clone the Jellyfin stack (media server)?"; then
      INSTALL_JELLYFIN=true
    fi
  else
    echo "✅ Jellyfin stack already cloned"
  fi

  # Check CopyQ (clipboard manager - Maccy alternative)
  if ! command -v copyq &>/dev/null; then
    if prompt_yes_no "📋 Install CopyQ (clipboard manager)?"; then
      INSTALL_COPYQ=true
    fi
  else
    echo "✅ CopyQ already installed"
  fi

  # Check Remmina (Remote Desktop - Windows App alternative)
  if ! command -v remmina &>/dev/null; then
    if prompt_yes_no "🪟 Install Remmina (Remote Desktop client)?"; then
      INSTALL_REMMINA=true
    fi
  else
    echo "✅ Remmina already installed"
  fi

  # Check Wine
  if ! command -v wine &>/dev/null; then
    if prompt_yes_no "🍷 Install Wine (Windows compatibility layer)?"; then
      INSTALL_WINE=true
    fi
  else
    echo "✅ Wine already installed"
  fi

  # Check Ghostty (community Debian apt repo)
  if ! command -v ghostty &>/dev/null; then
    if prompt_yes_no "👻 Install Ghostty (terminal emulator)?"; then
      INSTALL_GHOSTTY=true
    fi
  else
    echo "✅ Ghostty already installed"
  fi

  # Check MySQL
  if ! command -v mysql &>/dev/null; then
    if prompt_yes_no "🗄️  Install MySQL (Server, Workbench, Shell)?"; then
      INSTALL_MYSQL=true
    fi
  else
    echo "✅ MySQL already installed"
  fi

  # Check Docker
  if ! command -v docker &>/dev/null; then
    if prompt_yes_no "🐳 Install Docker?"; then
      INSTALL_DOCKER=true
    fi
  else
    echo "✅ Docker already installed"
  fi
fi

# Link dotfiles
if prompt_yes_no "Link dotfiles from this repo to home directory?"; then
  LINK_DOTFILES=true
fi

# Locate the existing Obsidian vault (if not passed as argument)
if [[ -z "$OBSIDIAN_VAULT_SOURCE" ]]; then
  if [[ -L "$HOME/src/obsidian" ]]; then
    current_target=$(readlink "$HOME/src/obsidian")
    echo "✅ Obsidian vault: ~/src/obsidian -> $current_target (existing vault)"
    if prompt_yes_no "📓 Point ~/src/obsidian at a different existing vault?"; then
      read -p "   Path to existing Obsidian vault [$current_target]: " OBSIDIAN_VAULT_SOURCE
      OBSIDIAN_VAULT_SOURCE="${OBSIDIAN_VAULT_SOURCE:-$current_target}"
    else
      OBSIDIAN_VAULT_SOURCE="$current_target"
    fi
  elif prompt_yes_no "📓 Link an existing Obsidian vault (for Claude/Codex config)?"; then
    echo "   The vault must already exist -- setup links it, it does not create it."
    read -p "   Path to existing Obsidian vault (linked to ~/src/obsidian): " OBSIDIAN_VAULT_SOURCE
  fi
fi

echo ""
echo "🚦 Starting installation based on your choices..."
echo ""

# Configure sudo access for current user
if [[ "$CONFIGURE_SUDO" == true ]]; then
  echo "🔐 Configuring sudo access for user '$CURRENT_USER'..."

  # Add user to sudo group
  sudo usermod -aG sudo "$CURRENT_USER"

  # Create sudoers file for the user
  echo "$CURRENT_USER ALL=(ALL:ALL) ALL" | sudo tee /etc/sudoers.d/"$CURRENT_USER" >/dev/null

  # Set sudo timestamp timeout
  echo "Defaults        timestamp_timeout=30" | sudo tee /etc/sudoers.d/timestamp_timeout >/dev/null
  sudo chmod 0440 /etc/sudoers.d/timestamp_timeout

  # Set proper permissions
  sudo chmod 0440 /etc/sudoers.d/"$CURRENT_USER"

  # Verify sudoers configuration
  if sudo visudo -c &>/dev/null; then
    echo "✅ Sudo access configured for user '$CURRENT_USER'"
    echo "ℹ️  Note: You may need to log out and log back in for group membership to take full effect"
  else
    echo "❌ Error: sudoers configuration failed"
    sudo rm -f /etc/sudoers.d/"$CURRENT_USER"
    exit 1
  fi
fi

# Enable contrib + non-free + non-free-firmware components if NVIDIA driver was requested.
# nvidia-driver lives in non-free; firmware-misc-nonfree lives in non-free-firmware
# (split out in Debian 12+). Idempotent: only adds a component when missing.
if [[ "$INSTALL_NVIDIA_DRIVER" == true ]]; then
  echo "🔧 Enabling contrib + non-free + non-free-firmware components in /etc/apt/sources.list..."
  for component in contrib non-free non-free-firmware; do
    # Match each active deb/deb-src line for trixie suites that lacks the component as a standalone word
    sudo awk -v c="$component" '
      /^[[:space:]]*#/ { print; next }
      /^[[:space:]]*deb(-src)?[[:space:]]+[^[:space:]]+[[:space:]]+(trixie|trixie-security|trixie-updates)([[:space:]]|$)/ {
        # Word-boundary match: surround line with spaces and look for " c "
        if (index(" " $0 " ", " " c " ") == 0) { sub(/[[:space:]]*$/, " " c, $0) }
      }
      { print }
    ' /etc/apt/sources.list | sudo tee /etc/apt/sources.list.tmp >/dev/null && sudo mv /etc/apt/sources.list.tmp /etc/apt/sources.list
  done
fi

# Update package list
echo "📦 Updating package list..."
wait_for_apt
sudo apt update

# Install NVIDIA proprietary driver (provides nvidia-smi). Reboot required.
# nvidia-kernel-dkms (pulled by nvidia-driver) auto-generates a MOK keypair at
# /var/lib/dkms/mok.{key,pub} on first install and signs the built modules with
# it. Under Secure Boot the public half must be enrolled with the firmware via
# mokutil before the kernel will load the modules — without this step,
# nvidia-smi will never work post-reboot.
if [[ "$INSTALL_NVIDIA_DRIVER" == true ]]; then
  echo "🎮 Installing nvidia-driver..."
  wait_for_apt
  sudo apt install -y nvidia-driver firmware-misc-nonfree linux-headers-amd64 mokutil
  echo "✅ nvidia-driver installed"

  if mokutil --sb-state 2>/dev/null | grep -qi 'enabled'; then
    echo "🔐 Secure Boot is enabled — enrolling DKMS module signing key..."
    if [[ -f /var/lib/dkms/mok.pub ]]; then
      echo "   You will be prompted to set a one-time password (8+ chars, entered twice)."
      echo "   Remember it — you will need it on next boot in the blue MOK Manager screen."
      sudo mokutil --import /var/lib/dkms/mok.pub
      echo "✅ MOK import queued. On reboot: blue MOK Manager screen → Enroll MOK → View key → Continue → Yes → enter password → Reboot."
    else
      echo "⚠️  /var/lib/dkms/mok.pub not found — DKMS may not have built modules yet."
      echo "    After the next reboot, run: sudo mokutil --import /var/lib/dkms/mok.pub && sudo reboot"
    fi
  else
    echo "ℹ️  Secure Boot is disabled — no MOK enrollment needed."
  fi
  echo "✅ Reboot required for kernel module to load."
fi

# Install build-essential
if [[ "$INSTALL_BUILD_ESSENTIAL" == true ]]; then
  echo "🔧 Installing build-essential..."
  wait_for_apt
  sudo apt install -y build-essential
  echo "✅ build-essential installed"
fi

# Install curl
if [[ "$INSTALL_CURL" == true ]]; then
  echo "📡 Installing curl..."
  wait_for_apt
  sudo apt install -y curl
  echo "✅ curl installed"
fi

# Install rsync
if [[ "$INSTALL_RSYNC" == true ]]; then
  echo "🔄 Installing rsync..."
  wait_for_apt
  sudo apt install -y rsync
  echo "✅ rsync installed"
fi

# Install git
if [[ "$INSTALL_GIT" == true ]]; then
  echo "📚 Installing Git..."
  wait_for_apt
  sudo apt install -y git
  echo "✅ Git installed"
fi

if [[ "$CONFIGURE_GLOBAL_GIT_EXCLUDES" == true ]]; then
  configure_git_global_excludes
fi

if [[ "$CONFIGURE_GLOBAL_GIT_HOOKS" == true ]]; then
  configure_git_global_hooks
fi

# Install git-filter-repo
if [[ "$INSTALL_GIT_FILTER_REPO" == true ]]; then
  echo "🧹 Installing git-filter-repo..."
  wait_for_apt
  sudo apt install -y git-filter-repo
  echo "✅ git-filter-repo installed"
fi

# Install git-lfs
if [[ "$INSTALL_GIT_LFS" == true ]]; then
  echo "📦 Installing git-lfs..."
  wait_for_apt
  sudo apt install -y git-lfs
  git lfs install
  echo "✅ git-lfs installed"
fi

# Install gh (GitHub CLI)
if [[ "$INSTALL_GH" == true ]]; then
  echo "Installing gh (GitHub CLI)..."
  sudo mkdir -p -m 755 /etc/apt/keyrings
  wget -qO- https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
  sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y gh
  echo "✅ gh installed"
fi

# Install tmux
if [[ "$INSTALL_TMUX" == true ]]; then
  echo "💻 Installing tmux..."
  wait_for_apt
  sudo apt install -y tmux
  echo "✅ tmux installed"
fi

# Install Neovim (Debian's apt package lags LazyVim's minimum version; install latest release binary)
if [[ "$INSTALL_NVIM" == true ]]; then
  echo "📝 Installing Neovim..."
  ARCH=$(uname -m)
  case "$ARCH" in
    x86_64) NVIM_ARCH="x86_64" ;;
    aarch64) NVIM_ARCH="arm64" ;;
    *) NVIM_ARCH="$ARCH" ;;
  esac
  curl -fsSLo /tmp/nvim-linux.tar.gz "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${NVIM_ARCH}.tar.gz"
  sudo rm -rf "/opt/nvim-linux-${NVIM_ARCH}"
  sudo tar xzf /tmp/nvim-linux.tar.gz -C /opt
  sudo ln -sf "/opt/nvim-linux-${NVIM_ARCH}/bin/nvim" /usr/local/bin/nvim
  rm -f /tmp/nvim-linux.tar.gz
  echo "✅ Neovim installed"
fi

# Install OpenSSH Server
if [[ "$INSTALL_OPENSSH_SERVER" == true ]]; then
  echo "🔐 Installing OpenSSH Server..."
  wait_for_apt
  sudo apt install -y openssh-server
  sudo systemctl enable ssh
  sudo systemctl start ssh
  echo "✅ OpenSSH Server installed and started"
fi

# Install uv
if [[ "$INSTALL_UV" == true ]]; then
  echo "🐍 Installing uv..."
  curl -LsSf https://astral.sh/uv/install.sh | sh
  # Add uv to PATH in .bashrc and .zshrc if they exist
  export PATH="$HOME/.cargo/bin:$PATH"
  if [ -f "$HOME/.bashrc" ]; then
    echo 'export PATH="$HOME/.cargo/bin:$PATH"' >>~/.bashrc
  fi
  if [ -f "$HOME/.zshrc" ]; then
    echo 'export PATH="$HOME/.cargo/bin:$PATH"' >>~/.zshrc
  fi
  echo "✅ uv installed"
fi

# Install euporie (bundles an ipykernel plus pandas and matplotlib for standalone use)
if [[ "$INSTALL_EUPORIE" == true ]]; then
  echo "📓 Installing euporie..."
  # Fresh uv installs land in ~/.local/bin; pick that up before calling uv
  [ -f "$HOME/.local/bin/env" ] && . "$HOME/.local/bin/env"
  uv tool install euporie --with ipykernel --with matplotlib --with pandas
  echo "✅ euporie installed"
fi

# Install pyenv dependencies and pyenv
if [[ "$INSTALL_PYENV" == true ]]; then
  echo "🐍 Installing pyenv dependencies..."
  wait_for_apt
  sudo apt install -y make build-essential libssl-dev zlib1g-dev \
    libbz2-dev libreadline-dev libsqlite3-dev wget curl llvm \
    libncursesw5-dev xz-utils tk-dev libxml2-dev libxmlsec1-dev \
    libffi-dev liblzma-dev

  echo "🐍 Installing pyenv..."
  curl https://pyenv.run | bash

  # Add pyenv to shell config files
  PYENV_CONFIG='
# pyenv configuration
export PYENV_ROOT="$HOME/.pyenv"
[[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"
eval "$(pyenv init -)"'

  if [ -f "$HOME/.bashrc" ]; then
    if ! grep -q 'pyenv init' ~/.bashrc 2>/dev/null; then
      echo "$PYENV_CONFIG" >>~/.bashrc
    fi
  fi

  if [ -f "$HOME/.zshrc" ]; then
    if ! grep -q 'pyenv init' ~/.zshrc 2>/dev/null; then
      echo "$PYENV_CONFIG" >>~/.zshrc
    fi
  fi

  # Load pyenv for this session
  export PYENV_ROOT="$HOME/.pyenv"
  export PATH="$PYENV_ROOT/bin:$PATH"
  eval "$(pyenv init -)"

  echo "✅ pyenv installed"
fi

# Install Python via pyenv
if [[ "$INSTALL_PYTHON" == true ]]; then
  # Ensure pyenv is loaded
  export PYENV_ROOT="$HOME/.pyenv"
  export PATH="$PYENV_ROOT/bin:$PATH"
  eval "$(pyenv init -)"

  echo "🐍 Installing Python $PYTHON_VERSION via pyenv..."
  pyenv install "$PYTHON_VERSION"
  pyenv global "$PYTHON_VERSION"

  echo "✅ Python installed: $(python --version)"
  echo "✅ pip installed: $(pip --version)"
fi

# Install NVM
if [[ "$INSTALL_NVM" == true ]]; then
  echo "📦 Installing NVM..."
  curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.4/install.sh | bash
  echo "✅ NVM installed"

  # Load NVM for this session
  export NVM_DIR="$HOME/.nvm"
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
  [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
fi

# Install Node.js via NVM
if [[ "$INSTALL_NODE" == true ]]; then
  # Ensure NVM is loaded
  export NVM_DIR="$HOME/.nvm"
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"

  echo "📦 Installing Node.js LTS via NVM..."
  nvm install --lts
  nvm use --lts
  nvm alias default node
  echo "✅ Node.js installed: $(node --version)"
  echo "✅ npm installed: $(npm --version)"
fi

# Install zvec-grep
if [[ "$INSTALL_ZVEC_GREP" == true ]]; then
  if ! command -v npm &>/dev/null || ! command -v node &>/dev/null ||
    ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)'; then
    echo "zvec-grep requires Node.js 22 or newer and npm. Install Node.js LTS and rerun setup."
    exit 1
  fi

  echo "Installing zvec-grep..."
  npm install -g @zvec/zvec-grep
  echo "zvec-grep installed"
fi

# Install Claude Code CLI
if [[ "$INSTALL_CLAUDE_CODE" == true ]]; then
  echo "🤖 Installing Claude Code CLI..."

  if ! command -v curl &>/dev/null; then
    echo "❌ curl is required for this installer but was not found"
    exit 1
  fi

  if curl -fsSL https://claude.ai/install.sh | bash; then
    echo "✅ Claude Code CLI installed"
  else
    echo "❌ Claude Code CLI installation failed"
    exit 1
  fi
fi

# Install Google Antigravity CLI (agy)
if [[ "$INSTALL_ANTIGRAVITY_CLI" == true ]]; then
  echo "Installing Google Antigravity CLI (agy)..."

  if ! command -v curl &>/dev/null; then
    echo "curl is required for this installer but was not found"
    exit 1
  fi

  if curl -fsSL https://antigravity.google/cli/install.sh | bash; then
    export PATH="$HOME/.local/bin:$PATH"
    echo "Antigravity CLI (agy) installed"
  else
    echo "Antigravity CLI installation failed"
    exit 1
  fi
fi

# Install OpenAI Codex CLI
if [[ "$INSTALL_CODEX" == true ]]; then
  echo "🤖 Installing OpenAI Codex CLI..."
  ARCH=$(uname -m)
  CODEX_URL="https://github.com/openai/codex/releases/latest/download/codex-${ARCH}-unknown-linux-musl.tar.gz"
  curl -fsSL "$CODEX_URL" | tar xz -C /usr/local/bin 2>/dev/null ||
    curl -fsSL "$CODEX_URL" | sudo tar xz -C /usr/local/bin
  echo "✅ OpenAI Codex CLI installed"
fi

# Install Bitwarden CLI
if [[ "$INSTALL_BITWARDEN" == true ]]; then
  echo "🔐 Installing Bitwarden CLI..."
  if command -v snap &>/dev/null; then
    sudo snap install bw
  elif command -v npm &>/dev/null; then
    npm install -g @bitwarden/cli
  else
    echo "❌ Bitwarden CLI requires snap or npm. Install one and retry."
  fi
  echo "✅ Bitwarden CLI installed"
fi

# Install GUI applications
# Brave Browser
if [[ "$INSTALL_BRAVE" == true ]]; then
  echo "🦁 Installing Brave Browser..."
  sudo curl -fsSLo /usr/share/keyrings/brave-browser-archive-keyring.gpg https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/brave-browser-archive-keyring.gpg] https://brave-browser-apt-release.s3.brave.com/ stable main" | sudo tee /etc/apt/sources.list.d/brave-browser-release.list
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y brave-browser
  echo "✅ Brave Browser installed"
fi

# Google Chrome
if [[ "$INSTALL_GOOGLE_CHROME" == true ]]; then
  echo "🌐 Installing Google Chrome..."
  sudo wget -q -O /etc/apt/keyrings/linux_signing_key.pub https://dl-ssl.google.com/linux/linux_signing_key.pub
  sudo tee /etc/apt/sources.list.d/google-chrome.sources >/dev/null <<'EOF'
Types: deb
URIs: http://dl.google.com/linux/chrome/deb/
Suites: stable
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/linux_signing_key.pub
EOF
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y google-chrome-stable
  echo "✅ Google Chrome installed"
fi

# Visual Studio Code
if [[ "$INSTALL_VSCODE" == true ]]; then
  echo "💻 Installing Visual Studio Code..."
  wget -qO- https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor >/tmp/packages.microsoft.gpg
  sudo install -D -o root -g root -m 644 /tmp/packages.microsoft.gpg /etc/apt/keyrings/packages.microsoft.gpg
  sudo sh -c 'echo "deb [arch=amd64,arm64,armhf signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main" > /etc/apt/sources.list.d/vscode.list'
  rm /tmp/packages.microsoft.gpg
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y code
  echo "✅ Visual Studio Code installed"
fi

# Transmission
if [[ "$INSTALL_TRANSMISSION" == true ]]; then
  echo "📥 Installing Transmission..."
  wait_for_apt
  sudo apt install -y transmission-gtk
  echo "✅ Transmission installed"
fi

# Obsidian (official .deb from GitHub releases)
if [[ "$INSTALL_OBSIDIAN" == true ]]; then
  echo "📝 Installing Obsidian..."
  obsidian_deb_url=$(curl -fsSL https://api.github.com/repos/obsidianmd/obsidian-releases/releases/latest |
    grep -oE 'https://[^"]*amd64\.deb' | head -n1)
  if [[ -z "$obsidian_deb_url" ]]; then
    echo "⚠️  Could not find Obsidian .deb URL — skipping"
  else
    tmp_deb=$(mktemp --suffix=.deb)
    curl -fsSL -o "$tmp_deb" "$obsidian_deb_url"
    wait_for_apt
    sudo apt install -y "$tmp_deb"
    rm -f "$tmp_deb"
    echo "✅ Obsidian installed"
  fi
fi

# Spotify
if [[ "$INSTALL_SPOTIFY" == true ]]; then
  echo "🎵 Installing Spotify..."
  curl -sS https://download.spotify.com/debian/pubkey_7A3A762FAFD4A51F.gpg | sudo gpg --dearmor --yes -o /etc/apt/trusted.gpg.d/spotify.gpg
  echo "deb http://repository.spotify.com stable non-free" | sudo tee /etc/apt/sources.list.d/spotify.list
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y spotify-client
  echo "✅ Spotify installed"
fi

# Android Platform Tools (ADB)
if [[ "$INSTALL_ADB" == true ]]; then
  echo "📱 Installing Android Platform Tools (ADB)..."
  wait_for_apt
  sudo apt install -y android-tools-adb android-tools-fastboot
  echo "✅ Android Platform Tools (ADB) installed"
fi

# scrcpy
if [[ "$INSTALL_SCRCPY" == true ]]; then
  echo "📱 Installing scrcpy..."
  wait_for_apt
  sudo apt install -y scrcpy
  echo "✅ scrcpy installed"
fi

# Flameshot
if [[ "$INSTALL_FLAMESHOT" == true ]]; then
  echo "📸 Installing Flameshot..."
  wait_for_apt
  sudo apt install -y flameshot
  echo "✅ Flameshot installed"
fi

# i3 window manager and related tools
if [[ "$INSTALL_I3" == true ]]; then
  echo "🪟 Installing i3 window manager..."
  wait_for_apt
  sudo apt install -y i3
  echo "✅ i3 installed"
fi

# Polybar (install after i3 if needed)
if [[ "$INSTALL_POLYBAR" == true ]]; then
  echo "📊 Installing Polybar..."
  wait_for_apt
  sudo apt install -y polybar
  echo "✅ Polybar installed"
fi

# Rofi
if [[ "$INSTALL_ROFI" == true ]]; then
  echo "🔍 Installing Rofi..."
  wait_for_apt
  sudo apt install -y rofi
  echo "✅ Rofi installed"
fi

# Picom
if [[ "$INSTALL_PICOM" == true ]]; then
  echo "✨ Installing Picom..."
  wait_for_apt
  sudo apt install -y picom
  echo "✅ Picom installed"
fi

# WasIstLos (community WhatsApp client, .deb from GitHub releases)
if [[ "$INSTALL_WHATSAPP" == true ]]; then
  echo "💬 Installing WasIstLos (WhatsApp)..."
  wasistlos_deb_url=$(curl -fsSL https://api.github.com/repos/xeco23/WasIstLos/releases/latest |
    grep -oE 'https://[^"]*_amd64\.deb' | head -n1)
  if [[ -z "$wasistlos_deb_url" ]]; then
    echo "⚠️  Could not find WasIstLos .deb URL — skipping"
  else
    tmp_deb=$(mktemp --suffix=.deb)
    curl -fsSL -o "$tmp_deb" "$wasistlos_deb_url"
    wait_for_apt
    sudo apt install -y "$tmp_deb"
    rm -f "$tmp_deb"
    echo "✅ WasIstLos installed"
  fi
fi

# rclone
if [[ "$INSTALL_RCLONE" == true ]]; then
  echo "☁️  Installing rclone..."
  wait_for_apt
  sudo apt install -y rclone
  echo "✅ rclone installed"
  echo "ℹ️  Run 'rclone config' to set up cloud storage providers"
fi

# Tailscale (mesh VPN)
if [[ "$INSTALL_TAILSCALE" == true ]]; then
  echo "🔐 Installing Tailscale..."
  wait_for_apt
  sudo apt install -y ca-certificates curl
  # Tailscale publishes separate debian/ and ubuntu/ repo paths, so derive the
  # distro ID as well as the codename rather than hardcoding either.
  tailscale_id="$(. /etc/os-release && echo "$ID")"
  tailscale_codename="$(. /etc/os-release && echo "$VERSION_CODENAME")"
  tailscale_repo="https://pkgs.tailscale.com/stable/${tailscale_id}/${tailscale_codename}"
  # Guarded: set -e is on, and an unsupported ID/codename 404s here.
  if sudo curl -fsSL "${tailscale_repo}.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg &&
    sudo curl -fsSL "${tailscale_repo}.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list; then
    wait_for_apt
    sudo apt update
    wait_for_apt
    sudo apt install -y tailscale
    sudo systemctl enable --now tailscaled
    echo "✅ Tailscale installed"
    echo "ℹ️  Run 'sudo tailscale up' to authenticate and join the tailnet"
  else
    echo "⚠️  No Tailscale apt repo for ${tailscale_id} ${tailscale_codename} -- see https://tailscale.com/download/linux"
  fi
fi

# Immich stack (Docker Compose repo)
if [[ "$INSTALL_IMMICH" == true ]]; then
  echo "🖼️  Cloning the Immich stack..."
  mkdir -p "$HOME/src"
  # Guarded: set -e is on, and the clone needs an SSH key already on the machine.
  if git clone git@github.com:ishangodawatta/immich-app.git "$HOME/src/immich-app"; then
    echo "✅ Immich stack cloned to ~/src/immich-app"
    echo "ℹ️  Create .env (UPLOAD_LOCATION, DB_DATA_LOCATION) before first start"
  else
    echo "⚠️  Immich clone failed -- check SSH access to GitHub, then re-run"
  fi
fi

# Jellyfin stack (Docker Compose repo)
if [[ "$INSTALL_JELLYFIN" == true ]]; then
  echo "🎬 Cloning the Jellyfin stack..."
  mkdir -p "$HOME/src"
  if git clone git@github.com:ishangodawatta/jellyfin-app.git "$HOME/src/jellyfin-app"; then
    echo "✅ Jellyfin stack cloned to ~/src/jellyfin-app"
    echo "ℹ️  Media bind-mounts expect the Lexar at /mnt/lexar_ssd"
  else
    echo "⚠️  Jellyfin clone failed -- check SSH access to GitHub, then re-run"
  fi
fi

# Both stacks are started by ./launch_debian_services.sh

# CopyQ (clipboard manager)
if [[ "$INSTALL_COPYQ" == true ]]; then
  echo "📋 Installing CopyQ..."
  wait_for_apt
  sudo apt install -y copyq
  echo "✅ CopyQ installed"
fi

# Remmina (Remote Desktop)
if [[ "$INSTALL_REMMINA" == true ]]; then
  echo "🪟 Installing Remmina..."
  wait_for_apt
  sudo apt install -y remmina remmina-plugin-rdp remmina-plugin-vnc
  echo "✅ Remmina installed"
fi

# Wine (Windows compatibility layer)
if [[ "$INSTALL_WINE" == true ]]; then
  echo "🍷 Installing Wine..."

  # Enable 32-bit architecture
  wait_for_apt
  sudo dpkg --add-architecture i386

  # Create keyrings directory
  sudo mkdir -pm755 /etc/apt/keyrings

  # Add Wine repository key
  wget -O - https://dl.winehq.org/wine-builds/winehq.key | sudo gpg --dearmor -o /etc/apt/keyrings/winehq-archive.key -

  # Add Wine repository
  sudo wget -NP /etc/apt/sources.list.d/ https://dl.winehq.org/wine-builds/debian/dists/trixie/winehq-trixie.sources

  # Update and install Wine
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y --install-recommends winehq-stable

  echo "✅ Wine installed"
fi

# Ghostty (community Debian apt repo, debian.griffo.io)
if [[ "$INSTALL_GHOSTTY" == true ]]; then
  echo "👻 Installing Ghostty..."
  curl -fsSL https://debian.griffo.io/EA0F721D231FDD3A0A17B9AC7808B4DD62C41256.asc |
    sudo gpg --dearmor --yes -o /etc/apt/trusted.gpg.d/debian.griffo.io.gpg
  echo "deb https://debian.griffo.io/apt $(lsb_release -sc) main" |
    sudo tee /etc/apt/sources.list.d/debian.griffo.io.list >/dev/null
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y ghostty
  echo "✅ Ghostty installed"
fi

# llama.cpp (build from source)
if [[ "$INSTALL_LLAMACPP" == true ]]; then
  echo "🦙 Installing llama.cpp..."
  wait_for_apt
  sudo apt install -y cmake
  git clone https://github.com/ggerganov/llama.cpp /tmp/llama.cpp
  cmake -B /tmp/llama.cpp/build -S /tmp/llama.cpp
  cmake --build /tmp/llama.cpp/build --config Release
  sudo cmake --install /tmp/llama.cpp/build
  rm -rf /tmp/llama.cpp
  echo "✅ llama.cpp installed"
fi

# MySQL
if [[ "$INSTALL_MYSQL" == true ]]; then
  echo "🗄️  Installing MySQL..."
  wait_for_apt
  sudo apt install -y mysql-server
  wait_for_apt
  sudo apt install -y mysql-workbench || echo "⚠️  MySQL Workbench not available via apt. Download from https://dev.mysql.com/downloads/workbench/"
  wait_for_apt
  sudo apt install -y mysql-shell || echo "⚠️  MySQL Shell not available via apt. Download from https://dev.mysql.com/downloads/shell/"
  echo "✅ MySQL installed"
  echo "📝 NOTE: Set MySQL root password with: sudo mysql -e \"ALTER USER 'root'@'localhost' IDENTIFIED BY 'your_password';\""
fi

# Docker
if [[ "$INSTALL_DOCKER" == true ]]; then
  echo "🐳 Installing Docker..."
  wait_for_apt
  sudo apt install -y ca-certificates curl
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" |
    sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
  wait_for_apt
  sudo apt update
  wait_for_apt
  sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  sudo systemctl enable --now docker
  sudo usermod -aG docker "$USER"
  echo "✅ Docker installed"
  echo "📝 NOTE: Log out and back in (or run 'newgrp docker') for group membership to take effect"
fi

# fzf
if [[ "$INSTALL_FZF" == true ]]; then
  echo "Installing fzf..."
  wait_for_apt
  sudo apt install -y fzf

  # Add fzf shell integration (Debian ships example files at /usr/share/doc/fzf/examples)
  if [ -f "$HOME/.bashrc" ] && ! grep -q 'fzf/examples/key-bindings.bash\|fzf --bash' ~/.bashrc 2>/dev/null; then
    echo '' >>~/.bashrc
    echo '# fzf keybindings and completion (Ctrl+R = history, Ctrl+T = files)' >>~/.bashrc
    echo '[ -f /usr/share/doc/fzf/examples/key-bindings.bash ] && source /usr/share/doc/fzf/examples/key-bindings.bash' >>~/.bashrc
    echo '[ -f /usr/share/doc/fzf/examples/completion.bash ] && source /usr/share/doc/fzf/examples/completion.bash' >>~/.bashrc
  fi
  if [ -f "$HOME/.zshrc" ] && ! grep -q 'fzf/examples/key-bindings.zsh\|fzf --zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# fzf keybindings and completion (Ctrl+R = history, Ctrl+T = files)' >>~/.zshrc
    echo '[ -f /usr/share/doc/fzf/examples/key-bindings.zsh ] && source /usr/share/doc/fzf/examples/key-bindings.zsh' >>~/.zshrc
    echo '[ -f /usr/share/doc/fzf/examples/completion.zsh ] && source /usr/share/doc/fzf/examples/completion.zsh' >>~/.zshrc
  fi

  echo "fzf installed"
fi

# zoxide
if [[ "$INSTALL_ZOXIDE" == true ]]; then
  echo "Installing zoxide..."
  wait_for_apt
  sudo apt install -y zoxide

  if [ -f "$HOME/.bashrc" ] && ! grep -q 'zoxide init bash' ~/.bashrc 2>/dev/null; then
    echo '' >>~/.bashrc
    echo '# zoxide (use z instead of cd, zi for interactive)' >>~/.bashrc
    echo 'eval "$(zoxide init bash)"' >>~/.bashrc
  fi
  if [ -f "$HOME/.zshrc" ] && ! grep -q 'zoxide init zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# zoxide (use z instead of cd, zi for interactive)' >>~/.zshrc
    echo 'eval "$(zoxide init zsh)"' >>~/.zshrc
  fi

  echo "zoxide installed"
fi

# ripgrep
if [[ "$INSTALL_RIPGREP" == true ]]; then
  echo "Installing ripgrep..."
  wait_for_apt
  sudo apt install -y ripgrep
  echo "ripgrep installed"
fi

# fd (Debian package is fd-find, binary is fdfind to avoid name conflict)
if [[ "$INSTALL_FD" == true ]]; then
  echo "Installing fd..."
  wait_for_apt
  sudo apt install -y fd-find
  # Symlink fdfind -> fd in /usr/local/bin so the standard `fd` command works
  if [ ! -e /usr/local/bin/fd ] && command -v fdfind &>/dev/null; then
    sudo ln -s "$(command -v fdfind)" /usr/local/bin/fd
  fi
  echo "fd installed (symlinked fdfind -> /usr/local/bin/fd)"
fi

# bat (Debian package is bat, binary is batcat to avoid name conflict)
if [[ "$INSTALL_BAT" == true ]]; then
  echo "Installing bat..."
  wait_for_apt
  sudo apt install -y bat
  # Symlink batcat -> bat in /usr/local/bin so the standard `bat` command works
  if [ ! -e /usr/local/bin/bat ] && command -v batcat &>/dev/null; then
    sudo ln -s "$(command -v batcat)" /usr/local/bin/bat
  fi
  echo "bat installed (symlinked batcat -> /usr/local/bin/bat)"
fi

# eza
if [[ "$INSTALL_EZA" == true ]]; then
  echo "Installing eza..."
  wait_for_apt
  sudo apt install -y eza
  echo "eza installed"
fi

# btop
if [[ "$INSTALL_BTOP" == true ]]; then
  echo "Installing btop..."
  wait_for_apt
  sudo apt install -y btop
  echo "btop installed"
fi

# htop
if [[ "$INSTALL_HTOP" == true ]]; then
  echo "Installing htop..."
  wait_for_apt
  sudo apt install -y htop
  echo "htop installed"
fi

# delta (git-delta)
if [[ "$INSTALL_DELTA" == true ]]; then
  echo "Installing delta..."
  wait_for_apt
  sudo apt install -y git-delta

  # Configure git to use delta as pager (matches setup-macos.sh)
  git config --global core.pager delta
  git config --global interactive.diffFilter "delta --color-only"
  git config --global delta.navigate true
  git config --global delta.side-by-side true
  git config --global delta.line-numbers true
  git config --global merge.conflictstyle diff3
  git config --global diff.colorMoved default

  echo "delta installed and configured as git pager"
fi

# glab (GitLab CLI; install via official .deb)
if [[ "$INSTALL_GLAB" == true ]]; then
  echo "Installing glab..."
  ARCH=$(dpkg --print-architecture)
  GLAB_VERSION=$(curl -s "https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/releases" | grep -Po '"tag_name":"v\K[^"]*' | head -n1)
  curl -fsSLo /tmp/glab.deb "https://gitlab.com/gitlab-org/cli/-/releases/v${GLAB_VERSION}/downloads/glab_${GLAB_VERSION}_linux_${ARCH}.deb"
  wait_for_apt
  sudo apt install -y /tmp/glab.deb
  rm -f /tmp/glab.deb
  echo "glab installed"
fi

# starship
if [[ "$INSTALL_STARSHIP" == true ]]; then
  echo "Installing starship..."
  curl -sS https://starship.rs/install.sh | sh -s -- -y

  # Add starship init to .bashrc and .zshrc if they exist
  if [ -f "$HOME/.bashrc" ] && ! grep -q 'starship init bash' ~/.bashrc 2>/dev/null; then
    echo '' >>~/.bashrc
    echo '# Starship prompt (remove this line to revert to default bash prompt)' >>~/.bashrc
    echo 'eval "$(starship init bash)"' >>~/.bashrc
  fi
  if [ -f "$HOME/.zshrc" ] && ! grep -q 'starship init zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# Starship prompt (remove this line to revert to default zsh prompt)' >>~/.zshrc
    echo 'eval "$(starship init zsh)"' >>~/.zshrc
  fi

  echo "starship installed"
fi

# Link dotfiles
if [[ "$LINK_DOTFILES" == true ]]; then
  echo "Linking dotfiles..."
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

  # Helper: symlink a file (backs up existing non-symlink files)

  # Helper: symlink a directory (backs up existing non-symlink dirs)

  # Remove the legacy Codex skill link only when an earlier setup run created it.
  remove_legacy_codex_skills_link() {
    local legacy="$HOME/.codex/skills"
    local expected="$HOME/src/obsidian/projects/agents/skills"
    if [[ -L "$legacy" && "$(readlink "$legacy")" == "$expected" ]]; then
      rm "$legacy"
      echo "  remove legacy $legacy"
    fi
  }

  # Shared symlink wiring (see setup-symlinks.sh)
  source "$SCRIPT_DIR/setup-symlinks.sh"

  SHELL_FILES=(.bashrc .zprofile .zshrc .tmux.conf)
  link_shell_files

  CONFIG_DIRS=(ghostty nvim btop htop)
  link_config_dirs

  # Symlink the real vault ($OBSIDIAN_VAULT_SOURCE) to ~/src/obsidian, the stable
  # path every tool below points at.
  if [[ -z "$OBSIDIAN_VAULT_SOURCE" ]]; then
    echo "Skipping Obsidian/Claude/Codex linking -- no existing vault path provided"
    echo "  Re-run with: ./setup-debian.sh /path/to/existing/obsidian/vault"
  elif [[ ! -d "$OBSIDIAN_VAULT_SOURCE/projects" ]]; then
    echo "Error: $OBSIDIAN_VAULT_SOURCE/projects not found"
    echo "  Expected an existing Obsidian vault containing a projects/ dir."
    exit 1
  fi

  if [[ -n "$OBSIDIAN_VAULT_SOURCE" && -d "$OBSIDIAN_VAULT_SOURCE/projects" ]]; then
    link_dir "$OBSIDIAN_VAULT_SOURCE" "$HOME/src/obsidian"

    # Detect broken symlinks from a previous setup run (e.g. after vault rename)
    broken_links=$(find "$HOME/.claude" "$HOME/.codex" "$HOME/.agents" -type l ! -exec test -e {} \; -print 2>/dev/null || true)
    if [[ -n "$broken_links" ]]; then
      echo "WARNING: broken symlinks detected (will be replaced if new targets exist):"
      echo "$broken_links" | sed 's/^/  /'
    fi

    link_agent_config
    remove_legacy_codex_skills_link

    # Claude Code plugins (install from manifest if claude CLI is available)
    if command -v claude &>/dev/null && [[ -f "$HOME/src/obsidian/projects/agents/plugins.txt" ]]; then
      echo "Installing Claude Code plugins..."
      while IFS= read -r line; do
        [[ "$line" =~ ^#.*$ || -z "$line" ]] && continue
        if [[ "$line" =~ ^marketplace\ (.+)$ ]]; then
          claude plugin marketplace add "${BASH_REMATCH[1]}" 2>/dev/null || true
        elif [[ "$line" =~ ^plugin\ (.+)$ ]]; then
          claude plugin install "${BASH_REMATCH[1]}" --scope user 2>/dev/null || true
        fi
      done <"$HOME/src/obsidian/projects/agents/plugins.txt"
    fi

    # Post-wiring check: detect any newly-broken symlinks introduced during linking
    broken_links_after=$(find "$HOME/.claude" "$HOME/.codex" "$HOME/.agents" -type l ! -exec test -e {} \; -print 2>/dev/null || true)
    new_broken=$(comm -23 <(printf '%s\n' "$broken_links_after" | sort -u) <(printf '%s\n' "$broken_links" | sort -u) 2>/dev/null | grep -v '^$' || true)
    if [[ -n "$new_broken" ]]; then
      echo "ERROR: new broken symlinks introduced during linking phase:"
      echo "$new_broken" | sed 's/^/  /'
    fi

  fi # end vault-dependent linking

  echo "Dotfiles linked"
fi

# Configure integrations after linking so they update the shared agent configuration.
if [[ "$CONFIGURE_ZVEC_GREP" == true ]]; then
  echo "Configuring zvec-grep for Codex, Claude Code and agy..."
  zg install --target codex --yes
  zg install --target claude --yes
  # zg install has no Antigravity target, so register its MCP server directly.
  # The zvec-grep guidance reaches agy through the shared AGENTS.md.
  if command -v agy &>/dev/null; then
    agy mcp add zvec_grep zg server --stdio >/dev/null
  fi
  echo "zvec-grep agent integrations configured"
fi

# Todoist's hosted MCP server. The registration lives in ~/.claude.json, which
# is per machine and never synced, and the OAuth grant is local too, so each
# machine needs this step plus a one-off sign-in via /mcp inside Claude Code.
if [[ "$REGISTER_TODOIST_MCP" == true ]]; then
  if ! command -v claude &>/dev/null; then
    echo "Claude Code CLI not on PATH; skipping Claude Todoist MCP registration"
  elif claude mcp get todoist &>/dev/null; then
    echo "Todoist MCP server already registered with Claude Code"
  else
    echo "Registering Todoist MCP server with Claude Code..."
    claude mcp add --scope user --transport http todoist https://ai.todoist.net/mcp
    echo "Todoist MCP server registered. Run /mcp inside Claude Code to sign in."
  fi
  # Antigravity CLI keeps its own list; the OAuth sign-in happens in agy.
  if command -v agy &>/dev/null; then
    agy mcp add todoist https://ai.todoist.net/mcp >/dev/null
    echo "Todoist MCP server registered with agy. Sign in from inside agy."
  fi
fi

# MCP Agent Mail. Mirrors setup-macos.sh (see the comment there for why the
# upstream install.sh is not used): download the pinned release, verify its
# minisign-signed SHA256SUMS with apt's minisign, and run it as a systemd user
# service instead of a LaunchAgent. The bearer token lives only in
# ~/.config/mcp-agent-mail/environment.sh (0600); the unit sources that file.
if [[ "$INSTALL_AGENT_MAIL" == true ]]; then
  AGENT_MAIL_VERSION="v0.3.40"
  AGENT_MAIL_MINISIGN_KEY="RWTQGPeLsnm9G7VFdFWkkcRi3wJK/PqsYxWC+oLNN74W9IjBxRU1Xu70"
  AGENT_MAIL_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  AGENT_MAIL_CONFIG="$HOME/.config/mcp-agent-mail"
  AGENT_MAIL_DATA="$HOME/.local/share/mcp-agent-mail"
  AGENT_MAIL_UNIT_DIR="$HOME/.config/systemd/user"

  case "$(uname -m)" in
    aarch64 | arm64) AGENT_MAIL_TARGET="aarch64-unknown-linux-gnu" ;;
    x86_64) AGENT_MAIL_TARGET="x86_64-unknown-linux-gnu" ;;
    *) AGENT_MAIL_TARGET="" ;;
  esac

  if [[ -z "$AGENT_MAIL_TARGET" ]]; then
    echo "Unsupported architecture for MCP Agent Mail: $(uname -m)"
  else
    echo "Installing MCP Agent Mail $AGENT_MAIL_VERSION..."
    if ! command -v minisign >/dev/null 2>&1; then
      wait_for_apt
      sudo apt install -y minisign
    fi
    AGENT_MAIL_TMP="$(mktemp -d)"
    AGENT_MAIL_ARCHIVE="mcp-agent-mail-${AGENT_MAIL_TARGET}.tar.xz"
    AGENT_MAIL_BASE="https://github.com/Dicklesworthstone/mcp_agent_mail_rust/releases/download/${AGENT_MAIL_VERSION}"
    if curl -fsSL -o "$AGENT_MAIL_TMP/$AGENT_MAIL_ARCHIVE" "$AGENT_MAIL_BASE/$AGENT_MAIL_ARCHIVE" \
      && curl -fsSL -o "$AGENT_MAIL_TMP/SHA256SUMS" "$AGENT_MAIL_BASE/SHA256SUMS" \
      && curl -fsSL -o "$AGENT_MAIL_TMP/SHA256SUMS.minisig" "$AGENT_MAIL_BASE/SHA256SUMS.minisig" \
      && minisign -Vqm "$AGENT_MAIL_TMP/SHA256SUMS" -P "$AGENT_MAIL_MINISIGN_KEY" \
      && (cd "$AGENT_MAIL_TMP" && grep " ${AGENT_MAIL_ARCHIVE}\$" SHA256SUMS | sha256sum -c -) \
      && tar -xJf "$AGENT_MAIL_TMP/$AGENT_MAIL_ARCHIVE" -C "$AGENT_MAIL_TMP" mcp-agent-mail am; then
      mkdir -p "$HOME/.local/bin"
      install -m 0755 "$AGENT_MAIL_TMP/mcp-agent-mail" "$AGENT_MAIL_TMP/am" "$HOME/.local/bin/"

      # Owner-only directories: the config holds the token, the data holds mail.
      (umask 077; mkdir -p "$AGENT_MAIL_CONFIG" "$AGENT_MAIL_DATA"/{data,cache,state,tmp})
      chmod 700 "$AGENT_MAIL_CONFIG" "$AGENT_MAIL_DATA"
      if [[ ! -f "$AGENT_MAIL_CONFIG/environment.sh" ]]; then
        (umask 077
         sed "s/__HTTP_BEARER_TOKEN__/$(openssl rand -hex 32)/" \
           "$AGENT_MAIL_SRC/agent-mail/environment.sh.in" > "$AGENT_MAIL_CONFIG/environment.sh")
        echo "Generated a new local Agent Mail bearer token"
      else
        echo "Keeping existing $AGENT_MAIL_CONFIG/environment.sh and its token"
      fi
      chmod 600 "$AGENT_MAIL_CONFIG/environment.sh"
      # Also needed when installation was selected without general linking.
      (
        SCRIPT_DIR="$AGENT_MAIL_SRC"
        source "$SCRIPT_DIR/setup-symlinks.sh"
        link_agent_mail_config
      )

      mkdir -p "$AGENT_MAIL_UNIT_DIR"
      cp "$AGENT_MAIL_SRC/systemd/agent-mail.service" "$AGENT_MAIL_UNIT_DIR/agent-mail.service"
      systemctl --user daemon-reload
      systemctl --user enable agent-mail.service
      systemctl --user restart agent-mail.service

      # Claude Code runs the helper for each connection, so ~/.claude.json
      # stores only the helper path, never the token.
      if command -v claude >/dev/null 2>&1; then
        if claude mcp get agent_mail &>/dev/null; then
          echo "agent_mail MCP server already registered with Claude Code"
        else
          claude mcp add-json --scope user agent_mail \
            "{\"type\":\"http\",\"url\":\"http://127.0.0.1:8765/mcp/\",\"headersHelper\":\"$AGENT_MAIL_CONFIG/http-headers.sh\"}"
        fi
      fi
      # Antigravity CLI does not support headersHelper, so register-agy.sh
      # copies the Authorization header from http-headers.sh into mode-0600
      # ~/.gemini/config/mcp_config.json without exposing it on argv.
      if command -v agy >/dev/null 2>&1; then
        AGENT_MAIL_CONFIG_DIR="$AGENT_MAIL_CONFIG" AGENT_MAIL_URL="http://127.0.0.1:8765/mcp/" \
          "$AGENT_MAIL_SRC/agent-mail/register-agy.sh"
        echo "agent_mail MCP server registered with agy (mcp_config.json mode 0600)"
      fi
      echo "MCP Agent Mail installed and running on 127.0.0.1:8765"
    else
      echo "MCP Agent Mail download or signature verification failed; nothing installed"
    fi
    rm -rf "$AGENT_MAIL_TMP"
  fi
fi

# Verify installations
echo ""
echo "🔍 Current installation status:"

command -v curl >/dev/null && echo "✅ curl: $(curl --version | head -n1)"
command -v rsync >/dev/null && echo "✅ rsync: $(rsync --version | head -n1)"
command -v git >/dev/null && echo "✅ Git: $(git --version)"
command -v uv >/dev/null && echo "✅ uv: $(uv --version)"
command -v euporie >/dev/null && echo "✅ euporie: $(euporie --version)"
command -v git-filter-repo >/dev/null && echo "✅ git-filter-repo: $(git-filter-repo --version 2>&1 | head -n1)"
command -v git-lfs >/dev/null && echo "✅ git-lfs: $(git-lfs --version | head -n1)"
command -v gh >/dev/null && echo "✅ gh: $(gh --version 2>&1 | head -n1)"
command -v tmux >/dev/null && echo "✅ tmux: $(tmux -V)"
if systemctl is-active --quiet ssh || systemctl is-active --quiet sshd; then
  echo "✅ OpenSSH Server: Running"
fi

# Check pyenv/Python
export PYENV_ROOT="$HOME/.pyenv"
export PATH="$PYENV_ROOT/bin:$PATH"
eval "$(pyenv init -)" 2>/dev/null
command -v pyenv >/dev/null && echo "✅ pyenv: $(pyenv --version)"
command -v python >/dev/null && echo "✅ Python: $(python --version)"
command -v pip >/dev/null && echo "✅ pip: $(pip --version)"

# Check NVM/Node/npm
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
command -v nvm >/dev/null && echo "✅ NVM: $(nvm --version)"
command -v node >/dev/null && echo "✅ Node.js: $(node --version)"
command -v npm >/dev/null && echo "✅ npm: $(npm --version)"
command -v zg >/dev/null && echo "zvec-grep: $(zg version)"
command -v claude >/dev/null && echo "✅ Claude Code CLI: $(claude --version 2>/dev/null | head -n1)"
command -v agy >/dev/null && echo "Antigravity CLI: $(agy --version 2>/dev/null | head -n1)"

command -v brave-browser >/dev/null && echo "✅ Brave Browser: Installed"
command -v google-chrome >/dev/null && echo "✅ Google Chrome: Installed"
command -v code >/dev/null && echo "✅ VS Code: Installed"
command -v transmission-gtk >/dev/null && echo "✅ Transmission: Installed"
command -v obsidian >/dev/null && echo "✅ Obsidian: Installed"
command -v spotify >/dev/null && echo "✅ Spotify: Installed"
command -v adb >/dev/null && echo "✅ Android Platform Tools (ADB): $(adb --version | head -n1)"
command -v scrcpy >/dev/null && echo "✅ scrcpy: $(scrcpy --version 2>&1 | head -n1)"
command -v flameshot >/dev/null && echo "✅ Flameshot: Installed"
command -v i3 >/dev/null && echo "✅ i3: $(i3 --version | head -n1)"
command -v polybar >/dev/null && echo "✅ Polybar: $(polybar --version | head -n1)"
command -v rofi >/dev/null && echo "✅ Rofi: $(rofi -version | head -n1)"
command -v picom >/dev/null && echo "✅ Picom: $(picom --version 2>&1 | head -n1)"
command -v wasistlos >/dev/null && echo "✅ WasIstLos (WhatsApp): Installed"
command -v rclone >/dev/null && echo "✅ rclone: $(rclone --version | head -n1)"
command -v tailscale >/dev/null && echo "✅ Tailscale: $(tailscale version | head -n1)"
[[ -d "$HOME/src/immich-app" ]] && echo "✅ Immich stack: ~/src/immich-app"
[[ -d "$HOME/src/jellyfin-app" ]] && echo "✅ Jellyfin stack: ~/src/jellyfin-app"
command -v copyq >/dev/null && echo "✅ CopyQ: Installed"
command -v remmina >/dev/null && echo "✅ Remmina: Installed"
command -v nvim >/dev/null && echo "✅ Neovim: $(nvim --version | head -n1)"
command -v ghostty >/dev/null && echo "✅ Ghostty: Installed"
command -v starship >/dev/null && echo "✅ starship: $(starship --version | head -n1)"
command -v fzf >/dev/null && echo "✅ fzf: $(fzf --version | head -n1)"
command -v zoxide >/dev/null && echo "✅ zoxide: $(zoxide --version | head -n1)"
command -v rg >/dev/null && echo "✅ ripgrep: $(rg --version | head -n1)"
command -v fd >/dev/null && echo "✅ fd: $(fd --version | head -n1)"
command -v fdfind >/dev/null && ! command -v fd >/dev/null && echo "✅ fd (fdfind): $(fdfind --version | head -n1)"
command -v bat >/dev/null && echo "✅ bat: $(bat --version | head -n1)"
command -v batcat >/dev/null && ! command -v bat >/dev/null && echo "✅ bat (batcat): $(batcat --version | head -n1)"
command -v eza >/dev/null && echo "✅ eza: $(eza --version | head -n1)"
command -v delta >/dev/null && echo "✅ delta: $(delta --version | head -n1)"
command -v btop >/dev/null && echo "✅ btop: $(btop --version | head -n1)"
command -v htop >/dev/null && echo "✅ htop: $(htop --version | head -n1)"
command -v glab >/dev/null && echo "✅ glab: $(glab --version 2>&1 | head -n1)"
command -v llama-cli >/dev/null && echo "✅ llama.cpp: Installed"
command -v mysql >/dev/null && echo "✅ MySQL: $(mysql --version)"
command -v docker >/dev/null && echo "✅ Docker: $(docker --version)"

echo ""
echo "🎉 Debian setup complete!"
echo ""
echo "📝 Next steps:"
echo "1. Restart your terminal or run 'source ~/.bashrc' (or ~/.zshrc) to reload your shell"
echo "2. Configure git if not already done:"
echo "   git config --global user.name 'Your Name'"
echo "   git config --global user.email 'your.email@example.com'"
echo "3. Open VS Code and install your preferred extensions"
if [[ "$INSTALL_I3" == true ]]; then
  echo "4. Log out and select i3 from your login manager to start using i3"
fi

echo ""
echo "To refresh symlinks later without re-running this script:"
echo "   ./setup-symlinks.sh"
