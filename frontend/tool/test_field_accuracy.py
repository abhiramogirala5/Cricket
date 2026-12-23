import io
import unittest

from field_accuracy import evaluate

HEADER = "session,ball,venue,device,wicket,feature,truth,prediction\n"


def score(rows):
    return evaluate(io.StringIO(HEADER + rows))[0]


class AccuracyTests(unittest.TestCase):
    def test_no_call_is_not_a_correct_negative(self):
        result = score("a,1,turf,x,chair,wide,1,INCONCLUSIVE\na,2,turf,x,chair,wide,0,0\n")
        self.assertEqual(result["coverage"], 0.5)
        self.assertEqual(result["accuracy_answered"], 1)
        self.assertEqual(result["correct_all"], 0.5)
        self.assertEqual(result["recall_all"], 0)
        self.assertNotIn("iid_lower_95_if_independent", result)

    def test_pitch_and_phone_distance_errors_are_separate(self):
        for feature in ("pitch_m", "camera_m"):
            result = score(f"a,1,street,x,bricks,{feature},8,7.5\na,2,turf,x,chair,{feature},20,\n")
            self.assertEqual(result["mae"], 0.5)
            self.assertEqual(result["coverage"], 0.5)

    def test_speed_errors_and_missing_readings(self):
        result = score("a,1,turf,x,chair,speed_kmh,60,62\na,2,turf,x,chair,speed_kmh,70,\n")
        self.assertEqual(result["mae"], 2)
        self.assertEqual(result["coverage"], 0.5)

    def test_reject_invalid_and_duplicate_labels(self):
        row = "a,1,turf,x,chair,edge,0,0\n"
        for invalid in (row + row, row.replace("edge,0", "edge,2"), row.replace("edge,0", "height_cm,nan")):
            with self.assertRaises(ValueError):
                score(invalid)

    def test_single_success_is_weak_evidence(self):
        result = score("a,1,street,x,bricks,lbw,1,1\n")
        self.assertAlmostEqual(result["iid_lower_95_if_independent"], 0.05)
