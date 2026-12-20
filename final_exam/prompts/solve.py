#!/usr/bin/env python3
"""problems/*.txt의 문제를 로컬 모델에게 풀려 answers/*.c로 저장하고 확인한다. (macOS, Windows 공통 / 인터넷 불필요 / 재시도 없음)

python3 prompts/solve.py            아직 안 푼 문제를 모두 푼다   (Windows는 python 또는 py)
python3 prompts/solve.py problem1   problem1을 다시 푼다 (problem1_2.c, 덮어쓰지 않음)
"""
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import List, Optional

# 이 파일은 final_exam/prompts/ 안에 있으므로 한 단계 위(final_exam)가 기준 폴더다
BASE = Path(__file__).resolve().parent.parent
PROBLEM_DIR = BASE / "problems"
ANSWER_DIR = BASE / "answers"
SYSTEM_PROMPT = BASE / "prompts" / "system_v5.txt"
OUTPUT_RULES = BASE / "prompts" / "output_rules.txt"

# 시험용으로 COTE_API_URL 환경 변수로 주소를 바꿀 수 있다
API_URL = os.environ.get("COTE_API_URL", "http://localhost:11434/api/chat")
MODEL = "gpt-oss:20b"
THINK_LEVEL = "medium"
CONTEXT_SIZE = 32768
LIMIT_SECONDS = 360
RUN_SECONDS = 5

IS_WINDOWS = os.name == "nt"
IS_MAC = sys.platform == "darwin"
SANITIZER_FLAGS = ["-fsanitize=address,undefined", "-fno-sanitize-recover=all"]

# CMake 타깃 이름에 쓸 수 있는 문자만 허용한다
NAME_PATTERN = re.compile(r"[A-Za-z0-9_-]+")
# 생성된 코드에 이런 호출이 있으면 실행하지 않는다
RISKY_CALL = re.compile(r"\b(system|popen|exec[lv]\w*|fork|remove|unlink|rmdir|rename|fopen|socket|connect)\s*\(")


def generate(problem_text: str) -> str:
    """모델의 답 전체를 돌려준다. 시간 초과나 잘린 응답은 예외로 알린다."""
    body = {
        "model": MODEL,
        "think": THINK_LEVEL,
        "stream": True,
        "keep_alive": "60s",
        "options": {"num_ctx": CONTEXT_SIZE},
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT.read_text(encoding="utf-8")},
            {"role": "user", "content": problem_text + OUTPUT_RULES.read_text(encoding="utf-8")},
        ],
    }
    request = urllib.request.Request(API_URL, data=json.dumps(body).encode())
    started = time.time()
    chunks = []
    with urllib.request.urlopen(request, timeout=LIMIT_SECONDS) as response:
        for line in response:
            item = json.loads(line)
            if "error" in item:
                raise RuntimeError(item["error"])
            chunks.append(item.get("message", {}).get("content", ""))
            if item.get("done"):
                if item.get("done_reason") != "stop":
                    raise RuntimeError("응답이 중간에 잘렸습니다")
                return "".join(chunks)
            if time.time() - started > LIMIT_SECONDS:
                raise socket.timeout()
    raise RuntimeError("응답이 끝나기 전에 연결이 끊겼습니다")


def extract_code(answer: str) -> str:
    """마크다운 코드 블록이 있으면 가장 긴 블록만, 없으면 전체를 코드로 본다."""
    blocks = re.findall(r"```[a-zA-Z+]*\n(.*?)```", answer, re.S)
    code = max(blocks, key=len) if blocks else answer
    return code.strip("\n") + "\n"


def next_answer_path(name: str) -> Path:
    path = ANSWER_DIR / (name + ".c")
    number = 2
    while path.exists():
        path = ANSWER_DIR / ("%s_%d.c" % (name, number))
        number += 1
    return path


def find_compiler() -> Optional[str]:
    """clang, gcc, cc 순서로 설치된 C 컴파일러를 찾는다."""
    for name in ("clang", "gcc", "cc"):
        path = shutil.which(name)
        if path:
            return path
    return None


def executable_name(name: str) -> str:
    return name + (".exe" if IS_WINDOWS else "")


def run_command(command: List[str], timeout: Optional[int] = None) -> subprocess.CompletedProcess:
    """출력을 UTF-8로 읽는다. Windows 기본 인코딩(cp949)에서도 깨지지 않게 한다."""
    return subprocess.run(command, input="", capture_output=True, encoding="utf-8", errors="replace", timeout=timeout)


def compile_c(source: Path, binary: Path, extra_flags: List[str]) -> subprocess.CompletedProcess:
    compiler = find_compiler()
    if compiler is None:
        return subprocess.CompletedProcess([], 127, "", "C 컴파일러(clang 또는 gcc)를 찾을 수 없습니다")
    command = [compiler, "-std=c11", "-Wall", "-Wextra", "-g"] + extra_flags + [str(source), "-o", str(binary)]
    return run_command(command)


