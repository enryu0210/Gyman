"""브라우저가 남긴 로컬 좌표를 평가한다. 공개 보고서에는 집계값만 싣는다."""

import argparse
import json
import math
from pathlib import Path
from statistics import mean, median

MODELS = ("lite", "full", "heavy", "lightning", "thunder", "rtm-t", "rtm-s", "rtm-m")
AXES = ("shoulder", "hip")
SIDES = ("left", "right")
PHOTO_SIZE = (750, 1000)


def pixels(points, size):
    if not points:
        return None
    return [(x * size[0], y * size[1]) for x, y, _ in points]


def angle(points, part):
    if not points:
        return None
    if part in AXES:
        i = 5 if part == "shoulder" else 11
        x1, y1 = points[i][:2]
        x2, y2 = points[i + 1][:2]
        dx = abs(x2 - x1)
        # 두 점이 겹친 측면 사진은 기존 Gyman과 같은 최소 간격으로 거른다.
        if dx < PHOTO_SIZE[0] * 0.05:
            return None
        return math.degrees(math.atan2(y2 - y1, dx))
    hip = 11 if part == "left" else 12
    h, k, a = [points[i][:2] for i in (hip, hip + 2, hip + 4)]
    u = complex(h[0] - k[0], h[1] - k[1])
    v = complex(a[0] - k[0], a[1] - k[1])
    if abs(u) * abs(v) < 1e-8:
        return None
    return abs(math.degrees(math.atan2((u * v.conjugate()).imag, (u * v.conjugate()).real)))


def summary(values):
    ordered = sorted(values)
    if not ordered:
        return {"n": 0}
    return {
        "n": len(values),
        "median": median(values),
        "mean": mean(values),
        "p90": ordered[math.ceil(len(values) * 0.9) - 1],
        "max": max(values),
    }


def accuracy(data):
    hits, targets = 0, 0
    detected = 0
    for row in data:
        truth = row["truth"]
        base = pixels(row["samples"]["base"]["points"], PHOTO_SIZE)
        detected += int(base is not None)
        # 관절 신뢰도 값은 엔진마다 척도가 다르다. 미검출 사진은 위치 정확도에서 전부 오답이다.
        for i in range(5, 17):
            if truth[i][2] != 2:
                continue
            targets += 1
            if base and math.dist(truth[i][:2], base[i]) <= row["span"] * 0.05:
                hits += 1
    return {"detected": detected, "hits": hits, "targets": targets, "pck": hits / targets * 100}


def photos(data):
    errors = {k: [] for k in (*AXES, "knee")}
    ranges = {k: [] for k in AXES}
    photo_times, ok_both, bent = [], 0, []
    paired = {}
    shift3 = []
    for row in data:
        truth, samples = row["truth"], row["samples"]
        if set(samples) != {"base", "move3", "move14", "zoom", "brightness", "jpeg"}:
            raise ValueError("자세 변화가 없는 6개 조건을 모두 측정해야 합니다.")
        outputs = [pixels(sample["points"], PHOTO_SIZE) for sample in samples.values()]
        base = pixels(samples["base"]["points"], PHOTO_SIZE)
        if base:
            photo_times.append(samples["base"]["ms"])
        # 이전 실험의 3픽셀 이동은 여섯 조건의 전체 범위와 분리해 비교한다.
        original = angle(base, "shoulder")
        shifted = angle(pixels(samples["move3"]["points"], PHOTO_SIZE), "shoulder")
        if original is not None and shifted is not None and angle(truth, "shoulder") is not None:
            shift3.append(abs(original - shifted))
        kept = True
        for part in AXES:
            expected = angle(truth, part)
            estimate = angle(base, part)
            if estimate is not None and expected is not None:
                errors[part].append(abs(estimate - expected))
            measures = [angle(output, part) for output in outputs]
            if expected is None or None in measures:
                kept = False
                continue
            spread = max(measures) - min(measures)
            ranges[part].append(spread)
            paired.setdefault(row["id"], {})[part] = spread
            kept = kept and spread <= 0.5
        ok_both += int(kept)
        for side in SIDES:
            estimated = angle(base, side)
            if estimated is not None:
                expected = angle(truth, side)
                difference = abs(estimated - expected)
                errors["knee"].append(difference)
                if expected <= 150:
                    bent.append(difference)
    return dict(
        images=len(data),
        **accuracy(data),
        errors={part: summary(arr) for part, arr in errors.items()},
        bent=summary(bent),
        both=ok_both,
        shoulderMove3={**summary(shift3), "stable": sum(x <= 0.5 for x in shift3)},
        spread={
            part: {**summary(arr), "stable": sum(x <= 0.5 for x in arr)}
            for part, arr in ranges.items()
        },
        latency=summary(photo_times),
    ), paired


def in_bounds(frames):
    # 화면 안에 좌표가 있어도 실제 관절 위치가 맞는지는 별도 정답이 필요하다.
    return sum(
        1
        for f in frames
        if f["points"] and all(0 <= p[0] <= 1 and 0 <= p[1] <= 1 for p in f["points"][11:17])
    )


