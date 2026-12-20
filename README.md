# local-cote-setup

Ollama와 `gpt-oss:20b` 모델로, 인터넷 없이 C 코딩테스트 문제를 풀어 주는 환경을 한 줄로 설치하고 제거합니다. (macOS, Windows)

## 준비물
- 메모리 16GB 이상, 디스크 여유 20GB 이상 (모델 약 13GB)
- 설치할 때만 인터넷이 필요합니다. 설치 후에는 오프라인으로 동작합니다.
- C 컴파일러 (`clang` 또는 `gcc`)는 미리 설치되어 있어야 합니다.

## 설치

### macOS (터미널)
```bash
curl -fsSL https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.sh | bash
```

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.ps1 | iex
```

설치하면 다음이 준비됩니다. 이미 있는 것은 건너뜁니다.

| 순서 | 내용 |
|---|---|
| 1 | 사양 검사 (부족하면 계속할지 물음) |
| 2 | Ollama 설치와 실행 |
| 3 | Python 3.8 이상 |
| 4 | 모델 `gpt-oss:20b` 내려받기 |
| 5 | `final_exam` 폴더 (`prompts`, `problems`, `answers`) |

## 설치 위치
| OS | 기본 위치 |
|---|---|
| macOS | `~/final_exam` |
| Windows | `%USERPROFILE%\final_exam` |

위치를 바꾸려면 macOS는 `--dir 경로`, Windows는 `$env:COTE_DIR = "경로"`를 설치 명령 앞에 지정합니다.

## 사용
1. `problems` 폴더에 문제를 `problem1.txt`처럼 저장합니다. 파일 이름은 영문, 숫자, `_`, `-`만 쓸 수 있습니다.
2. 풀이를 실행합니다.

macOS
```bash
python3 ~/final_exam/prompts/solve.py
```

Windows
```powershell
python $env:USERPROFILE\final_exam\prompts\solve.py
```

3. `answers/problem1.c`가 만들어지고, 컴파일 결과와 실행 결과가 출력됩니다.

이미 푼 문제를 다시 풀려면 파일 이름을 붙입니다. `answers/problem1_2.c`로 저장되며 기존 파일은 덮어쓰지 않습니다.

```bash
python3 ~/final_exam/prompts/solve.py problem1
```

## 제거

### macOS (터미널)
```bash
curl -fsSL https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.sh | bash -s -- uninstall
```

### Windows (PowerShell)
```powershell
$env:COTE_ACTION = "uninstall"; irm https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.ps1 | iex
```

항목마다 삭제할지 묻고, 기본값은 다음과 같습니다.

| 항목 | 기본 |
|---|---|
| `prompts` (solve.py, 규칙 파일) | 삭제 |
| `problems`, `answers` (내가 만든 문제와 풀이) | **보존** |
| `gpt-oss:20b` 모델 | 이 설치가 내려받은 경우만 삭제 |
| Ollama 앱 | **보존** |
| Python | 지우지 않음 |

## 옵션
| macOS | Windows (환경 변수) | 설명 |
|---|---|---|
| `--dry-run` | `$env:COTE_DRY_RUN = "1"` | 실행하지 않고 할 일만 보여 줌 |
| `--yes` | `$env:COTE_YES = "1"` | 묻지 않고 기본값으로 진행 |
| `--skip-check` | `$env:COTE_SKIP_CHECK = "1"` | 사양 검사를 건너뜀 |
| `--skip-ollama` | `$env:COTE_SKIP_OLLAMA = "1"` | Ollama 설치를 건너뜀 |
| `--skip-model` | `$env:COTE_SKIP_MODEL = "1"` | 모델 내려받기를 건너뜀 |
| `--skip-python` | `$env:COTE_SKIP_PYTHON = "1"` | Python 확인을 건너뜀 |
| `--dir 경로` | `$env:COTE_DIR = "경로"` | 설치 위치 |

옵션은 설치와 제거 명령 끝에 붙입니다. macOS는 `... | bash -s -- --dry-run`, Windows는 명령 앞에 환경 변수를 먼저 지정합니다.

## 참고
- 문제 하나를 푸는 데 보통 1~4분이 걸리고, 6분이 넘으면 중단합니다. 실패해도 다시 시도하지 않습니다.
- 결과는 "컴파일되고 실행된다"까지만 확인합니다. 답이 맞는지는 직접 확인해야 합니다.
