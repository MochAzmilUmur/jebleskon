#!/usr/bin/env bash
# Jebleskon installer for Linux
# Supports: Debian/Ubuntu/Mint, Fedora/RHEL, Arch/Manjaro
# File managers: KDE Dolphin, GNOME Nautilus, Nemo, Thunar
#
# Usage:
#   ./install.sh             — install
#   ./install.sh --skip-deps — install without Ghostscript/LibreOffice
#   ./install.sh --uninstall — remove
set -uo pipefail
# Note: -e is intentionally omitted. Each critical step uses explicit error
# handling so that optional steps (kbuildsycoca, update-desktop-database, etc.)
# do not abort the whole installer.

BINARY_NAME="jebleskon"
INSTALL_DIR="$HOME/.local/bin"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${CYAN}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
die()     { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# ── Detect package manager ────────────────────────────────────────────────────
detect_pm() {
    if   command -v apt-get &>/dev/null; then echo apt
    elif command -v dnf     &>/dev/null; then echo dnf
    elif command -v pacman  &>/dev/null; then echo pacman
    else echo unknown
    fi
}

install_pkg() {
    local pm="$1"; shift
    case "$pm" in
        apt)    sudo apt-get install -y "$@" || die "apt-get install gagal." ;;
        dnf)    sudo dnf install -y "$@"     || die "dnf install gagal." ;;
        pacman) sudo pacman -S --needed --noconfirm "$@" || die "pacman install gagal." ;;
    esac
}

# ── Check / install Go ────────────────────────────────────────────────────────
# go.mod (and pdfcpu) require Go >= 1.26. Distro packages are often older
# (e.g. apt golang), so when the system Go is missing or too old we download
# the official toolchain into a user-local directory. No sudo, and the system
# Go is left untouched.
GO_MIN_MINOR=26
GO_VER="1.26.0"
GO_LOCAL_DIR="$HOME/.local/share/jebleskon/go"

go_ok() {
    command -v go &>/dev/null || return 1
    local ver major minor
    ver=$(go version 2>/dev/null | awk '{print $3}' | sed 's/go//')
    IFS='.' read -r major minor _ <<< "$ver"
    [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] || return 1
    (( major > 1 || (major == 1 && minor >= GO_MIN_MINOR) ))
}

ensure_go() {
    if go_ok; then
        success "Go $(go version | awk '{print $3}') sudah terpasang."
        return
    fi
    if command -v go &>/dev/null; then
        warn "Go $(go version | awk '{print $3}') terlalu lama, butuh >= 1.$GO_MIN_MINOR."
    else
        info "Go tidak ditemukan."
    fi

    local arch
    case "$(uname -m)" in
        x86_64)        arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv6l|armv7l) arch="armv6l" ;;
        *) die "Arsitektur $(uname -m) tidak didukung installer otomatis. Pasang Go >= 1.$GO_MIN_MINOR dari https://go.dev/dl/ lalu jalankan ulang." ;;
    esac

    local tar="go${GO_VER}.linux-${arch}.tar.gz"
    local tmp; tmp=$(mktemp -d) || die "Gagal membuat folder sementara."
    info "Mengunduh Go $GO_VER dari go.dev..."
    if command -v curl &>/dev/null; then
        curl -fsSL "https://go.dev/dl/$tar" -o "$tmp/$tar" || die "Gagal mengunduh Go. Periksa koneksi internet."
    elif command -v wget &>/dev/null; then
        wget -q "https://go.dev/dl/$tar" -O "$tmp/$tar" || die "Gagal mengunduh Go. Periksa koneksi internet."
    else
        die "curl/wget tidak ditemukan. Pasang salah satunya, atau pasang Go >= 1.$GO_MIN_MINOR manual dari https://go.dev/dl/"
    fi

    mkdir -p "$(dirname "$GO_LOCAL_DIR")"
    rm -rf "$GO_LOCAL_DIR"
    mkdir -p "$GO_LOCAL_DIR"
    tar -C "$GO_LOCAL_DIR" --strip-components=1 -xzf "$tmp/$tar" || die "Gagal mengekstrak Go."
    rm -rf "$tmp"
    export PATH="$GO_LOCAL_DIR/bin:$PATH"

    go_ok || die "Go $GO_VER terpasang di $GO_LOCAL_DIR tapi tidak bisa dijalankan."
    success "Go $GO_VER terpasang di $GO_LOCAL_DIR (khusus untuk build Jebleskon)."
}

