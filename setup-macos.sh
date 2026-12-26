#!/bin/bash

set -e

echo "🚀 Starting macOS setup..."

# Check if running on macOS
if [[ "$OSTYPE" != "darwin"* ]]; then
  echo "❌ This script is only for macOS"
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

echo ""
echo "📋 Let's configure what to install..."
echo ""

# Ask about each component upfront
INSTALL_XCODE=false
INSTALL_HOMEBREW=false
CONFIGURE_GLOBAL_GIT_EXCLUDES=false
CONFIGURE_GLOBAL_GIT_HOOKS=false
INSTALL_UV=false
INSTALL_EUPORIE=false
INSTALL_GIT_FILTER_REPO=false
INSTALL_GIT_LFS=false
INSTALL_TMUX=false
INSTALL_NVIM=false
INSTALL_BRAVE=false
INSTALL_BAMBU_STUDIO=false
INSTALL_VSCODE=false
INSTALL_VSCODE_CLI=false
INSTALL_NVM=false
INSTALL_NODE=false
INSTALL_ZVEC_GREP=false
CONFIGURE_ZVEC_GREP=false
INSTALL_CLAUDE_CODE=false
INSTALL_ANTIGRAVITY_CLI=false
REGISTER_TODOIST_MCP=false
INSTALL_AGENT_MAIL=false
INSTALL_PYENV=false
INSTALL_PYTHON=false
INSTALL_LUNAR=false
INSTALL_RAYCAST=false
INSTALL_GHOSTTY=false
INSTALL_AEROSPACE=false
INSTALL_CUA_DRIVER=false
INSTALL_GOOGLE_CHROME=false
INSTALL_GOOGLE_DRIVE=false
INSTALL_TRANSMISSION=false
INSTALL_TAILSCALE=false
INSTALL_SURFSHARK=false
INSTALL_JELLYFIN=false
INSTALL_OBSIDIAN=false
INSTALL_WHATSAPP=false
INSTALL_SPOTIFY=false
INSTALL_LOGI_OPTIONS=false
INSTALL_CHATGPT=false
INSTALL_CLAUDE_DESKTOP=false
INSTALL_OPENWHISPR=false
INSTALL_ADB=false
INSTALL_SCRCPY=false
INSTALL_BORDERS=false
INSTALL_KARABINER=false
INSTALL_STARSHIP=false
INSTALL_FZF=false
INSTALL_ZOXIDE=false
INSTALL_RIPGREP=false
INSTALL_FD=false
INSTALL_BAT=false
INSTALL_EZA=false
INSTALL_SEVENZIP=false
INSTALL_POPPLER=false
INSTALL_DELTA=false
INSTALL_BTOP=false
INSTALL_HTOP=false
INSTALL_LLAMACPP=false
INSTALL_GLAB=false
INSTALL_GH=false
INSTALL_RCLONE=false
INSTALL_SHOTTR=false
INSTALL_CYBERDUCK=false
INSTALL_TODOIST=false
INSTALL_LIBREOFFICE=false
INSTALL_WINDOWS_APP=false
INSTALL_MYSQL=false
INSTALL_DOCKER=false
INSTALL_BITWARDEN=false
LINK_DOTFILES=false
DISABLE_MISSION_CONTROL_KEYS=false
MOVE_DOCK_LEFT=false

# Check Xcode
if ! xcode-select -p &>/dev/null; then
  if prompt_yes_no "📦 Install Xcode Command Line Tools?"; then
    INSTALL_XCODE=true
  fi
else
  echo "✅ Xcode Command Line Tools already installed"
fi

# Check Homebrew
if ! command -v brew &>/dev/null; then
  if prompt_yes_no "🍺 Install Homebrew?"; then
    INSTALL_HOMEBREW=true
  fi
else
  echo "✅ Homebrew already installed"
  INSTALL_HOMEBREW=true # Mark as true so we can install brew packages
fi

