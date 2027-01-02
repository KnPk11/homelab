"""Intel i915 busy counters for Linux x86-64. Run via sys-stats-gpu.service."""
import ctypes
import json
import os
from pathlib import Path
import platform
import struct
import time

PMU = Path('/sys/bus/event_source/devices/i915')
OUTPUT = Path('/var/lib/sys-stats-gpu/usage.json')


def open_counters():
    if platform.machine() != 'x86_64':
        raise RuntimeError('perf_event_open syscall number requires x86-64')
    libc = ctypes.CDLL(None, use_errno=True)
    pmu_type = int((PMU / 'type').read_text())
    cpu = int((PMU / 'cpumask').read_text().split(',')[0].split('-')[0])
    counters = {}
    for event in sorted((PMU / 'events').glob('*-busy')):
        if Path(str(event) + '.unit').read_text().strip() != 'ns':
            continue
        config = int(event.read_text().split('=')[1], 0)
        # perf_event_attr v0, PERF_FORMAT_TOTAL_TIME_ENABLED
        attr = struct.pack('IIQQQQ24x', pmu_type, 64, config, 0, 0, 1)
        fd = libc.syscall(298, attr, -1, cpu, -1, 8)
        if fd < 0:
            raise OSError(ctypes.get_errno(), event.name)
        counters[event.name[:-5]] = fd
    if not counters:
        raise RuntimeError('No i915 engine counters')
    return counters


def sample(counters):
    return {name: struct.unpack('QQ', os.read(fd, 16)) for name, fd in counters.items()}


def usage(previous, current):
    result = {}
    for name, (busy, total) in current.items():
        old_busy, old_total = previous[name]
        if total > old_total and busy >= old_busy:
            result[name] = min(100, round(100 * (busy - old_busy) / (total - old_total), 1))
    return result


if __name__ == '__main__':
    counters = open_counters()
    previous = sample(counters)
    while True:
        time.sleep(2)
        current = sample(counters)
        temp = OUTPUT.with_suffix('.tmp')
        temp.write_text(json.dumps(usage(previous, current)))
        temp.replace(OUTPUT)
        previous = current