# ── Install external deps (optional) ─────────────────────────────────────────
install_deps() {
    local pm="$1"
    [[ "$pm" == "unknown" ]] && { warn "Package manager tidak dikenal, lewati instalasi dependensi."; return; }

    echo ""
    echo "Dependensi opsional:"
    echo "  • Ghostscript  — untuk aksi 'Compress PDF'"
    echo "  • LibreOffice  — untuk aksi 'Convert to PDF/DOCX'"
    echo ""
    local ans="y"
    read -rp "Pasang Ghostscript dan LibreOffice sekarang? [Y/n] " ans </dev/tty || ans="y"
    ans="${ans:-y}"
    [[ "${ans,,}" == "n" ]] && { warn "Dilewati. Pasang manual jika diperlukan."; return; }

    info "Memasang Ghostscript dan LibreOffice..."
    case "$pm" in
        apt)    install_pkg apt ghostscript libreoffice ;;
        dnf)    install_pkg dnf ghostscript libreoffice ;;
        pacman) install_pkg pacman ghostscript libreoffice-fresh ;;
    esac
    success "Dependensi terpasang."
}

# ── Build binary ──────────────────────────────────────────────────────────────
build_binary() {
    info "Mengunduh modul Go..."
    (cd "$SCRIPT_DIR" && go mod download) || die "go mod download gagal."
    info "Membangun binary jebleskon..."
    (cd "$SCRIPT_DIR" && go build -trimpath -ldflags "-s -w" -o "$SCRIPT_DIR/$BINARY_NAME" ./cmd/jebleskon) \
        || die "go build gagal. Pastikan Go >= 1.$GO_MIN_MINOR terpasang dan koneksi internet tersedia."
    # Smoke test: never install a binary that cannot even start on this machine.
    "$SCRIPT_DIR/$BINARY_NAME" --version >/dev/null \
        || die "Binary terbangun tapi gagal dijalankan di mesin ini."
    success "Binary berhasil dibangun dan lolos smoke test."
}

# ── Install binary to PATH ────────────────────────────────────────────────────
install_binary() {
    mkdir -p "$INSTALL_DIR"
    cp "$SCRIPT_DIR/$BINARY_NAME" "$INSTALL_DIR/$BINARY_NAME" || die "Gagal menyalin binary."
    chmod +x "$INSTALL_DIR/$BINARY_NAME"

    for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
        [[ -f "$rc" ]] || continue
        grep -qF "$INSTALL_DIR" "$rc" && continue
        echo "export PATH=\"$INSTALL_DIR:\$PATH\"" >> "$rc"
        info "PATH diperbarui di $rc"
    done
    export PATH="$INSTALL_DIR:$PATH"
    "$INSTALL_DIR/$BINARY_NAME" --version >/dev/null \
        || die "Binary terpasang di $INSTALL_DIR tapi gagal dijalankan."
    success "Binary dipasang di $INSTALL_DIR/$BINARY_NAME"
}

# ── Detect file manager ───────────────────────────────────────────────────────
detect_fm() {
    for fm in dolphin nautilus nemo thunar; do
        pgrep -x "$fm" &>/dev/null && { echo "$fm"; return; }
    done
    for fm in dolphin nautilus nemo thunar; do
        command -v "$fm" &>/dev/null && { echo "$fm"; return; }
    done
    echo "unknown"
}