# Only ask about Homebrew-dependent tools if Homebrew will be available
if [[ "$INSTALL_HOMEBREW" == true ]] || command -v brew &>/dev/null; then
  # Check Git configuration (Git is provided by Xcode Command Line Tools)
  if command -v git &>/dev/null; then
    echo "✅ Git already installed"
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

  # Check Brave Browser
  if ! ls /Applications/ 2>/dev/null | grep -qi "brave"; then
    if prompt_yes_no "🦁 Install Brave Browser?"; then
      INSTALL_BRAVE=true
    fi
  else
    echo "✅ Brave Browser already installed"
  fi

  # Check Bambu Studio
  if ! ls /Applications/ 2>/dev/null | grep -qi "bambustudio"; then
    if prompt_yes_no "Install Bambu Studio (3D printing software)?"; then
      INSTALL_BAMBU_STUDIO=true
    fi
  else
    echo "Bambu Studio already installed"
  fi

  # Check Lunar
  if ! ls /Applications/ 2>/dev/null | grep -qi "lunar"; then
    if prompt_yes_no "🌙 Install Lunar (display brightness control)?"; then
      INSTALL_LUNAR=true
    fi
  else
    echo "✅ Lunar already installed"
  fi

  # Check Raycast
  if ! ls /Applications/ 2>/dev/null | grep -qi "raycast"; then
    if prompt_yes_no "🔍 Install Raycast (productivity launcher)?"; then
      INSTALL_RAYCAST=true
    fi
  else
    echo "✅ Raycast already installed"
  fi

  # Check Mission Control shortcuts
  if prompt_yes_no "Disable Mission Control keyboard shortcuts (frees Ctrl+Left/Right for word jumping)?"; then
    DISABLE_MISSION_CONTROL_KEYS=true
  fi

  # Check Ghostty
  if ! ls /Applications/ 2>/dev/null | grep -qi "ghostty"; then
    if prompt_yes_no "👻 Install Ghostty (terminal emulator)?"; then
      INSTALL_GHOSTTY=true
    fi
  else
    echo "✅ Ghostty already installed"
  fi

  # Check AeroSpace
  if ! ls /Applications/ 2>/dev/null | grep -qi "aerospace"; then
    if prompt_yes_no "✈️  Install AeroSpace (tiling window manager)?"; then
      INSTALL_AEROSPACE=true
    fi
  else
    echo "✅ AeroSpace already installed"
  fi

  # Check Cua Driver
  if [[ ! -d /Applications/CuaDriver.app ]]; then
    if prompt_yes_no "🖱️  Install Cua Driver (background GUI automation)?"; then
      INSTALL_CUA_DRIVER=true
    fi
  else
    echo "✅ Cua Driver already installed"
  fi

  # Check Google Chrome
  if ! ls /Applications/ 2>/dev/null | grep -qi "google chrome"; then
    if prompt_yes_no "🌐 Install Google Chrome?"; then
      INSTALL_GOOGLE_CHROME=true
    fi
  else
    echo "✅ Google Chrome already installed"
  fi

  # Check Google Drive
  if ! ls /Applications/ 2>/dev/null | grep -qi "google drive"; then
    if prompt_yes_no "☁️  Install Google Drive?"; then
      INSTALL_GOOGLE_DRIVE=true
    fi
  else
    echo "✅ Google Drive already installed"
  fi

  # Check Transmission
  if ! ls /Applications/ 2>/dev/null | grep -qi "transmission"; then
    if prompt_yes_no "📥 Install Transmission (BitTorrent client)?"; then
      INSTALL_TRANSMISSION=true
    fi
  else
    echo "✅ Transmission already installed"
  fi

  # Check Tailscale
  if ! ls /Applications/ 2>/dev/null | grep -qi "tailscale"; then
    if prompt_yes_no "🔐 Install Tailscale (mesh VPN)?"; then
      INSTALL_TAILSCALE=true
    fi
  else
    echo "✅ Tailscale already installed"
  fi

  # Check Surfshark
  if ! ls /Applications/ 2>/dev/null | grep -qi "surfshark"; then
    if prompt_yes_no "🔒 Install Surfshark (commercial VPN)?"; then
      INSTALL_SURFSHARK=true
    fi
  else
    echo "✅ Surfshark already installed"
  fi

  # Check Jellyfin Media Player
  if ! ls /Applications/ 2>/dev/null | grep -qi "jellyfin"; then
    if prompt_yes_no "🎬 Install Jellyfin Media Player (client for the home server)?"; then
      INSTALL_JELLYFIN=true
    fi
  else
    echo "✅ Jellyfin Media Player already installed"
  fi

  # Check Obsidian
  if ! ls /Applications/ 2>/dev/null | grep -qi "obsidian"; then
    if prompt_yes_no "📝 Install Obsidian (note-taking app)?"; then
      INSTALL_OBSIDIAN=true
    fi
  else
    echo "✅ Obsidian already installed"
  fi

  # Check WhatsApp
  if ! ls /Applications/ 2>/dev/null | grep -qi "whatsapp"; then
    if prompt_yes_no "💬 Install WhatsApp?"; then
      INSTALL_WHATSAPP=true
    fi
  else
    echo "✅ WhatsApp already installed"
  fi

  # Check Spotify
  if ! ls /Applications/ 2>/dev/null | grep -qi "spotify"; then
    if prompt_yes_no "🎵 Install Spotify?"; then
      INSTALL_SPOTIFY=true
    fi
  else
    echo "✅ Spotify already installed"
  fi

  # Check Logi Options+
  if ! ls /Applications/ 2>/dev/null | grep -qi "logioptionsplus"; then
    if prompt_yes_no "🖱️  Install Logi Options+ (Logitech device manager)?"; then
      INSTALL_LOGI_OPTIONS=true
    fi
  else
    echo "✅ Logi Options+ already installed"
  fi

  # Check ChatGPT
  if ! ls /Applications/ 2>/dev/null | grep -qi "chatgpt"; then
    if prompt_yes_no "🤖 Install ChatGPT?"; then
      INSTALL_CHATGPT=true
    fi
  else
    echo "✅ ChatGPT already installed"
  fi

  # Check Claude Desktop
  if ! ls /Applications/ 2>/dev/null | grep -qi "claude"; then
    if prompt_yes_no "🤖 Install Claude Desktop?"; then
      INSTALL_CLAUDE_DESKTOP=true
    fi
  else
    echo "✅ Claude Desktop already installed"
  fi

  # Check OpenWhispr
  if ! ls /Applications/ 2>/dev/null | grep -qi "openwhispr"; then
    if prompt_yes_no "🎙️  Install OpenWhispr (dictation app)?"; then
      INSTALL_OPENWHISPR=true
    fi
  else
    echo "✅ OpenWhispr already installed"
  fi

  # Check Android Platform Tools (ADB)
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

  # Check Karabiner-Elements
  if ! ls /Applications/ 2>/dev/null | grep -qi "karabiner"; then
    if prompt_yes_no "Install Karabiner-Elements (keyboard remapper)?"; then
      INSTALL_KARABINER=true
    fi
  else
    echo "Karabiner-Elements already installed"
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
  if ! command -v fd &>/dev/null; then
    if prompt_yes_no "Install fd (fast file finder, used by Telescope)?"; then
      INSTALL_FD=true
    fi
  else
    echo "fd already installed"
  fi

  # Check bat
  if ! command -v bat &>/dev/null; then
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

  # Check sevenzip
  if ! command -v 7zz &>/dev/null; then
    if prompt_yes_no "Install sevenzip (7-Zip archiver, handles .7z and split .7z.001 volumes)?"; then
      INSTALL_SEVENZIP=true
    fi
  else
    echo "sevenzip already installed"
  fi

  # Check Poppler PDF tools
  if ! command -v pdftotext &>/dev/null; then
    if prompt_yes_no "Install Poppler (PDF processing tools)?"; then
      INSTALL_POPPLER=true
    fi
  else
    echo "Poppler already installed"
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

  # Check borders
  if ! command -v borders &>/dev/null; then
    if prompt_yes_no "🔲 Install borders (window border highlights)?"; then
      INSTALL_BORDERS=true
    fi
  else
    echo "✅ borders already installed"
  fi

  # Check llama.cpp
  if ! command -v llama-cli &>/dev/null; then
    if prompt_yes_no "🦙 Install llama.cpp (LLM inference engine)?"; then
      INSTALL_LLAMACPP=true
    fi
  else
    echo "✅ llama.cpp already installed"
  fi

  # Check glab
  if ! command -v glab &>/dev/null; then
    if prompt_yes_no "Install glab (GitLab CLI)?"; then
      INSTALL_GLAB=true
    fi
  else
    echo "glab already installed"
  fi

  # Check gh
  if ! command -v gh &>/dev/null; then
    if prompt_yes_no "Install gh (GitHub CLI)?"; then
      INSTALL_GH=true
    fi
  else
    echo "gh already installed"
  fi

  # Check rclone
  if ! command -v rclone &>/dev/null; then
    if prompt_yes_no "Install rclone (cloud storage sync tool)?"; then
      INSTALL_RCLONE=true
    fi
  else
    echo "rclone already installed"
  fi

  # Check Shottr
  if ! ls /Applications/ 2>/dev/null | grep -qi "shottr"; then
    if prompt_yes_no "📸 Install Shottr (screenshot tool)?"; then
      INSTALL_SHOTTR=true
    fi
  else
    echo "✅ Shottr already installed"
  fi

  # Check Cyberduck
  if ! ls /Applications/ 2>/dev/null | grep -qi "cyberduck"; then
    if prompt_yes_no "Install Cyberduck (FTP/cloud storage browser)?"; then
      INSTALL_CYBERDUCK=true
    fi
  else
    echo "Cyberduck already installed"
  fi

  # Check Todoist
  if ! ls /Applications/ 2>/dev/null | grep -qi "todoist"; then
    if prompt_yes_no "Install Todoist (to-do list)?"; then
      INSTALL_TODOIST=true
    fi
  else
    echo "Todoist already installed"
  fi

  # Check LibreOffice
  if ! ls /Applications/ 2>/dev/null | grep -qi "libreoffice"; then
    if prompt_yes_no "Install LibreOffice (office suite)?"; then
      INSTALL_LIBREOFFICE=true
    fi
  else
    echo "LibreOffice already installed"
  fi

  # Check Windows App
  if ! ls /Applications/ 2>/dev/null | grep -qi "windows app"; then
    if prompt_yes_no "🪟 Install Windows App (Microsoft Remote Desktop)?"; then
      INSTALL_WINDOWS_APP=true
    fi
  else
    echo "✅ Windows App already installed"
  fi

  # Check MySQL (combined: server, workbench, and shell)
  if ! command -v mysql &>/dev/null || ! ls /Applications/ 2>/dev/null | grep -qi "mysqlworkbench" || ! command -v mysqlsh &>/dev/null; then
    if prompt_yes_no "🗄️  Install MySQL (Server 8.4, Workbench, Shell)?"; then
      INSTALL_MYSQL=true
    fi
  else
    echo "✅ MySQL tools already installed"
  fi

  # Check Docker
  if ! command -v docker &>/dev/null; then
    if prompt_yes_no "🐳 Install Docker?"; then
      INSTALL_DOCKER=true
    fi
  else
    echo "✅ Docker already installed"
  fi

  # Check Visual Studio Code
  if ! ls /Applications/ 2>/dev/null | grep -qi "visual studio code"; then
    if prompt_yes_no "💻 Install Visual Studio Code?"; then
      INSTALL_VSCODE=true
      # Ask about CLI if installing VS Code
      if prompt_yes_no "⚙️  Install VS Code CLI (code command)?"; then
        INSTALL_VSCODE_CLI=true
      fi
    fi
  else
    echo "✅ Visual Studio Code already installed"
    # Ask about CLI if VS Code exists but CLI doesn't
    if ! command -v code &>/dev/null; then
      if prompt_yes_no "⚙️  Install VS Code CLI (code command)?"; then
        INSTALL_VSCODE_CLI=true
      fi
    else
      echo "✅ VS Code CLI already available"
    fi
  fi
