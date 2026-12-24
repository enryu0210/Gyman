"""공개 검증 자료를 로컬에 준비한다. 모델, 사진, 동영상은 Git에 올리지 않는다."""

import argparse
import hashlib
import io
import json
import tarfile
import time
import urllib.request
import zipfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

CHECKS = json.loads(Path("checksums.json").read_text(encoding="utf-8"))
COCO = "https://huggingface.co/datasets/merve/coco/resolve/main/"
TFJS = "https://raw.githubusercontent.com/tensorflow/tfjs-models/master/pose-detection/test_data/"
POSE = "https://storage.googleapis.com/mediapipe-models/pose_landmarker/"
RTM = "https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/"


def request(url):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=120) as response:
                return response.read()
        except OSError:
            if attempt == 2:
                raise
            time.sleep(2**attempt)


def valid(name, data):
    return hashlib.sha256(data).hexdigest() == CHECKS[name]


def prepared(name):
    return Path(name).is_file() and valid(name, Path(name).read_bytes())


def save(name, data):
    # 호스팅 쪽에서 파일이 바뀐 경우 다른 모델로 이전 결과를 재현하지 않도록 중단한다.
    if not valid(name, data):
        raise ValueError(f"검증 자료 변경 확인 필요 · {name}")
    path = Path(name)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def fetch(name, url):
    if not prepared(name):
        save(name, request(url))


def rtm_model(size, version):
    name = f"assets/rtm-{size}.onnx"
    if prepared(name):
        return
    bundle = f"rtmpose-{size}_simcc-body7_pt-body7_420e-256x192-{version}_20230504.zip"
    with zipfile.ZipFile(io.BytesIO(request(RTM + bundle))) as archive:
        (path,) = [p for p in archive.namelist() if p.endswith("/end2end.onnx")]
        save(name, archive.read(path))


def models():
    for model in ("lite", "full", "heavy"):
        task = f"pose_landmarker_{model}"
        fetch(f"assets/{model}.task", f"{POSE}{task}/float16/1/{task}.task")
    for name in ("lightning", "thunder"):
        prefix = f"assets/{name}/"
        needed = [p for p in CHECKS if p.startswith(prefix)]
        if all(map(prepared, needed)):
            continue
        url = (
            f"https://www.kaggle.com/api/v1/models/google/movenet/tfJs/singlepose-{name}/4/download"
        )
        with tarfile.open(fileobj=io.BytesIO(request(url)), mode="r:gz") as archive:
            # 압축 파일에 든 임의 경로는 사용하지 않는다.
            for p in needed:
                save(p, archive.extractfile(Path(p).name).read())
    for size, version in [("t", "026a1439"), ("s", "acd4a1ef"), ("m", "e48f03d0")]:
        rtm_model(size, version)


def cases(annotations):
    images = {im["id"]: im for im in annotations["images"]}
    people = Counter(a["image_id"] for a in annotations["annotations"])
    for item in annotations["annotations"]:
        im = images[item["image_id"]]
        if im["license"] not in [4, 5, 7, 8] or people[im["id"]] != 1 or item["iscrowd"]:
            continue
        # 한 명의 하체와 몸통이 보이는 사례만 사용한다. 모델 출력에 따라 선별하지 않는다.
        _, _, w, h = item["bbox"]
        points = [item["keypoints"][i : i + 3] for i in range(0, 51, 3)]
        if h < 180 or w / h > 1.1 or any(points[i][2] != 2 for i in [5, 6, 11, 12, 13, 14, 15, 16]):
            continue
        if min(abs(points[i][0] - points[i + 1][0]) for i in [5, 11]) / max(w, h) < 0.055:
            continue
        yield {
            "id": im["id"],
            "license": im["license"],
            "name": im["file_name"],
            "size": [im["width"], im["height"]],
            "box": item["bbox"],
            "keypoints": points,
        }


def validation_videos():
    # 공개 연구 영상은 재현을 선택한 개발자만 받는다. 시제품의 제공 경로에는 넣지 않는다.
    source = (
        "https://raw.githubusercontent.com/nihar787airobotics/squat_dataset_publication/"
        "8bb50ef0950b3cd5bf568537d62e953ed9be9831/data/raw/"
    )
    clips = json.loads(Path("studio/test/squats.json").read_text(encoding="utf-8"))
    for clip in clips:
        name = clip["name"]
        if name == "pose_squats":
            continue
        if name.startswith("front"):
            remote = f"front/person_{int(name[5:])}.mp4"
        elif name.startswith("side"):
            remote = f"side/side_person{int(name[4:])}.mp4"
        else:
            raise ValueError(f"검증 영상 구분 오류 · {name}")
        local = f"results/validation/{name}.mp4"
        CHECKS[local] = clip["sha256"]
        fetch(local, source + remote)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--studio", action="store_true", help="스쿼트 시제품용 자료만 준비")
    parser.add_argument("--validation", action="store_true", help="시제품과 공개 검증 영상 14개 준비")
    parser.add_argument("--photos", action="store_true", help="관절 오차 검증용 COCO 사진과 RTMPose-S만 준비")
    args = parser.parse_args()
    if not args.photos:
        fetch("data/pose_squats.mp4", TFJS + "pose_squats.mp4")
    elif args.studio or args.validation:
        parser.error("--photos는 단독으로 실행해 주세요.")
    # 시제품은 비교 실험용 인물 사진과 다른 모델을 내려받을 필요가 없다.
    if args.studio or args.validation:
        rtm_model("s", "acd4a1ef")
        if args.validation:
            validation_videos()
            print("정면·측면 검증 영상 확인 완료")
        print("공개 스쿼트 영상과 RTMPose-S 준비 완료")
        return
    fetch("data/truth.json", COCO + "annotations/person_keypoints_val2017.json")
    dataset = json.loads(Path("data/truth.json").read_text(encoding="utf-8"))
    rows = sorted(
        cases(dataset), key=lambda row: hashlib.sha256(str(row["id"]).encode()).hexdigest()
    )
    if len(rows) != 49:
        raise ValueError("COCO 표본 수 불일치")
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(lambda r: fetch("data/" + r["name"], COCO + "val2017/" + r["name"]), rows))
    Path("data/poses.json").write_text(json.dumps(rows), encoding="utf-8")
    if args.photos:
        rtm_model("s", "acd4a1ef")
        print("관절 위치가 표시된 사진 49장과 RTMPose-S 확인 완료")
        return
    models()
    print("공개 사진 49장, 스쿼트 영상, 모델 8종 확인 완료")


if __name__ == "__main__":
    main()