# ── Install KDE Dolphin service menu ─────────────────────────────────────────
install_dolphin() {
    local dest_dir="$HOME/.local/share/kio/servicemenus"
    if command -v kbuildsycoca6 &>/dev/null; then
        dest_dir="$HOME/.local/share/kio/servicemenus"
    elif command -v kbuildsycoca5 &>/dev/null; then
        dest_dir="$HOME/.local/share/kservices5/ServiceMenus"
    fi
    mkdir -p "$dest_dir"
    cp "$SCRIPT_DIR/os-integrator/linux/dolphin.desktop" "$dest_dir/jebleskon.desktop" \
        || die "Gagal menyalin dolphin.desktop."
    chmod +x "$dest_dir/jebleskon.desktop"

    if command -v kbuildsycoca6 &>/dev/null; then
        kbuildsycoca6 --noincremental 2>/dev/null || true
    elif command -v kbuildsycoca5 &>/dev/null; then
        kbuildsycoca5 --noincremental 2>/dev/null || true
    fi
    success "Menu konteks Dolphin terpasang di $dest_dir"
    warn "Restart Dolphin agar menu muncul."
}

# ── Install Nautilus scripts ──────────────────────────────────────────────────
install_nautilus() {
    local scripts_dir="$HOME/.local/share/nautilus/scripts"
    mkdir -p "$scripts_dir"
    cp "$SCRIPT_DIR/os-integrator/linux/nautilus-scripts/"* "$scripts_dir/" \
        || die "Gagal menyalin skrip Nautilus."
    chmod +x "$scripts_dir"/Jebleskon*
    success "Skrip Nautilus terpasang di $scripts_dir"
    info "Klik kanan file → Scripts → Jebleskon ..."
}

# ── Install Nemo scripts ──────────────────────────────────────────────────────
install_nemo() {
    local scripts_dir="$HOME/.local/share/nemo/scripts"
    mkdir -p "$scripts_dir"
    cp "$SCRIPT_DIR/os-integrator/linux/nautilus-scripts/"* "$scripts_dir/" \
        || die "Gagal menyalin skrip Nemo."
    chmod +x "$scripts_dir"/Jebleskon*
    success "Skrip Nemo terpasang di $scripts_dir"
}

# ── Install Thunar custom actions ─────────────────────────────────────────────
install_thunar() {
    local conf="$HOME/.config/Thunar/uca.xml"
    if [[ ! -f "$conf" ]]; then
        mkdir -p "$(dirname "$conf")"
        printf '<?xml version="1.0" encoding="UTF-8"?>\n<actions>\n</actions>\n' > "$conf"
    fi

    if grep -q "jebleskon-" "$conf" 2>/dev/null; then
        warn "Thunar custom actions sudah ada, dilewati."
        return
    fi

    local snippet_file="$SCRIPT_DIR/os-integrator/linux/thunar-uca.xml"
    if [[ ! -f "$snippet_file" ]]; then
        warn "thunar-uca.xml tidak ditemukan, lewati integrasi Thunar."
        return
    fi

    local block; block=$(cat "$snippet_file")
    # Gunakan python3 untuk XML injection yang aman (menghindari masalah karakter khusus di sed)
    python3 - "$conf" "$snippet_file" <<'PYEOF'
import sys, xml.etree.ElementTree as ET
conf, snippet = sys.argv[1], sys.argv[2]
tree = ET.parse(conf)
root = tree.getroot()
snip = ET.parse(snippet).getroot() if ET.parse(snippet).getroot().tag == 'actions' else None
with open(snippet) as f:
    raw = f.read()
# Inject raw snippet before </actions>
with open(conf) as f:
    content = f.read()
content = content.replace('</actions>', raw + '\n</actions>')
with open(conf, 'w') as f:
    f.write(content)
PYEOF
    success "Custom actions Thunar terpasang."
    info "Restart Thunar: thunar -q && thunar"
}