else
  echo "⚠️  Skipping Homebrew-dependent tools (Homebrew not selected)"
fi

# Check uv (not dependent on Homebrew)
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

# Check NVM (not dependent on Homebrew)
# NVM is a shell function, so we check for the directory and script file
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
if [[ ! -x "$HOME/.local/bin/mcp-agent-mail" ]]; then
  if prompt_yes_no "Install MCP Agent Mail (local agent coordination server)?"; then
    INSTALL_AGENT_MAIL=true
  fi
else
  echo "✅ MCP Agent Mail already installed: $("$HOME/.local/bin/mcp-agent-mail" --version 2>/dev/null)"
fi

# Check Bitwarden CLI
if ! command -v bw &>/dev/null; then
  if prompt_yes_no "🔐 Install Bitwarden CLI?"; then
    INSTALL_BITWARDEN=true
  fi
else
  echo "✅ Bitwarden CLI already installed"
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

# Check Google Drive account (for ~/src/google-drive symlink)
GOOGLE_ACCOUNT=""
GDRIVE_BASE="$HOME/Library/CloudStorage"
if [[ -L "$HOME/src/google-drive" ]]; then
  current_target=$(readlink "$HOME/src/google-drive")
  echo "✅ Google Drive already linked -> $current_target"
  if prompt_yes_no "📁 Re-configure Google Drive account?"; then
    read -p "   Enter Google account email: " GOOGLE_ACCOUNT
  else
    # Extract email from existing symlink path
    GOOGLE_ACCOUNT=$(echo "$current_target" | sed -n 's|.*/GoogleDrive-\(.*\)/My Drive|\1|p')
  fi
