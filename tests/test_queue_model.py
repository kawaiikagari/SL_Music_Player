"""Regression model of the LSL scheduler. This is not a Simulator/Viewer test."""
import re
import unittest
from pathlib import Path

SOURCE = (Path(__file__).resolve().parents[1] / 'SL_Music_Player.lsl').read_text()
ROWS = re.findall(r'"([^"]+)", (\d+), ([\d.]+), (\d+), ([\d.]+)', SOURCE)
LEAD = 4.0
MIN_PLAY = 1.0
PRELOAD_MARGIN = 2.0

def model(durations, stall=None, first=0):
    """Ideal one-slot viewer, plus timer/preload delays. Return starts and requests."""
    count = len(durations)
    current = first
    preloaded = min(count - 1, current + 2)
    queued = -1
    start = 0.0
    end = durations[current]
    actual_end = end
    actual_pending = None
    active = True
    starts = [(first, 0.0)]
    requests = [first]
    preload_requests = list(range(first, preloaded + 1))
    t = 0.25
    late = 0
    stalled = False

    def viewer_advance(now):
        nonlocal actual_end, actual_pending, active
        while active and now >= actual_end:
            if actual_pending is None:
                active = False
                break
            nxt = actual_pending
            actual_pending = None
            starts.append((nxt, actual_end))
            actual_end += durations[nxt]

    def issue(nxt, now):
        nonlocal active, actual_end, actual_pending, queued
        assert queued == -1 and nxt == current + 1
        viewer_advance(now)
        assert actual_pending is None, "one-slot queue overflow"
        requests.append(nxt)
        queued = nxt
        if active:
            actual_pending = nxt
        else:
            starts.append((nxt, now))
            actual_end = now + durations[nxt]
            active = True

    def preload():
        nonlocal preloaded
        nxt = max(preloaded + 1, current + 1)
        assert nxt <= min(count - 1, current + 2)
        preload_requests.append(nxt)
        preloaded = nxt

    for _ in range(100000):
        if stall and not stalled and t >= stall[0]:
            t += stall[1]
            stalled = True
        viewer_advance(t)
        if t >= end and current + 1 < count:
            nxt = current + 1
            boundary = end
            if queued != nxt:
                issue(nxt, t)
                boundary = t
                late += 1
            current += 1
            start = boundary
            end = boundary + durations[current]
            queued = -1
        elif current == count - 1 and t >= end + 1.0:
            viewer_advance(t + sum(durations))
            break
        elif current + 1 < count and preloaded < current + 1 and end - t > 1.0:
            preload()
            t += 1.0
        elif current + 1 < count and queued == -1 and t >= start + MIN_PLAY and end-t <= LEAD:
            issue(current + 1, t)
        elif (preloaded < count - 1 and preloaded < current + 2
              and end-t > PRELOAD_MARGIN and (queued != -1 or end-t > LEAD + 1.25)):
            preload()
            t += 1.0
        t += 0.25
    else:
        raise AssertionError("scheduler never finished")
    assert requests == list(range(first, count)), requests
    assert [i for i, _ in starts] == requests
    assert len(set(preload_requests)) == len(preload_requests)
    return starts, late

class QueueModelTests(unittest.TestCase):
    def test_measured_sets(self):
        self.assertEqual(len(ROWS), 7)
        for name, old_n, old_final, new_n, new_final in ROWS:
            for n, full, final in ((int(old_n), 29.5, float(old_final)), (int(new_n), 10.0, float(new_final))):
                durations = [full] * (n-1) + [final]
                with self.subTest(track=name, count=n):
                    starts, late = model(durations)
                    self.assertEqual(late, 0)
                    for i, when in starts:
                        self.assertAlmostEqual(when, sum(durations[:i]), places=7)
    def test_minimum_custom_duration(self):
        starts, late = model([5.0, 5.0, 5.0, 5.0, 0.8])
        self.assertEqual(late, 0)
        self.assertEqual([t for _, t in starts], [0, 5, 10, 15, 20])
    def test_late_timer(self):
        starts, late = model([10.0, 10.0, 2.0], stall=(5.0, 7.0))
        self.assertGreater(late, 0)
        self.assertEqual(len(starts), 3)
    def test_resume(self):
        starts, late = model([10.0, 10.0, 10.0, 2.0], first=2)
        self.assertEqual(starts, [(2, 0.0), (3, 10.0)])
        self.assertEqual(late, 0)
    def test_source_contract(self):
        self.assertIn('llSetSoundQueueing(TRUE);', SOURCE)
        self.assertIn('gQueuedClip = next;', SOURCE)
        self.assertNotIn('NEXT_GUARD', SOURCE)
        self.assertEqual(SOURCE.count('llPlaySound('), 2)
        self.assertIn('BOUNDARY_EST', SOURCE)
        self.assertIn('clearPlaybackState(TRUE);', SOURCE)
        self.assertIn('OPERATOR_LIMIT = 20.0', SOURCE)

if __name__ == '__main__':
    unittest.main()