# ── Generic .desktop entry ────────────────────────────────────────────────────
install_desktop_entry() {
    local apps_dir="$HOME/.local/share/applications"
    mkdir -p "$apps_dir"
    cat > "$apps_dir/jebleskon.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Jebleskon
Comment=PDF & document tools
Exec=$INSTALL_DIR/$BINARY_NAME %F
Icon=application-pdf
Categories=Utility;
NoDisplay=true
MimeType=application/pdf;image/jpeg;image/png;application/msword;application/vnd.openxmlformats-officedocument.wordprocessingml.document;
EOF
    update-desktop-database "$apps_dir" 2>/dev/null || true
}

# ── Uninstall ─────────────────────────────────────────────────────────────────
uninstall() {
    info "Menghapus Jebleskon..."
    rm -f "$INSTALL_DIR/$BINARY_NAME"
    rm -f "$HOME/.local/share/kio/servicemenus/jebleskon.desktop"
    rm -f "$HOME/.local/share/kservices5/ServiceMenus/jebleskon.desktop"
    rm -f "$HOME/.local/share/nautilus/scripts/Jebleskon"*
    rm -f "$HOME/.local/share/nemo/scripts/Jebleskon"*
    rm -f "$HOME/.local/share/applications/jebleskon.desktop"

    if [[ -f "$HOME/.config/Thunar/uca.xml" ]]; then
        python3 -c "
import xml.etree.ElementTree as ET
tree = ET.parse('$HOME/.config/Thunar/uca.xml')
root = tree.getroot()
for a in list(root.findall('action')):
    if (a.findtext('unique-id') or '').startswith('jebleskon-'):
        root.remove(a)
tree.write('$HOME/.config/Thunar/uca.xml', xml_declaration=True, encoding='UTF-8')
" 2>/dev/null || warn "Tidak bisa membersihkan uca.xml Thunar, hapus manual."
    fi

    kbuildsycoca6 --noincremental 2>/dev/null || true
    kbuildsycoca5 --noincremental 2>/dev/null || true
    success "Jebleskon berhasil dihapus."
    exit 0
}

# ── Main ──────────────────────────────────────────────────────────────────────
main() {
    echo ""
    echo -e "${CYAN}╔══════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║        Jebleskon Installer           ║${NC}"
    echo -e "${CYAN}╚══════════════════════════════════════╝${NC}"
    echo ""

    local pm; pm=$(detect_pm)
    info "Package manager terdeteksi: ${pm}"

    ensure_go
    if [[ "${SKIP_DEPS:-0}" == "1" ]]; then
        warn "Dependensi opsional dilewati (--skip-deps)."
    else
        install_deps "$pm"
    fi
    build_binary
    install_binary

    local fm; fm=$(detect_fm)
    info "File manager terdeteksi: ${fm}"

    case "$fm" in
        dolphin)
            install_dolphin
            ;;
        nautilus)
            install_nautilus
            install_desktop_entry
            ;;
        nemo)
            install_nemo
            install_desktop_entry
            ;;
        thunar)
            install_thunar
            install_desktop_entry
            ;;
        *)
            warn "File manager tidak dikenal. Memasang untuk semua yang tersedia..."
            command -v dolphin  &>/dev/null && install_dolphin  || true
            command -v nautilus &>/dev/null && install_nautilus || true
            command -v nemo     &>/dev/null && install_nemo     || true
            command -v thunar   &>/dev/null && install_thunar   || true
            install_desktop_entry
            ;;
    esac

    echo ""
    echo -e "${GREEN}╔══════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║  Instalasi selesai!                                  ║${NC}"
    echo -e "${GREEN}║  Klik kanan file PDF/gambar/dokumen untuk memulai.   ║${NC}"
    echo -e "${GREEN}╚══════════════════════════════════════════════════════╝${NC}"
    echo ""
    warn "Buka terminal baru atau jalankan: source ~/.bashrc"
    warn "Jika menu konteks belum muncul, logout dan login kembali."
}

SKIP_DEPS=0
for arg in "$@"; do
    [[ "$arg" == "--uninstall" ]] && uninstall
    [[ "$arg" == "--skip-deps" ]] && SKIP_DEPS=1
done

main "$@"