elif ls "$GDRIVE_BASE"/GoogleDrive-* &>/dev/null; then
  # Auto-detect accounts from CloudStorage
  accounts=()
  for d in "$GDRIVE_BASE"/GoogleDrive-*/; do
    acct=$(basename "$d" | sed 's/^GoogleDrive-//')
    accounts+=("$acct")
  done
  if [[ ${#accounts[@]} -eq 1 ]]; then
    echo "Found Google Drive account: ${accounts[0]}"
    if prompt_yes_no "📁 Symlink Google Drive to ~/src/google-drive?"; then
      GOOGLE_ACCOUNT="${accounts[0]}"
    fi
  else
    echo "Found multiple Google Drive accounts:"
    for i in "${!accounts[@]}"; do
      echo "  $((i+1))) ${accounts[$i]}"
    done
    if prompt_yes_no "📁 Symlink Google Drive to ~/src/google-drive?"; then
      read -p "   Enter Google account email: " GOOGLE_ACCOUNT
    fi
  fi
elif prompt_yes_no "📁 Set up Google Drive symlink (requires Google Drive app)?"; then
  read -p "   Enter Google account email: " GOOGLE_ACCOUNT
fi

# macOS Appearance Settings
echo ""
echo "⚙️  macOS Appearance Settings"
echo ""

# Ask about dock position
CURRENT_DOCK_POSITION=$(defaults read com.apple.dock orientation 2>/dev/null || echo "bottom")
if [[ "$CURRENT_DOCK_POSITION" != "left" ]]; then
  if prompt_yes_no "🪟 Move Dock to left side of screen?"; then
    MOVE_DOCK_LEFT=true
  fi
else
  echo "✅ Dock already positioned on left"
fi

echo ""
echo "🚦 Starting installation based on your choices..."
echo ""

# Install Xcode Command Line Tools (required for git and other tools)
if [[ "$INSTALL_XCODE" == true ]]; then
  echo "📦 Installing Xcode Command Line Tools..."
  xcode-select --install
  echo "⏳ Please complete the Xcode Command Line Tools installation and run this script again"
  exit 0
fi

# Install Homebrew
if [[ "$INSTALL_HOMEBREW" == true ]] && ! command -v brew &>/dev/null; then
  echo "🍺 Installing Homebrew..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  # Add Homebrew to .zshrc for zsh shell
  if [[ $(uname -m) == "arm64" ]]; then
    echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >>~/.zshrc
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    echo 'eval "$(/usr/local/bin/brew shellenv)"' >>~/.zshrc
    eval "$(/usr/local/bin/brew shellenv)"
  fi

  echo "✅ Homebrew installed and added to .zshrc"
fi

# Ensure Homebrew is in .zshrc if already installed
if command -v brew &>/dev/null; then
  if ! grep -q "brew shellenv" ~/.zshrc 2>/dev/null; then
    echo "Adding Homebrew to .zshrc..."
    if [[ $(uname -m) == "arm64" ]]; then
      echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >>~/.zshrc
    else
      echo 'eval "$(/usr/local/bin/brew shellenv)"' >>~/.zshrc
    fi
    echo "✅ Homebrew added to .zshrc"
  fi
fi

# Update Homebrew
if command -v brew &>/dev/null; then
  echo "🔄 Updating Homebrew..."
  brew update
fi

if [[ "$CONFIGURE_GLOBAL_GIT_EXCLUDES" == true ]]; then
  configure_git_global_excludes
fi

if [[ "$CONFIGURE_GLOBAL_GIT_HOOKS" == true ]]; then
  configure_git_global_hooks
fi

# Install uv
if [[ "$INSTALL_UV" == true ]]; then
  echo "🐍 Installing uv..."
  curl -LsSf https://astral.sh/uv/install.sh | sh
  # Add uv to PATH in .zshrc
  export PATH="$HOME/.cargo/bin:$PATH"
  echo 'export PATH="$HOME/.cargo/bin:$PATH"' >>~/.zshrc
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

# Install git-filter-repo
if [[ "$INSTALL_GIT_FILTER_REPO" == true ]]; then
  echo "🧹 Installing git-filter-repo..."
  brew install git-filter-repo
  echo "✅ git-filter-repo installed"
fi

# Install git-lfs
if [[ "$INSTALL_GIT_LFS" == true ]]; then
  echo "📦 Installing git-lfs..."
  brew install git-lfs
  git lfs install
  echo "✅ git-lfs installed"
fi

# Install tmux
if [[ "$INSTALL_TMUX" == true ]]; then
  echo "💻 Installing tmux..."
  brew install tmux
  echo "✅ tmux installed"
fi

# Install nvim
if [[ "$INSTALL_NVIM" == true ]]; then
  echo "📝 Installing Neovim..."
  brew install neovim
  echo "✅ Neovim installed"
fi

# Install pyenv
if [[ "$INSTALL_PYENV" == true ]]; then
  echo "🐍 Installing pyenv..."
  brew install pyenv

  # Add pyenv to .zshrc
  if ! grep -q 'pyenv init' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# pyenv configuration' >>~/.zshrc
    echo 'export PYENV_ROOT="$HOME/.pyenv"' >>~/.zshrc
    echo '[[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"' >>~/.zshrc
    echo 'eval "$(pyenv init - zsh)"' >>~/.zshrc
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
  brew install --cask antigravity-cli
  echo "Antigravity CLI (agy) installed"
fi

# Install Bitwarden CLI
if [[ "$INSTALL_BITWARDEN" == true ]]; then
  echo "🔐 Installing Bitwarden CLI..."
  brew install bitwarden-cli
  echo "✅ Bitwarden CLI installed"
fi

# Install OpenAI Codex CLI
if [[ "$INSTALL_CODEX" == true ]]; then
  echo "🤖 Installing OpenAI Codex CLI..."
  brew install --cask codex
  echo "✅ OpenAI Codex CLI installed"
fi

# Install applications via Homebrew Cask
# Brave Browser
if [[ "$INSTALL_BRAVE" == true ]]; then
  echo "🦁 Installing Brave Browser..."
  brew install --cask brave-browser
  echo "✅ Brave Browser installed"
fi

# Bambu Studio
if [[ "$INSTALL_BAMBU_STUDIO" == true ]]; then
  echo "Installing Bambu Studio..."
  brew install --cask bambu-studio
  echo "Bambu Studio installed"
fi

# Lunar
if [[ "$INSTALL_LUNAR" == true ]]; then
  echo "🌙 Installing Lunar..."
  brew install --cask lunar
  echo "✅ Lunar installed"
fi

# Raycast
if [[ "$INSTALL_RAYCAST" == true ]]; then
  echo "🔍 Installing Raycast..."
  brew install --cask raycast
  echo "✅ Raycast installed"
  # Cmd+Space guidance lives in the Raycast stage at the end, in full. Do not
  # restate a partial version here -- the short form omitted the ordering rule.
fi

# Visual Studio Code
if [[ "$INSTALL_VSCODE" == true ]]; then
  echo "💻 Installing Visual Studio Code..."
  brew install --cask visual-studio-code
  echo "✅ Visual Studio Code installed"
fi

# Install VS Code command line tools
if [[ "$INSTALL_VSCODE_CLI" == true ]]; then
  echo "⚙️ Installing VS Code CLI..."
  # The 'code' command should be available after installing VS Code via Homebrew
  # If not, we can add it manually
  sudo ln -sf "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" /usr/local/bin/code 2>/dev/null || {
    echo "Please add VS Code CLI manually by opening VS Code and running 'Shell Command: Install code command in PATH'"
  }
  echo "✅ VS Code CLI installed"
fi

# Ghostty
if [[ "$INSTALL_GHOSTTY" == true ]]; then
  echo "👻 Installing Ghostty..."
  brew install --cask ghostty
  echo "✅ Ghostty installed"
fi

# Ghostty terminfo (xterm-ghostty): the .app bundle carries its own terminfo
# entry, but it isn't on any default terminfo search path, so ncurses/readline
# programs (tmux, remote sessions, etc.) can't resolve TERM=xterm-ghostty and
# fall back to broken defaults. Compile it into ~/.terminfo, which is on the
# default path, whenever the app is present but the entry doesn't resolve.
GHOSTTY_TERMINFO_DIR="/Applications/Ghostty.app/Contents/Resources/terminfo"
if [[ -d "$GHOSTTY_TERMINFO_DIR" ]] && ! infocmp xterm-ghostty &>/dev/null; then
  echo "👻 Installing xterm-ghostty terminfo into ~/.terminfo..."
  if TERMINFO_DIRS="$GHOSTTY_TERMINFO_DIR" infocmp -x xterm-ghostty | tic -x -o ~/.terminfo - 2>/dev/null; then
    echo "✅ xterm-ghostty terminfo installed"
  else
    echo "⚠️  Failed to install xterm-ghostty terminfo"
  fi
else
  echo "✅ xterm-ghostty terminfo already resolvable (or Ghostty not installed)"
fi

# AeroSpace
if [[ "$INSTALL_AEROSPACE" == true ]]; then
  echo "✈️  Installing AeroSpace..."
  brew install --cask nikitabobko/tap/aerospace
  echo "✅ AeroSpace installed"
fi

# Cua Driver
if [[ "$INSTALL_CUA_DRIVER" == true ]]; then
  echo "🖱️  Installing Cua Driver..."
  # Not in homebrew-core, so the cask lives in this repo and is served through a
  # local tap; brew still owns the upgrade and uninstall paths. Bump the version
  # and sha256 in casks/cua-driver.rb to upgrade, then rerun this block. Do not
  # use `cua-driver update --apply` — it runs the vendor installer and would
  # leave the Caskroom stale.
  CUA_TAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/casks"
  brew tap-new ishan/local --no-git >/dev/null 2>&1 || true
  mkdir -p "$(brew --repository ishan/local)/Casks"
  cp "$CUA_TAP_DIR/cua-driver.rb" "$(brew --repository ishan/local)/Casks/"
  brew install --cask ishan/local/cua-driver
  # Product telemetry is on by default and posts to PostHog; turn it off first.
  cua-driver telemetry disable

  # The daemon must run under the CuaDriver.app bundle identity or every call
  # reports permissions as "unknown". macOS has no `cua-driver autostart`
  # (Windows-only), so register a LaunchAgent by hand.
  CUA_AGENT="com.trycua.cua-driver.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cp "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/launchagents/$CUA_AGENT" \
     "$HOME/Library/LaunchAgents/$CUA_AGENT"
  launchctl unload "$HOME/Library/LaunchAgents/$CUA_AGENT" 2>/dev/null || true
  launchctl load "$HOME/Library/LaunchAgents/$CUA_AGENT"

  # Register as an MCP server at user scope. Going through MCP rather than
  # `cua-driver call` matters: a held MCP session costs ~0.5s per action against
  # ~3.9s for a fresh CLI process, which is the difference between usable and not.
  if command -v claude >/dev/null 2>&1; then
    claude mcp add --scope user --transport stdio cua-driver \
      -- "$(command -v cua-driver)" mcp 2>/dev/null || true
  fi
  # Google Antigravity CLI keeps its own per-machine list in
  # ~/.gemini/config/mcp_config.json; `agy mcp add` adds or updates.
  if command -v agy >/dev/null 2>&1; then
    agy mcp add cua-driver "$(command -v cua-driver)" mcp >/dev/null || true
  fi

  echo "✅ Cua Driver installed, daemon registered, MCP server added"
  echo "   Run 'cua-driver permissions grant' to authorise Accessibility and Screen Recording"
fi


# Google Chrome
if [[ "$INSTALL_GOOGLE_CHROME" == true ]]; then
  echo "🌐 Installing Google Chrome..."
  brew install --cask google-chrome
  echo "✅ Google Chrome installed"
fi

# Google Drive
if [[ "$INSTALL_GOOGLE_DRIVE" == true ]]; then
  echo "☁️  Installing Google Drive..."
  brew install --cask google-drive
  echo "✅ Google Drive installed"
fi

# Transmission
if [[ "$INSTALL_TRANSMISSION" == true ]]; then
  echo "📥 Installing Transmission (BitTorrent client)..."
  brew install --cask transmission
  echo "✅ Transmission installed"
fi

# Tailscale
if [[ "$INSTALL_TAILSCALE" == true ]]; then
  echo "🔐 Installing Tailscale (mesh VPN)..."
  # Cask was renamed upstream: the old "tailscale" token now redirects here.
  brew install --cask tailscale-app
  echo "✅ Tailscale installed (log in via the menu bar to join the tailnet)"
fi

# Surfshark
if [[ "$INSTALL_SURFSHARK" == true ]]; then
  echo "🔒 Installing Surfshark (commercial VPN)..."
  brew install --cask surfshark
  echo "✅ Surfshark installed (sign in via the app to connect)"
fi

# Jellyfin Media Player
if [[ "$INSTALL_JELLYFIN" == true ]]; then
  echo "🎬 Installing Jellyfin Media Player..."
  brew install --cask jellyfin-media-player
  echo "✅ Jellyfin Media Player installed"
fi

# Obsidian
if [[ "$INSTALL_OBSIDIAN" == true ]]; then
  echo "📝 Installing Obsidian..."
  brew install --cask obsidian
  echo "✅ Obsidian installed"
fi

# WhatsApp
if [[ "$INSTALL_WHATSAPP" == true ]]; then
  echo "💬 Installing WhatsApp..."
  brew install --cask whatsapp
  echo "✅ WhatsApp installed"
fi

# Spotify
if [[ "$INSTALL_SPOTIFY" == true ]]; then
  echo "🎵 Installing Spotify..."
  brew install --cask spotify
  echo "✅ Spotify installed"
fi

# Logi Options+
if [[ "$INSTALL_LOGI_OPTIONS" == true ]]; then
  echo "🖱️  Installing Logi Options+..."
  brew install --cask logi-options+
  echo "✅ Logi Options+ installed"
fi

# ChatGPT
if [[ "$INSTALL_CHATGPT" == true ]]; then
  echo "🤖 Installing ChatGPT..."
  brew install --cask chatgpt
  echo "✅ ChatGPT installed"
fi

# Claude Desktop
if [[ "$INSTALL_CLAUDE_DESKTOP" == true ]]; then
  echo "🤖 Installing Claude Desktop..."
  brew install --cask claude
  echo "✅ Claude Desktop installed"
fi

# OpenWhispr
if [[ "$INSTALL_OPENWHISPR" == true ]]; then
  echo "🎙️  Installing OpenWhispr..."
  brew install --cask openwhispr
  echo "✅ OpenWhispr installed"
fi

# Android Platform Tools (ADB)
if [[ "$INSTALL_ADB" == true ]]; then
  echo "📱 Installing Android Platform Tools (ADB)..."
  brew install android-platform-tools
  echo "✅ Android Platform Tools (ADB) installed"
fi

# scrcpy
if [[ "$INSTALL_SCRCPY" == true ]]; then
  echo "📱 Installing scrcpy..."
  brew install scrcpy
  echo "✅ scrcpy installed"
fi

# Karabiner-Elements
if [[ "$INSTALL_KARABINER" == true ]]; then
  echo "Installing Karabiner-Elements..."
  brew install --cask karabiner-elements
  echo "Karabiner-Elements installed"
  echo "NOTE: Open Karabiner-Elements and grant accessibility permissions"
fi

# starship
if [[ "$INSTALL_STARSHIP" == true ]]; then
  echo "Installing starship..."
  brew install starship

  # Add starship init to .zshrc if not already present
  if ! grep -q 'starship init zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# Starship prompt (remove this line to revert to default zsh prompt)' >>~/.zshrc
    echo 'eval "$(starship init zsh)"' >>~/.zshrc
  fi

  echo "starship installed"
fi

# fzf
if [[ "$INSTALL_FZF" == true ]]; then
  echo "Installing fzf..."
  brew install fzf

  # Add fzf shell integration to .zshrc if not already present
  if ! grep -q 'fzf --zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# fzf keybindings and completion (Ctrl+R = history, Ctrl+T = files)' >>~/.zshrc
    echo 'source <(fzf --zsh)' >>~/.zshrc
  fi

  echo "fzf installed"
fi

# zoxide
if [[ "$INSTALL_ZOXIDE" == true ]]; then
  echo "Installing zoxide..."
  brew install zoxide

  # Add zoxide init to .zshrc if not already present
  if ! grep -q 'zoxide init zsh' ~/.zshrc 2>/dev/null; then
    echo '' >>~/.zshrc
    echo '# zoxide (use z instead of cd, zi for interactive)' >>~/.zshrc
    echo 'eval "$(zoxide init zsh)"' >>~/.zshrc
  fi

  echo "zoxide installed"
fi

# ripgrep
if [[ "$INSTALL_RIPGREP" == true ]]; then
  echo "Installing ripgrep..."
  brew install ripgrep
  echo "ripgrep installed"
fi

# fd
if [[ "$INSTALL_FD" == true ]]; then
  echo "Installing fd..."
  brew install fd
  echo "fd installed"
fi

# bat
if [[ "$INSTALL_BAT" == true ]]; then
  echo "Installing bat..."
  brew install bat
  echo "bat installed"
fi

# eza
if [[ "$INSTALL_EZA" == true ]]; then
  echo "Installing eza..."
  brew install eza
  echo "eza installed"
fi

# sevenzip
if [[ "$INSTALL_SEVENZIP" == true ]]; then
  echo "Installing sevenzip..."
  brew install sevenzip
  echo "sevenzip installed"
fi

# Poppler
if [[ "$INSTALL_POPPLER" == true ]]; then
  echo "Installing Poppler..."
  brew install poppler
  echo "Poppler installed"
fi

# btop
if [[ "$INSTALL_BTOP" == true ]]; then
  echo "Installing btop..."
  brew install btop
  echo "btop installed"
fi

# htop
if [[ "$INSTALL_HTOP" == true ]]; then
  echo "Installing htop..."
  brew install htop
  echo "htop installed"
fi

# delta
if [[ "$INSTALL_DELTA" == true ]]; then
  echo "Installing delta..."
  brew install git-delta

  # Configure git to use delta as pager
  git config --global core.pager delta
  git config --global interactive.diffFilter "delta --color-only"
  git config --global delta.navigate true
  git config --global delta.side-by-side true
  git config --global delta.line-numbers true
  git config --global merge.conflictstyle diff3
  git config --global diff.colorMoved default

  echo "delta installed and configured as git pager"
fi

# borders
if [[ "$INSTALL_BORDERS" == true ]]; then
  echo "🔲 Installing borders..."
  brew tap FelixKratz/formulae
  brew install borders
  echo "✅ borders installed"
fi

# llama.cpp
if [[ "$INSTALL_LLAMACPP" == true ]]; then
  echo "🦙 Installing llama.cpp..."
  brew install llama.cpp
  echo "✅ llama.cpp installed"
fi

# glab
if [[ "$INSTALL_GLAB" == true ]]; then
  echo "Installing glab..."
  brew install glab
  echo "glab installed"
fi

# gh
if [[ "$INSTALL_GH" == true ]]; then
  echo "Installing gh..."
  brew install gh
  echo "gh installed"
fi

# rclone
if [[ "$INSTALL_RCLONE" == true ]]; then
  echo "Installing rclone..."
  brew install rclone
  echo "rclone installed"
fi

# Shottr
if [[ "$INSTALL_SHOTTR" == true ]]; then
  echo "📸 Installing Shottr..."
  brew install --cask shottr
  echo "✅ Shottr installed"
fi

# Cyberduck
if [[ "$INSTALL_CYBERDUCK" == true ]]; then
  echo "Installing Cyberduck..."
  brew install --cask cyberduck
  echo "Cyberduck installed"
fi

# Todoist
if [[ "$INSTALL_TODOIST" == true ]]; then
  echo "Installing Todoist..."
  brew install --cask todoist-app
  echo "Todoist installed"
fi

# LibreOffice
if [[ "$INSTALL_LIBREOFFICE" == true ]]; then
  echo "Installing LibreOffice..."
  brew install --cask libreoffice
  echo "LibreOffice installed"
fi

# Windows App
if [[ "$INSTALL_WINDOWS_APP" == true ]]; then
  echo "🪟 Installing Windows App..."
  brew install --cask windows-app
  echo "✅ Windows App installed"
fi

# MySQL (Server, Workbench, and Shell)
if [[ "$INSTALL_MYSQL" == true ]]; then
  echo "🗄️  Installing MySQL tools..."
  brew install mysql@8.4
  brew install --cask mysqlworkbench
  brew install --cask mysql-shell
  echo "✅ MySQL tools installed (Server 8.4, Workbench, Shell)"
  echo "📝 NOTE: Start and secure MySQL by running:"
  echo "   brew services start mysql@8.4"
  echo '   "$(brew --prefix mysql@8.4)/bin/mysql_secure_installation"'
fi

# Docker
if [[ "$INSTALL_DOCKER" == true ]]; then
  echo "🐳 Docker installation requires manual setup."
  echo "   Follow the instructions at: https://docs.docker.com/desktop/setup/install/mac-install/"
fi

# Configure macOS settings
if [[ "$MOVE_DOCK_LEFT" == true ]]; then
  echo ""
  echo "⚙️  Configuring macOS settings..."
fi

# Disable Mission Control keyboard shortcuts
if [[ "$DISABLE_MISSION_CONTROL_KEYS" == true ]]; then
  echo "Disabling Mission Control shortcuts..."
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 79 '{ enabled = 0; }'
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 80 '{ enabled = 0; }'
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 81 '{ enabled = 0; }'
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 82 '{ enabled = 0; }'
  echo "Mission Control shortcuts disabled (requires logout to take effect)"
fi

# Move Dock to left
if [[ "$MOVE_DOCK_LEFT" == true ]]; then
  echo "🪟 Moving Dock to left side..."
  defaults write com.apple.dock orientation left
  killall Dock
  echo "✅ Dock moved to left side"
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

  SHELL_FILES=(.zprofile .zshrc .tmux.conf)
  link_shell_files

  CONFIG_DIRS=(ghostty nvim btop htop aerospace)
  link_config_dirs

  # .config files that live inside runtime directories (symlink file, not dir)
  mkdir -p "$HOME/.config/karabiner"
  link_file "$SCRIPT_DIR/.config/karabiner/karabiner.json" "$HOME/.config/karabiner/karabiner.json"

  # Raycast config is not tracked here (see the Raycast stage in the next-steps
  # summary); clear the link earlier runs created.
  remove_legacy_raycast_scripts_link

  # Symlink the real vault ($OBSIDIAN_VAULT_SOURCE) to ~/src/obsidian, the stable
  # path every tool below points at.
  if [[ -z "$OBSIDIAN_VAULT_SOURCE" ]]; then
    echo "Skipping Obsidian/Claude/Codex linking -- no existing vault path provided"
    echo "  Re-run with: ./setup-macos.sh /path/to/existing/obsidian/vault"
  elif [[ ! -d "$OBSIDIAN_VAULT_SOURCE/projects" ]]; then
    echo "Error: $OBSIDIAN_VAULT_SOURCE/projects not found"
    echo "  Expected an existing Obsidian vault containing a projects/ dir."
    exit 1
  fi

  if [[ -n "$OBSIDIAN_VAULT_SOURCE" && -d "$OBSIDIAN_VAULT_SOURCE/projects" ]]; then
    link_dir "$OBSIDIAN_VAULT_SOURCE" "$HOME/src/obsidian"

    # Google Drive symlink (stable path for agents and scripts)
    if [[ -n "$GOOGLE_ACCOUNT" ]]; then
      GDRIVE_CLOUDSTORE="$HOME/Library/CloudStorage/GoogleDrive-${GOOGLE_ACCOUNT}/My Drive"
      if [[ -d "$GDRIVE_CLOUDSTORE" ]]; then
        link_dir "$GDRIVE_CLOUDSTORE" "$HOME/src/google-drive"
      else
        echo "  skip google-drive (GoogleDrive-${GOOGLE_ACCOUNT} not found in CloudStorage)"
      fi
    fi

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
  if [[ -d /Applications/Ghostty.app ]] && command -v node >/dev/null 2>&1; then
    if ! "$SCRIPT_DIR/setup-ghostty-recovery.sh"; then
      echo "Ghostty recovery needs attention. Rerun ./setup-ghostty-recovery.sh after resolving the reported prerequisite."
    fi
  fi
fi

# Configure integrations after linking so they update the shared agent configuration.
if [[ "$CONFIGURE_ZVEC_GREP" == true ]]; then
  echo "Configuring zvec-grep for Codex and Claude Code..."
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
    echo "Claude Code CLI not on PATH; rerun setup to register the Todoist MCP server"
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

# MCP Agent Mail. The upstream install.sh is not used: its installer lock
# compares a directory's identity with the same directory opened through
# /dev/fd, which reports a different device on macOS, so it always fails with
# "Another installer is running". It also rewrites every agent config it finds,
# including the vault-shared ~/.codex/config.toml. Instead, download the pinned
# release and verify its minisign-signed SHA256SUMS directly.
#
# The bearer token lives only in ~/.config/mcp-agent-mail/environment.sh (0600).
# The LaunchAgent and the shared Codex entry load it through that file and
# http-headers.sh, so neither the vault nor this repo ever holds the token.
if [[ "$INSTALL_AGENT_MAIL" == true ]]; then
  AGENT_MAIL_VERSION="v0.3.40"
  # Release signing key embedded in the upstream install.sh (signing epoch 2).
  AGENT_MAIL_MINISIGN_KEY="RWTQGPeLsnm9G7VFdFWkkcRi3wJK/PqsYxWC+oLNN74W9IjBxRU1Xu70"
  AGENT_MAIL_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  AGENT_MAIL_CONFIG="$HOME/.config/mcp-agent-mail"
  AGENT_MAIL_DATA="$HOME/.local/share/mcp-agent-mail"
  AGENT_MAIL_PLIST="$HOME/Library/LaunchAgents/com.agent-mail.plist"

  case "$(uname -m)" in
    arm64) AGENT_MAIL_TARGET="aarch64-apple-darwin" ;;
    x86_64) AGENT_MAIL_TARGET="x86_64-apple-darwin" ;;
    *) AGENT_MAIL_TARGET="" ;;
  esac

  if [[ -z "$AGENT_MAIL_TARGET" ]]; then
    echo "Unsupported architecture for MCP Agent Mail: $(uname -m)"
  else
    echo "Installing MCP Agent Mail $AGENT_MAIL_VERSION..."
    command -v minisign >/dev/null 2>&1 || brew install minisign
    AGENT_MAIL_TMP="$(mktemp -d)"
    AGENT_MAIL_ARCHIVE="mcp-agent-mail-${AGENT_MAIL_TARGET}.tar.xz"
    AGENT_MAIL_BASE="https://github.com/Dicklesworthstone/mcp_agent_mail_rust/releases/download/${AGENT_MAIL_VERSION}"
    if curl -fsSL -o "$AGENT_MAIL_TMP/$AGENT_MAIL_ARCHIVE" "$AGENT_MAIL_BASE/$AGENT_MAIL_ARCHIVE" \
      && curl -fsSL -o "$AGENT_MAIL_TMP/SHA256SUMS" "$AGENT_MAIL_BASE/SHA256SUMS" \
      && curl -fsSL -o "$AGENT_MAIL_TMP/SHA256SUMS.minisig" "$AGENT_MAIL_BASE/SHA256SUMS.minisig" \
      && minisign -Vqm "$AGENT_MAIL_TMP/SHA256SUMS" -P "$AGENT_MAIL_MINISIGN_KEY" \
      && (cd "$AGENT_MAIL_TMP" && grep " ${AGENT_MAIL_ARCHIVE}\$" SHA256SUMS | shasum -a 256 -c -) \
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

      mkdir -p "$HOME/Library/LaunchAgents"
      # Shared mailbox on another machine (see agent-mail/README.md): when the
      # user has copied its token to remote-token, run the SSH tunnel on 8765
      # instead of the local service so Claude Code and Codex both reach the
      # shared mailbox via 127.0.0.1:8765 and http-headers.sh.
      AGENT_MAIL_URL="http://127.0.0.1:8765/mcp/"
      AGENT_MAIL_HELPER="$AGENT_MAIL_CONFIG/http-headers.sh"
      if [[ -f "$AGENT_MAIL_CONFIG/remote-token" ]]; then
        chmod 600 "$AGENT_MAIL_CONFIG/remote-token"
        launchctl bootout "gui/$(id -u)/com.agent-mail" 2>/dev/null || true
        if [[ -f "$AGENT_MAIL_PLIST" ]]; then
          mv "$AGENT_MAIL_PLIST" "$AGENT_MAIL_PLIST.disabled"
        fi
        AGENT_MAIL_TUNNEL_PLIST="$HOME/Library/LaunchAgents/com.agent-mail.xps-tunnel.plist"
        launchctl bootout "gui/$(id -u)" "$AGENT_MAIL_TUNNEL_PLIST" 2>/dev/null || true
        cp "$AGENT_MAIL_SRC/launchagents/com.agent-mail.xps-tunnel.plist" "$AGENT_MAIL_TUNNEL_PLIST"
        launchctl bootstrap "gui/$(id -u)" "$AGENT_MAIL_TUNNEL_PLIST"
        echo "Agent Mail tunnel to the shared mailbox installed on 127.0.0.1:8765"
      else
        launchctl bootout "gui/$(id -u)" "$AGENT_MAIL_PLIST" 2>/dev/null || true
        cp "$AGENT_MAIL_SRC/launchagents/com.agent-mail.plist" "$AGENT_MAIL_PLIST"
        launchctl bootstrap "gui/$(id -u)" "$AGENT_MAIL_PLIST"
        echo "MCP Agent Mail installed and running on 127.0.0.1:8765"
      fi

      # Claude Code runs the helper for each connection, so ~/.claude.json
      # stores only the helper path. Codex uses the vault-shared entry in
      # codex-config.toml, which resolves the local helper from $HOME.
      # An existing entry is left unchanged.
      if command -v claude >/dev/null 2>&1; then
        if claude mcp get agent_mail &>/dev/null; then
          echo "agent_mail MCP server already registered with Claude Code"
        else
          claude mcp add-json --scope user agent_mail \
            "{\"type\":\"http\",\"url\":\"$AGENT_MAIL_URL\",\"headersHelper\":\"$AGENT_MAIL_HELPER\"}"
        fi
      fi
      # Antigravity CLI does not support headersHelper, so register-agy.sh
      # copies the Authorization header from http-headers.sh into mode-0600
      # ~/.gemini/config/mcp_config.json without exposing it on argv.
      if command -v agy >/dev/null 2>&1; then
        AGENT_MAIL_CONFIG_DIR="$AGENT_MAIL_CONFIG" AGENT_MAIL_URL="$AGENT_MAIL_URL" \
          "$AGENT_MAIL_SRC/agent-mail/register-agy.sh"
        echo "agent_mail MCP server registered with agy (mcp_config.json mode 0600)"
      fi
    else
      echo "MCP Agent Mail download or signature verification failed; nothing installed"
    fi
    rm -rf "$AGENT_MAIL_TMP"
  fi
