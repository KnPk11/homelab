"""Exercise disk transitions with synthetic samples and no network access."""
from pathlib import Path
import runpy
import socket
import unittest

evaluate = runpy.run_path(str(Path(__file__).with_name("disk-watch.py")))["evaluate"]


class DiskWatchTest(unittest.TestCase):
    def test_appdata(self):
        state, message = evaluate(85, 12, 100, {}, "/mnt/appdata")
        self.assertIn("<code>/mnt/appdata</code>", message)
        self.assertIn(f"<code>{socket.gethostname().split('.')[0]}</code>", message)
        self.assertEqual(state["level"], 2)

    def test_sequence(self):
        state = {}
        for now, pct, free, label in [
            (1, 74, 16, None), (2, 75, 15, "Warning"), (302, 77, 14, None),
            (602, 85, 10, "High"), (606, 85, 10, None), (87002, 86, 9, "High"),
            (87003, 92, 4, "Critical"), (90603, 93, 3, "Critical"),
            (90903, 72, 16, None), (91203, 69, 18, "Recovered"),
            (91503, 69, 18, None), (91803, 74, 12, "High"), (92103, 88, 3, "Critical"),
        ]:
            state, message = evaluate(pct, free, now, state)
            if label:
                colour = {"Recovered": "🟢", "Warning": "🟡", "High": "🟠", "Critical": "🔴"}[label]
                self.assertTrue(message.startswith(f"{colour} <b>{label} · Disk usage</b>"), now)
            else:
                self.assertIsNone(message, now)


if __name__ == "__main__":
    unittest.main()
