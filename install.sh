#!/bin/bash
# local-cote-setup (macOS): Ollama, gpt-oss 모델, final_exam 폴더를 설치하고 제거한다.
#
#   설치: curl -fsSL https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.sh | bash
#   제거: curl -fsSL https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.sh | bash -s -- uninstall
#
# 옵션: --dir 경로  --yes(묻지 않고 기본값)  --skip-ollama  --skip-model  --skip-python  --skip-check  --dry-run(실행하지 않고 보여 주기)
set -euo pipefail

BASE_URL="${COTE_BASE_URL:-https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main}"
MODEL="gpt-oss:20b"
OLLAMA_APP="/Applications/Ollama.app"
FILES="prompts/solve.py prompts/system_v5.txt prompts/output_rules.txt"

ACTION="install"
INSTALL_DIR="${COTE_DIR:-$HOME/final_exam}"
ASSUME_YES="${COTE_YES:-0}"
SKIP_OLLAMA="${COTE_SKIP_OLLAMA:-0}"
SKIP_MODEL="${COTE_SKIP_MODEL:-0}"
SKIP_PYTHON="${COTE_SKIP_PYTHON:-0}"
SKIP_CHECK="${COTE_SKIP_CHECK:-0}"
DRY_RUN="${COTE_DRY_RUN:-0}"

INSTALLED_OLLAMA=0
INSTALLED_PYTHON=0
INSTALLED_MODEL=0
OLLAMA="ollama"

say() { printf '%s\n' "$*"; }
step() { printf '\n[%s] %s\n' "$1" "$2"; }
die() { printf '오류: %s\n' "$*" >&2; exit 1; }

# 실행하지 않고 보기만 하는 모드(--dry-run)를 지원하는 실행 함수
run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '  (dry-run) %s\n' "$*"
  else
    "$@"
  fi
}

usage() {
  say "사용법: install.sh [install|uninstall] [옵션]"
  say "  --dir 경로      설치 폴더 (기본: ~/final_exam)"
  say "  --yes           묻지 않고 기본값으로 진행"
  say "  --skip-ollama   Ollama 설치를 건너뜀"
  say "  --skip-model    모델 내려받기를 건너뜀"
  say "  --skip-python   Python 확인을 건너뜀"
  say "  --skip-check    사양 검사를 건너뜀 (메모리나 디스크가 부족해도 계속)"
  say "  --dry-run       실행하지 않고 할 일만 보여 줌"
}

# curl ... | bash 로 실행되면 표준 입력이 스크립트라서, 질문은 터미널(/dev/tty)에서 받는다
HAVE_TTY=0
if [ -t 0 ]; then
  HAVE_TTY=1
elif ( : </dev/tty ) 2>/dev/null; then
  HAVE_TTY=2
fi

# ask "질문" y|n  → 예이면 0. --yes 이거나 터미널이 없으면 기본값을 따른다.
ask() {
  local question="$1" default="$2" answer=""
  if [ "$ASSUME_YES" = "1" ] || [ "$HAVE_TTY" = "0" ]; then
    if [ "$default" = "y" ]; then return 0; else return 1; fi
  fi
  if [ "$HAVE_TTY" = "1" ]; then
    read -r -p "$question " answer || answer=""
  else
    printf '%s ' "$question" >/dev/tty
    read -r answer </dev/tty || answer=""
  fi
  answer="${answer:-$default}"
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    install | uninstall) ACTION="$1" ;;
    --uninstall) ACTION="uninstall" ;;
    --dir) shift; INSTALL_DIR="${1:?--dir 뒤에 폴더 경로가 필요합니다}" ;;
    --yes | -y) ASSUME_YES=1 ;;
    --skip-ollama) SKIP_OLLAMA=1 ;;
    --skip-model) SKIP_MODEL=1 ;;
    --skip-python) SKIP_PYTHON=1 ;;
    --skip-check) SKIP_CHECK=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h | --help) usage; exit 0 ;;
    *) die "알 수 없는 옵션: $1" ;;
  esac
  shift
done

MANIFEST="$INSTALL_DIR/.cote-install"

[ "$(uname -s)" = "Darwin" ] || die "이 스크립트는 macOS용입니다. Windows는 install.ps1을 사용하세요."

# 설치 기록에서 "내가 설치한 것인가"를 읽는다 (재설치해도 기록이 유지되도록)
manifest_flag() {
  [ -f "$MANIFEST" ] && grep -q "^$1=1$" "$MANIFEST"
}