fi

# Verify installations
echo ""
echo "🔍 Current installation status:"

command -v brew >/dev/null && echo "✅ Homebrew: $(brew --version | head -n1)"
command -v git >/dev/null && echo "✅ Git: $(git --version)"
command -v uv >/dev/null && echo "✅ uv: $(uv --version)"
command -v euporie >/dev/null && echo "✅ euporie: $(euporie --version)"
command -v git-filter-repo >/dev/null && echo "✅ git-filter-repo: $(git-filter-repo --version 2>&1 | head -n1)"
command -v git-lfs >/dev/null && echo "✅ git-lfs: $(git-lfs --version | head -n1)"
command -v tmux >/dev/null && echo "✅ tmux: $(tmux -V)"
command -v nvim >/dev/null && echo "✅ Neovim: $(nvim --version | head -n1)"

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

ls /Applications/ 2>/dev/null | grep -qi "brave" && echo "✅ Brave Browser: Installed"
ls /Applications/ 2>/dev/null | grep -qi "bambustudio" && echo "Bambu Studio: Installed"
ls /Applications/ 2>/dev/null | grep -qi "lunar" && echo "✅ Lunar: Installed"
ls /Applications/ 2>/dev/null | grep -qi "raycast" && echo "✅ Raycast: Installed"
ls /Applications/ 2>/dev/null | grep -qi "ghostty" && echo "✅ Ghostty: Installed"
ls /Applications/ 2>/dev/null | grep -qi "aerospace" && echo "✅ AeroSpace: Installed"
ls /Applications/ 2>/dev/null | grep -qi "google chrome" && echo "✅ Google Chrome: Installed"
ls /Applications/ 2>/dev/null | grep -qi "google drive" && echo "✅ Google Drive: Installed"
ls /Applications/ 2>/dev/null | grep -qi "transmission" && echo "✅ Transmission: Installed"
ls /Applications/ 2>/dev/null | grep -qi "obsidian" && echo "✅ Obsidian: Installed"
ls /Applications/ 2>/dev/null | grep -qi "whatsapp" && echo "✅ WhatsApp: Installed"
ls /Applications/ 2>/dev/null | grep -qi "spotify" && echo "✅ Spotify: Installed"
ls /Applications/ 2>/dev/null | grep -qi "logioptionsplus" && echo "✅ Logi Options+: Installed"
ls /Applications/ 2>/dev/null | grep -qi "chatgpt" && echo "✅ ChatGPT: Installed"
ls /Applications/ 2>/dev/null | grep -qi "claude" && echo "✅ Claude Desktop: Installed"
command -v adb >/dev/null && echo "✅ Android Platform Tools (ADB): $(adb --version | head -n1)"
command -v scrcpy >/dev/null && echo "✅ scrcpy: $(scrcpy --version 2>&1 | head -n1)"
command -v starship >/dev/null && echo "starship: $(starship --version | head -n1)"
command -v fzf >/dev/null && echo "fzf: $(fzf --version | head -n1)"
command -v zoxide >/dev/null && echo "zoxide: $(zoxide --version | head -n1)"
command -v rg >/dev/null && echo "ripgrep: $(rg --version | head -n1)"
command -v bat >/dev/null && echo "bat: $(bat --version | head -n1)"
command -v eza >/dev/null && echo "eza: $(eza --version | head -n1)"
command -v 7zz >/dev/null && echo "sevenzip: $(7zz 2>/dev/null | grep -m1 -i '7-zip')"
command -v pdftotext >/dev/null && echo "Poppler: $(pdftotext -v 2>&1 | head -n1)"
command -v delta >/dev/null && echo "delta: $(delta --version | head -n1)"
command -v btop >/dev/null && echo "btop: $(btop --version | head -n1)"
command -v htop >/dev/null && echo "htop: $(htop --version | head -n1)"
command -v borders >/dev/null && echo "borders: Installed"
command -v llama-cli >/dev/null && echo "✅ llama.cpp: Installed"
command -v glab >/dev/null && echo "glab: $(glab --version 2>&1 | head -n1)"
command -v gh >/dev/null && echo "gh: $(gh --version 2>&1 | head -n1)"
command -v rclone >/dev/null && echo "rclone: $(rclone --version | head -n1)"
ls /Applications/ 2>/dev/null | grep -qi "shottr" && echo "✅ Shottr: Installed"
ls /Applications/ 2>/dev/null | grep -qi "cyberduck" && echo "Cyberduck: Installed"
ls /Applications/ 2>/dev/null | grep -qi "todoist" && echo "Todoist: Installed"
ls /Applications/ 2>/dev/null | grep -qi "libreoffice" && echo "LibreOffice: Installed"
ls /Applications/ 2>/dev/null | grep -qi "windows app" && echo "✅ Windows App: Installed"
command -v mysql >/dev/null && echo "✅ MySQL: $(mysql --version)"
ls /Applications/ 2>/dev/null | grep -qi "mysqlworkbench" && echo "✅ MySQL Workbench: Installed"
command -v mysqlsh >/dev/null && echo "✅ MySQL Shell: $(mysqlsh --version 2>&1 | head -n1)"
ls /Applications/ 2>/dev/null | grep -qi "visual studio code" && echo "✅ VS Code: Installed"
command -v code >/dev/null && echo "✅ VS Code CLI: Available"
command -v docker >/dev/null && echo "✅ Docker: $(docker --version)"