def bend_windows(frames):
    # 두 임계값 사이에서 발생하는 작은 흔들림을 여러 동작으로 세지 않는다.
    # 아래로 내려간 구간을 확인할 뿐, 마지막에 일어섰는지나 운동 성공 여부는 판정하지 않는다.
    bent = False
    starts = []
    for f in frames:
        points = pixels(f["points"], (480, 640))
        knees = [angle(points, side) for side in SIDES]
        if None in knees:
            continue
        if not bent and mean(knees) <= 120:
            starts.append(f["t"])
            bent = True
        elif mean(knees) >= 160:
            bent = False
    return starts


def video(records):
    # 처음 5프레임은 초기화 영향을 분리하되 전체 소요 시간에는 포함한다.
    elapsed, inference, seek = [], [], []
    inside = []
    for frames in records:
        if len(frames) != 65:
            raise ValueError("영상 측정에 65프레임이 필요합니다.")
        elapsed.append(sum(f["seekMs"] + f["ms"] for f in frames) / 1000)
        inference.extend(f["ms"] for f in frames[5:])
        seek.extend(f["seekMs"] for f in frames[5:])
        inside.append(in_bounds(frames))
    return {
        "inference": summary(inference),
        "seek": summary(seek),
        "seconds": elapsed,
        "inside": inside,
        "bendStartsSeconds": [bend_windows(frames) for frames in records],
    }


def read_run(path, model, browser=None):
    run = json.loads(path.read_text(encoding="utf-8"))
    if run["name"] != model or (browser and browser != run["browser"]):
        raise ValueError(f"모델 또는 브라우저가 다릅니다. {path}")
    return run


def check_cases(data, expected_ids):
    if [row["id"] for row in data] != expected_ids:
        raise ValueError("표본 또는 순서가 다릅니다. 입력 자료를 확인하세요.")


def collect(model, ids, browser):
    def path(folder):
        return Path("results", folder, model + ".json")

    def load(folder):
        return read_run(path(folder), model, browser)

    run = load("main")
    check_cases(run["photos"], ids)
    metrics, paired = photos(run["photos"])
    records = [run["frames"]]
    for folder in ("repeat1", "repeat2"):
        if path(folder).exists():
            records.append(load(folder)["frames"])
    if path("raw").exists():
        original = load("raw")["photos"]
        check_cases(original, ids)
        metrics["raw"] = accuracy(original)
    if path("auto").exists():
        auto = load("auto")["photos"]
        check_cases(auto, ids)
        metrics["refit"], _ = photos(auto)
    if path("long").exists():
        frames = load("long")["frames"]
        if len(frames) != 600:
            raise ValueError("반복 영상 시험은 600프레임이어야 합니다.")
        inference = sum(f["ms"] for f in frames)
        seek = sum(f["seekMs"] for f in frames)
        metrics["long"] = {
            "frames": len(frames),
            "inBounds": in_bounds(frames),
            "inferenceMs": inference,
            "seekAndDrawMs": seek,
            "totalSeconds": (inference + seek) / 1000,
        }
    return {**metrics, "video": video(records), "browser": run["browser"]}, paired


def verify(report):
    # 일부 실행이 실패해 표본이나 반복 횟수가 다른 채로 비교되는 것을 막는다.
    for model in MODELS:
        row = report.get(model)
        if (
            not row
            or row["targets"] != 569
            or row.get("raw", {}).get("targets") != 569
            or len(row["video"]["seconds"]) != 3
            or (model.startswith("rtm-") and row.get("refit", {}).get("targets") != 569)
            or (model in ("lightning", "thunder", "rtm-s") and "long" not in row)
        ):
            raise ValueError(f"비교 조건이 누락되었습니다. {model}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--complete", action="store_true", help="공개 보고서와 동일한 시험 범위인지 확인"
    )
    args = parser.parse_args()
    ids = [row["id"] for row in json.loads(Path("data/poses.json").read_text(encoding="utf-8"))]
    if len(set(ids)) != 49 or len(ids) != 49:
        raise ValueError("서로 다른 사진 49장이 필요합니다.")
    report = {}
    by_id = {}
    browser = None
    for model in MODELS:
        if not Path("results", "main", model + ".json").exists():
            continue
        report[model], by_id[model] = collect(model, ids, browser)
        browser = report[model]["browser"]
    if not report:
        raise RuntimeError("먼저 브라우저 실험을 실행하세요.")
    if args.complete:
        verify(report)
    # 모든 모델이 같은 사진에서 값을 낸 경우도 별도로 대조한다.
    common = set.intersection(
        *[{i for i, row in records.items() if len(row) == 2} for records in by_id.values()]
    )
    for model, row in report.items():
        row["common"] = {p: summary([by_id[model][i][p] for i in common]) for p in AXES}
        print(
            model,
            f"위치 적중률 {row['pck']:.1f}%",
            f"영상 추론 중앙값 {row['video']['inference']['median']:.2f}ms",
        )
    # 공개 파일은 좌표와 사진 식별자를 제외하고 소수 자릿수를 통일한다.
    data = json.loads(json.dumps(report, allow_nan=False), parse_float=lambda x: round(float(x), 4))
    Path("results/summary.json").write_text(
        json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n"
    )


if __name__ == "__main__":
    main()
