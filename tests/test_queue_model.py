"""Regression model of the LSL scheduler. This is not a Simulator/Viewer test."""
import re
import json
import unittest
from pathlib import Path

SOURCE = (Path(__file__).resolve().parents[1] / 'archive' / 'SL_Music_Player_v0.8.0-beta.3.lsl').read_text(encoding='utf-8')
# The current player uses a common configured duration, not an embedded song table.
ROWS = json.loads((Path(__file__).parent / 'fixtures' / 'measured_sets_v0.6.0.json').read_text(encoding='utf-8'))['rows']
LEAD = float(re.search(r'float QUEUE_LEAD = ([\d.]+);', SOURCE)[1])
MIN_PLAY = float(re.search(r'float QUEUE_MIN_PLAY = ([\d.]+);', SOURCE)[1])
PRELOAD_MARGIN = 1.2

def model(durations, stall=None, first=0):
    """Ideal one-slot viewer, plus timer/preload delays. Return starts and requests."""
    count = len(durations)
    seconds = durations[0]  # Like gSeconds: final real clip may be shorter.
    current = first
    preloaded = min(count - 1, current + 2)
    queued = -1
    start = 0.0
    end = seconds
    actual_end = durations[current]
    actual_pending = None
    active = True
    starts = [(first, 0.0)]
    requests = [first]
    preload_requests = list(range(first, preloaded + 1))
    t = 0.10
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
            if t >= boundary + seconds:
                boundary = t
            current += 1
            start = boundary
            end = boundary + seconds
            queued = -1
        elif current == count - 1 and t >= end + 1.0:
            viewer_advance(t + sum(durations))
            break
        elif (current + 1 < count and queued == -1 and t >= start + MIN_PLAY
              and (seconds < 3.0 or (end-t <= LEAD and t >= start + seconds * 0.5))):
            issue(current + 1, t)
        elif (preloaded < count - 1 and preloaded < current + 2
              and end-t > PRELOAD_MARGIN
              and (queued != -1 or end-t > LEAD + 1.25 or t + 1.25 < start + seconds * 0.5)):
            preload()
            t += 1.0
        t += 0.10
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
        starts, late = model([10.0, 10.0, 2.0], stall=(2.0, 12.0))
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