def run_binary(command: List[str]) -> Optional[subprocess.CompletedProcess]:
    """입력 없이 실행한다. 제한 시간을 넘기면 None."""
    try:
        return run_command(command, timeout=RUN_SECONDS)
    except subprocess.TimeoutExpired:
        return None


def report_leaks(plain: Path) -> None:
    """메모리 누수는 macOS의 leaks 명령으로만 확인한다."""
    if not (IS_MAC and shutil.which("leaks")):
        print("메모리 누수: 이 환경에서는 확인하지 않음")
        return
    leak = run_binary(["leaks", "--atExit", "--", str(plain)])
    found = re.findall(r"(\d+) total leaked bytes", leak.stdout) if leak else []
    print("메모리 누수: %s" % ("%s바이트" % found[-1] if found else "확인 못 함"))


def report_memory(source: Path, plain: Path, work_dir: Path) -> None:
    """메모리 오류(sanitizer)와 누수를 확인하고 실행 결과를 출력한다."""
    checked = work_dir / executable_name("checked")
    # Windows에서는 sanitizer 실행에 필요한 DLL이 없어 실행이 실패할 수 있어 쓰지 않는다
    sanitized = (not IS_WINDOWS) and compile_c(source, checked, SANITIZER_FLAGS).returncode == 0
    result = run_binary([str(checked if sanitized else plain)])
    if result is None:
        print("실행: %d초 안에 끝나지 않음 (입력을 기다리는 코드일 수 있음)" % RUN_SECONDS)
        return
    if not sanitized:
        print("메모리 오류 검사: 이 환경에서는 지원하지 않아 생략")
        if result.returncode != 0:
            print("비정상 종료 (종료 코드 %d)" % result.returncode)
    elif result.returncode == 0:
        print("메모리 오류: 없음")
    else:
        print("메모리 오류 또는 비정상 종료 (종료 코드 %d)" % result.returncode)
        print(result.stderr[:600])
    report_leaks(plain)
    print("--- 실행 결과 ---")
    print("\n".join(result.stdout.splitlines()[:30]))


def check(source: Path) -> None:
    """컴파일하고, 문제가 없어 보이면 실행해 본다. 답이 맞는지는 판정하지 않는다."""
    with tempfile.TemporaryDirectory() as temp:
        work_dir = Path(temp)
        plain = work_dir / executable_name("plain")
        compiled = compile_c(source, plain, [])
        if compiled.returncode != 0:
            print("컴파일: 실패")
            print(compiled.stderr[:800])
            return
        print("컴파일: 성공 (경고 %d개)" % compiled.stderr.count(" warning:"))
        if RISKY_CALL.search(source.read_text(encoding="utf-8")):
            print("실행 안 함: 파일 삭제나 외부 명령 같은 호출이 있습니다. 코드를 먼저 확인하세요")
            return
        report_memory(source, plain, work_dir)


def solve(name: str) -> None:
    problem = PROBLEM_DIR / (name + ".txt")
    if not NAME_PATTERN.fullmatch(name):
        print("[%s] 건너뜀: 파일 이름은 영문, 숫자, _, - 만 쓸 수 있습니다" % name)
        return
    if not problem.is_file():
        print("[%s] 건너뜀: %s 파일이 없습니다" % (name, problem))
        return
    print("\n[%s] 생성 중... (%d분이 넘으면 중단)" % (name, LIMIT_SECONDS // 60), flush=True)
    started = time.time()
    try:
        code = extract_code(generate(problem.read_text(encoding="utf-8")))
    except socket.timeout:
        print("[%s] 실패: 시간 초과, 저장하지 않았습니다" % name)
        return
    except RuntimeError as error:
        print("[%s] 실패: %s" % (name, error))
        return
    path = next_answer_path(name)
    path.write_text(code, encoding="utf-8")
    print("저장: %s (%d초)" % (path, time.time() - started))
    for line in re.findall(r"^\s*//\s*빈칸\s*\[\d+\].*$", code, re.M):
        print(line.strip())
    check(path)


def pending_names() -> List[str]:
    return [path.stem for path in sorted(PROBLEM_DIR.glob("*.txt")) if not (ANSWER_DIR / (path.stem + ".c")).exists()]


def use_utf8_console() -> None:
    """Windows 콘솔에서도 한글이 깨지지 않게 출력 인코딩을 UTF-8로 맞춘다."""
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")


def main(arguments: List[str]) -> None:
    use_utf8_console()
    PROBLEM_DIR.mkdir(exist_ok=True)
    ANSWER_DIR.mkdir(exist_ok=True)
    names = [Path(argument).stem for argument in arguments] or pending_names()
    if not names:
        print("풀 문제가 없습니다. %s 에 .txt 파일을 넣어 주세요" % PROBLEM_DIR)
        return
    try:
        for name in names:
            solve(name)
    except urllib.error.URLError:
        print("Ollama에 연결할 수 없습니다. Ollama 앱을 켠 뒤 다시 실행해 주세요")
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv[1:])
