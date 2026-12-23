"""작은 가상 표본으로 단위 변환과 탈락 기준을 고정한다."""

import unittest

from analyze import accuracy, angle, bend_windows, photos, pixels, verify


def pose():
    points = [[0, 0, 0] for _ in range(17)]
    points[5] = [0.4, 0.2, 1]
    points[6] = [0.6, 0.35, 1]
    for side, x in enumerate([0.4, 0.6]):
        points[11 + side] = [x, 0.5, 1]
        points[13 + side] = [x, 0.7, 1]
        points[15 + side] = [x, 0.9, 1]
    return points


def example():
    outputs = {
        name: {"points": pose(), "ms": 10}
        for name in ["base", "move3", "move14", "zoom", "brightness", "jpeg"]
    }
    truth = [[x * 750, y * 1000, 2 if s else 0] for x, y, s in pose()]
    return {"id": 1, "span": 800, "truth": truth, "samples": outputs}


class TestMetrics(unittest.TestCase):
    def test_pixel_scale_and_side_view(self):
        points = pixels(pose(), (750, 1000))
        self.assertAlmostEqual(angle(points, "shoulder"), 45)
        self.assertAlmostEqual(angle(points, "left"), 180)
        points[6] = (305, 350)
        self.assertIsNone(angle(points, "shoulder"))

    def test_misses_and_invisible_joints(self):
        missing = example()
        missing["samples"]["base"]["points"] = None
        row = example()
        # 800픽셀의 5%인 40픽셀까지 적중으로 인정한다.
        row["truth"][5][0] += 40
        row["truth"][6][0] += 41
        result = accuracy([row, missing])
        self.assertEqual((result["hits"], result["targets"], result["detected"]), (7, 16, 1))

    def test_missing_angle_is_not_zero(self):
        row = example()
        self.assertEqual(photos([row])[0]["both"], 1)
        row["samples"]["jpeg"]["points"] = None
        result = photos([row])[0]
        self.assertEqual(result["both"], 0)
        self.assertEqual(result["spread"]["shoulder"]["n"], 0)

    def test_knee_threshold_requires_standing_between_bends(self):
        bent = pose()
        for i in [15, 16]:
            bent[i] = [bent[i][0] + 0.15, 0.7, 1]
        frames = [
            {"points": p, "t": i} for i, p in enumerate([pose(), bent, bent, None, pose(), bent])
        ]
        self.assertEqual(bend_windows(frames), [1, 5])

    def test_incomplete_report(self):
        with self.assertRaises(ValueError):
            verify({})


if __name__ == "__main__":
    unittest.main()