echo ""
echo "🎉 macOS setup complete!"
echo ""
echo "📝 Next steps:"
echo "1. Restart your terminal or run 'source ~/.zshrc' to reload your shell"
echo "2. Configure git if not already done:"
echo "   git config --global user.name 'Your Name'"
echo "   git config --global user.email 'your.email@example.com'"
if [[ "$INSTALL_MYSQL" == true ]]; then
  echo "3. Start and secure MySQL:"
  echo "   brew services start mysql@8.4"
  echo '   "$(brew --prefix mysql@8.4)/bin/mysql_secure_installation"'
  echo "4. Open VS Code and install your preferred extensions"
else
  echo "3. Open VS Code and install your preferred extensions"
fi
# Raycast stage. Its real config -- hotkeys, aliases, quicklinks, snippets,
# extension preferences, registered script directories -- lives in SQLite
# databases under ~/Library/Application Support/com.raycast.macos/, not in any
# file this repo could track. The only supported way to move it between Macs is
# Raycast's own export/import, so print the steps rather than pretend to automate.
#
# The Cmd+Space step is deliberately OUTSIDE the INSTALL_RAYCAST gate. It used to
# print only on a fresh install, so anyone importing config onto an already
# installed Raycast never saw it and was left with Spotlight silently winning the
# hotkey. It applies to every Mac with Raycast on it, however Raycast got there.
if ls /Applications/ 2>/dev/null | grep -qi "raycast"; then
  echo ""
  echo "Raycast: settings are NOT managed by this repo -- move them by hand."
  echo ""
  echo "  Carrying config over from another Mac:"
  echo "    1. On THIS Mac, run the Raycast command 'Export Settings & Data'"
  echo "       first, as a rollback point. Import replaces local settings"
  echo "       rather than merging them."
  echo "    2. On the SOURCE Mac, run 'Export Settings & Data' to write a"
  echo "       .rayconfig file."
  echo "    3. Copy the .rayconfig across (AirDrop is easiest). Keep it private"
  echo "       and never commit it -- it can carry extension API tokens."
  echo "    4. On THIS Mac, run 'Import Settings & Data' and select the file."
  echo ""
  echo "  Script commands are not included in a .rayconfig -- only the directory"
  echo "  paths are. Copy any script files across separately, then re-add the"
  echo "  directory in Settings -> Extensions -> Script Commands."
  echo ""
  echo "  Making Cmd+Space open Raycast (needed on every Mac, imported or not):"
  echo "    1. System Settings -> Keyboard -> Keyboard Shortcuts -> Spotlight"
  echo "       -> untick 'Show Spotlight search'."
  echo "    2. Raycast Settings -> General -> Raycast Hotkey -> press Cmd+Space."
  echo "    Order matters. Raycast cannot take a hotkey macOS still owns, and the"
  echo "    binding fails silently rather than warning you. An imported config"
  echo "    usually already carries Cmd+Space from the source Mac, in which case"
  echo "    step 1 on its own is enough."
  echo ""
  echo "  On Raycast Pro, Settings -> Cloud Sync keeps both Macs in step and"
  echo "  makes the export/import steps above unnecessary. It does NOT cover the"
  echo "  Cmd+Space step -- that is macOS state, not Raycast state."
fi

echo ""
echo "To refresh symlinks later without re-running this script:"
echo "   ./setup-symlinks.sh"
