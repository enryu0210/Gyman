"""서로 다른 공개 클립을 한 번씩 이어 성능 시험 전용 2분 파일을 만든다."""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess


def main():
    folder = Path("results/validation")
    manifest = json.loads(Path("studio/test/squats.json").read_text(encoding="utf-8"))
    hashes = {row["name"]: row["sha256"] for row in manifest}
    names = ["front5", "side10", "front15", "side20", "front7", "side12", "front18", "side5"]
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        from imageio_ffmpeg import get_ffmpeg_exe
        ffmpeg = get_ffmpeg_exe()

    command = [ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y"]
    for name in names:
        video = folder / (name + ".mp4")
        if hashlib.sha256(video.read_bytes()).hexdigest() != hashes[name]:
            raise ValueError("준비한 시험 영상이 다릅니다. python prepare.py --validation")
        command.extend(["-i", str(video)])

    # 같은 13초 파일을 반복 탐색하지 않고 30fps 단일 스트림을 파일 선택부터 시험한다.
    clips = "".join(f"[{i}:v]fps=30,setpts=PTS-STARTPTS[v{i}];" for i in range(len(names)))
    joined = "".join(f"[v{i}]" for i in range(len(names))) + f"concat=n={len(names)}:v=1:a=0"
    command.extend(["-filter_complex", clips + joined, "-an", "-t", "120", "-c:v", "libx264",
                    "-g", "60", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-movflags",
                    "+faststart", str(folder / "long.mp4")])
    subprocess.run(command, check=True)

    # 실제 서로 다른 두 사람을 좌우에 배치해 단일 인물 안내를 시험한다.
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                    "-i", str(folder / "front15.mp4"), "-i", str(folder / "front10.mp4"),
                    "-filter_complex", "[0:v]crop=424:478:212:0,fps=30[a];"
                    "[1:v]crop=424:478:212:0,fps=30[b];[a][b]hstack",
                    "-an", "-t", "4", "-preset", "veryfast", "-pix_fmt", "yuv420p",
                    str(folder / "two.mp4")], check=True)


if __name__ == "__main__":
    main()