find_ollama() {
  if command -v ollama >/dev/null 2>&1; then
    command -v ollama
  elif [ -x "$OLLAMA_APP/Contents/Resources/ollama" ]; then
    printf '%s\n' "$OLLAMA_APP/Contents/Resources/ollama"
  else
    return 1
  fi
}

server_up() {
  curl -fsS -m 3 http://localhost:11434 >/dev/null 2>&1
}

model_present() {
  "$OLLAMA" list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -qx "$MODEL"
}

python_ok() {
  python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1
}

# ---------------------------------------------------------------- 설치

check_spec() {
  step 1 "사양 검사"
  if [ "$SKIP_CHECK" = "1" ]; then say "건너뜀 (--skip-check)"; return 0; fi
  local memory_gb disk_gb
  memory_gb=$(($(sysctl -n hw.memsize) / 1073741824))
  disk_gb=$(df -Pk "$HOME" | awk 'NR == 2 {print int($4 / 1048576)}')
  say "메모리 ${memory_gb}GB, 디스크 여유 ${disk_gb}GB (권장: 메모리 16GB 이상, 디스크 20GB 이상)"
  if [ "$memory_gb" -lt 16 ] || [ "$disk_gb" -lt 20 ]; then
    say "사양이 권장보다 낮습니다. 모델이 매우 느리거나 실행되지 않을 수 있습니다."
    ask "그래도 계속할까요? [y/N]" n || die "설치를 중단했습니다."
  fi
}

install_ollama() {
  step 2 "Ollama"
  if [ "$SKIP_OLLAMA" = "1" ]; then
    OLLAMA="$(find_ollama || printf 'ollama')"
    say "건너뜀 (--skip-ollama)"
    return 0
  fi
  if OLLAMA="$(find_ollama)"; then
    say "이미 설치되어 있습니다: $OLLAMA"
  else
    say "Ollama를 설치합니다 (공식 스크립트, 관리자 비밀번호를 물을 수 있습니다)"
    run bash -c 'curl -fsSL https://ollama.com/install.sh | sh'
    INSTALLED_OLLAMA=1
    OLLAMA="$(find_ollama || printf 'ollama')"
  fi
  if ! server_up; then
    say "Ollama 서버를 시작합니다"
    run open -a Ollama
    if [ "$DRY_RUN" != "1" ]; then
      local waited=0
      while ! server_up; do
        waited=$((waited + 1))
        [ "$waited" -le 30 ] || die "Ollama 서버가 시작되지 않았습니다. Ollama 앱을 직접 실행한 뒤 다시 시도하세요."
        sleep 1
      done
    fi
  fi
  say "Ollama 서버 준비 완료"
}

install_python() {
  step 3 "Python"
  if [ "$SKIP_PYTHON" = "1" ]; then say "건너뜀 (--skip-python)"; return 0; fi
  if python_ok; then
    say "이미 설치되어 있습니다: $(python3 --version)"
    return 0
  fi
  if command -v brew >/dev/null 2>&1; then
    say "Homebrew로 Python을 설치합니다"
    run brew install python
    INSTALLED_PYTHON=1
  elif [ "$DRY_RUN" = "1" ]; then
    say "  (dry-run) xcode-select --install"
  else
    xcode-select --install || true
    die "Python이 없어 Command Line Tools 설치를 시작했습니다. 설치 창이 끝나면 같은 명령을 다시 실행해 주세요."
  fi
}

install_model() {
  step 4 "모델 $MODEL"
  if [ "$SKIP_MODEL" = "1" ]; then say "건너뜀 (--skip-model)"; return 0; fi
  if model_present; then
    say "이미 내려받았습니다"
    return 0
  fi
  say "모델을 내려받습니다 (약 13GB, 시간이 걸립니다)"
  run "$OLLAMA" pull "$MODEL"
  INSTALLED_MODEL=1
}

fetch_file() {
  local relative="$1" target="$INSTALL_DIR/$1" temporary
  if [ "$DRY_RUN" = "1" ]; then
    say "  (dry-run) $BASE_URL/final_exam/$relative → $target"
    return 0
  fi
  temporary="$(mktemp)"
  curl -fsSL "$BASE_URL/final_exam/$relative" -o "$temporary" || die "내려받지 못했습니다: $BASE_URL/final_exam/$relative"
  if [ -f "$target" ] && ! cmp -s "$temporary" "$target"; then
    mv "$target" "$target.bak"
    say "기존 $relative 는 $relative.bak 으로 보관했습니다"
  fi
  cp "$temporary" "$target"
  rm -f "$temporary"
}

