#!/usr/bin/env python3
"""가짜 Ollama 서버로 solve.py의 생성부터 검사까지를 모델 없이 시험한다.

python tests/test_solve.py <solve.py가 있는 prompts 폴더>
"""
import contextlib
import importlib.util
import io
import json
import os
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ANSWER_TEXT = (
    "```c\n"
    "// 빈칸 [1]: 0\n"
    "#include <stdio.h>\n"
    "#include <stdlib.h>\n"
    "\n"
    "int main(void) {\n"
    "  // 값을 만들어 출력한다\n"
    "  int *number = malloc(sizeof(int));\n"
    "  *number = 0; // [빈칸 1]\n"
    "  printf(\"%d\\n\", *number);\n"
    "  free(number);\n"
    "  return 0;\n"
    "}\n"
    "```\n"
)


class FakeOllama(BaseHTTPRequestHandler):
    """/api/chat 요청에 정해진 답을 조각내어 돌려준다."""

    def do_POST(self) -> None:
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        half = len(ANSWER_TEXT) // 2
        lines = [
            {"message": {"content": ANSWER_TEXT[:half]}, "done": False},
            {"message": {"content": ANSWER_TEXT[half:]}, "done": False},
            {"message": {"content": ""}, "done": True, "done_reason": "stop"},
        ]
        payload = "".join(json.dumps(line) + "\n" for line in lines).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *arguments: object) -> None:
        pass


def load_solve(prompts_dir: Path, api_url: str):
    os.environ["COTE_API_URL"] = api_url
    spec = importlib.util.spec_from_file_location("solve", str(prompts_dir / "solve.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run(module, arguments):
    buffer = io.StringIO()
    with contextlib.redirect_stdout(buffer):
        module.main(arguments)
    return buffer.getvalue()


def expect(condition: bool, message: str, detail: str = "") -> None:
    print(("통과: " if condition else "실패: ") + message)
    if not condition:
        if detail:
            print("--- 실제 출력 ---\n" + detail)
        raise SystemExit(1)


def main() -> None:
    prompts_dir = Path(sys.argv[1]).resolve()
    server = HTTPServer(("127.0.0.1", 0), FakeOllama)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    solve = load_solve(prompts_dir, "http://127.0.0.1:%d/api/chat" % server.server_port)
    solve.use_utf8_console = lambda: None  # 출력을 가로채서 확인하기 위해 콘솔 설정은 건너뛴다

    (solve.PROBLEM_DIR).mkdir(exist_ok=True)
    (solve.PROBLEM_DIR / "problem1.txt").write_text("아무 문제", encoding="utf-8")
    (solve.PROBLEM_DIR / "한글.txt").write_text("이름 규칙 시험", encoding="utf-8")

    output = run(solve, [])
    expect((solve.ANSWER_DIR / "problem1.c").is_file(), "풀이 파일 answers/problem1.c 저장")
    expect("// 빈칸 [1]: 0" in (solve.ANSWER_DIR / "problem1.c").read_text(encoding="utf-8"), "코드 블록 표시 제거, 빈칸 주석 유지")
    expect("컴파일: 성공" in output, "컴파일 성공 출력")
    expect("빈칸 [1]: 0" in output, "빈칸 답 출력")
    expect("0" in output.split("--- 실행 결과 ---")[-1], "실행 결과 출력", output)

    expect("영문, 숫자" in output, "한글 파일 이름은 건너뜀")

    run(solve, ["problem1"])
    expect((solve.ANSWER_DIR / "problem1_2.c").is_file(), "다시 풀면 problem1_2.c (덮어쓰지 않음)")
    expect((solve.ANSWER_DIR / "problem1.c").is_file(), "먼저 만든 problem1.c는 그대로")

    solve.API_URL = "http://127.0.0.1:1/api/chat"
    try:
        run(solve, ["problem1"])
        expect(False, "Ollama가 꺼져 있으면 종료 코드 1")
    except SystemExit as error:
        expect(error.code == 1, "Ollama가 꺼져 있으면 종료 코드 1")
    server.shutdown()
    print("모든 시험 통과")


if __name__ == "__main__":
    main()