install_files() {
  step 5 "파일과 폴더: $INSTALL_DIR"
  local relative
  for folder in prompts problems answers; do
    run mkdir -p "$INSTALL_DIR/$folder"
  done
  for relative in $FILES; do
    fetch_file "$relative"
  done
}

write_manifest() {
  [ "$DRY_RUN" = "1" ] && return 0
  local ollama_flag=0 python_flag=0 model_flag=0
  if manifest_flag ollama_by_us || [ "$INSTALLED_OLLAMA" = "1" ]; then ollama_flag=1; fi
  if manifest_flag python_by_us || [ "$INSTALLED_PYTHON" = "1" ]; then python_flag=1; fi
  if manifest_flag model_by_us || [ "$INSTALLED_MODEL" = "1" ]; then model_flag=1; fi
  {
    printf 'ollama_by_us=%s\n' "$ollama_flag"
    printf 'python_by_us=%s\n' "$python_flag"
    printf 'model_by_us=%s\n' "$model_flag"
  } >"$MANIFEST"
}

do_install() {
  check_spec
  install_ollama
  install_python
  install_model
  install_files
  write_manifest
  step 6 "완료"
  say "1) $INSTALL_DIR/problems/ 에 문제를 problem1.txt 처럼 저장합니다"
  say "2) python3 $INSTALL_DIR/prompts/solve.py 를 실행합니다"
}

# ---------------------------------------------------------------- 제거

guard_dir() {
  case "$INSTALL_DIR" in
    "" | "/" | "$HOME" | "$HOME/") die "안전하지 않은 폴더입니다: $INSTALL_DIR" ;;
  esac
  [ -d "$INSTALL_DIR" ] || die "설치 폴더가 없습니다: $INSTALL_DIR"
}

remove_ollama_app() {
  run osascript -e 'tell application "Ollama" to quit' || true
  run rm -rf "$OLLAMA_APP"
  local link="/usr/local/bin/ollama"
  if [ -L "$link" ] && readlink "$link" | grep -q "Ollama.app"; then
    run rm -f "$link" || run sudo rm -f "$link"
  fi
  say "모델 폴더 ~/.ollama 는 남아 있습니다. 필요하면 직접 삭제하세요."
}

do_uninstall() {
  guard_dir
  local relative model_default=n
  step 1 "프로그램 파일 (solve.py, 규칙 파일)"
  if ask "삭제할까요? [Y/n]" y; then
    for relative in $FILES; do
      run rm -f "$INSTALL_DIR/$relative" "$INSTALL_DIR/$relative.bak"
    done
    run rmdir "$INSTALL_DIR/prompts" 2>/dev/null || true
  fi

  step 2 "내가 만든 문제와 풀이 (problems, answers)"
  if ask "이 폴더도 삭제할까요? 지우면 되돌릴 수 없습니다. [y/N]" n; then
    run rm -rf "$INSTALL_DIR/problems" "$INSTALL_DIR/answers"
  else
    say "그대로 둡니다"
  fi

  step 3 "모델 $MODEL"
  if OLLAMA="$(find_ollama)" && { [ "$DRY_RUN" = "1" ] || model_present; }; then
    if manifest_flag model_by_us; then model_default=y; fi
    if ask "모델(약 13GB)을 삭제할까요? [$([ "$model_default" = y ] && echo 'Y/n' || echo 'y/N')]" "$model_default"; then
      run "$OLLAMA" rm "$MODEL"
    fi
  else
    say "삭제할 모델이 없습니다"
  fi

  step 4 "Ollama 앱"
  if manifest_flag ollama_by_us; then
    if ask "이 설치가 설치한 Ollama 앱을 삭제할까요? 다른 용도로 쓰고 있다면 N을 권장합니다. [y/N]" n; then
      remove_ollama_app
    fi
  else
    say "이 설치 도구가 설치한 것이 아니어서 그대로 둡니다"
  fi

  if manifest_flag python_by_us; then
    say "Python은 지우지 않습니다. 필요하면 'brew uninstall python'을 직접 실행하세요."
  fi
  run rm -f "$MANIFEST"
  run rmdir "$INSTALL_DIR" 2>/dev/null || true
  say "제거를 마쳤습니다"
}

if [ "$ACTION" = "uninstall" ]; then
  do_uninstall
else
  do_install
fi
