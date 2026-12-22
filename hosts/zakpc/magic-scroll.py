"""Add a decaying scroll after a flick, leaving physical input untouched."""
from contextlib import closing
import math
import select
import time
from pathlib import Path

from evdev import InputDevice, UInput, ecodes as e

MOUSE = "b8:f1:2a:10:34:fc"
MAX_SPEED = 9000
DECAY_SECONDS = 0.25
AXES = {e.REL_WHEEL_HI_RES: e.REL_WHEEL, e.REL_HWHEEL_HI_RES: e.REL_HWHEEL}


def follow(mouse, output):
    deadline = None
    velocity = {}
    last = {}
    remainder = {}
    coasting = False
    while True:
        timeout = 0.012 if coasting else None
        if deadline is not None:
            timeout = max(0, deadline - time.monotonic())
        if not select.select([mouse], [], [], timeout)[0]:
            if deadline is not None:
                deadline = None
                last.clear()
                coasting = bool(velocity)
                tick = time.monotonic()
                continue
            now = time.monotonic()
            dt = min(now - tick, 0.03)
            tick = now
            for axis, speed in list(velocity.items()):
                # Hyprland applies the same direction setting to both devices.
                delta = round(speed * dt)
                if not delta:
                    del velocity[axis]
                    continue
                output.write(e.EV_REL, axis, delta)
                remainder[axis] = remainder.get(axis, 0) + delta
                steps = math.trunc(remainder[axis] / 120)
                if steps:
                    output.write(e.EV_REL, AXES[axis], steps)
                    remainder[axis] -= steps * 120
                velocity[axis] *= math.exp(-dt / DECAY_SECONDS)
            output.syn()
            coasting = bool(velocity)
            continue

        for event in mouse.read():
            code, value = event.code, event.value
            now = event.timestamp()
            contact = event.type == e.EV_ABS and code == e.ABS_MT_TRACKING_ID
            if contact and value < 0:
                if deadline is not None:
                    deadline = time.monotonic()
            elif event.type == e.EV_KEY or contact:
                deadline = None
                velocity.clear()
                last.clear()
                remainder.clear()
                coasting = False
            elif event.type == e.EV_REL and code in AXES and value:
                if coasting:
                    velocity.clear()
                    coasting = False
                previous_time, previous_value = last.get(code, (now, 0))
                dt = now - previous_time
                # A single opposite tick on finger lift should cancel momentum.
                if 0 < dt < 0.080 and previous_value * value > 0:
                    speed = max(-MAX_SPEED, min(MAX_SPEED, value / max(dt, 0.008)))
                    previous = velocity.get(code, speed)
                    velocity[code] = 0.55 * speed + 0.45 * previous if previous * speed > 0 else speed
                else:
                    velocity.pop(code, None)
                last[code] = (now, value)
                # A resting finger may remain in contact after a flick.
                for axis in list(velocity):
                    if now - last[axis][0] > 0.065 or abs(velocity[axis]) < 240:
                        del velocity[axis]
                deadline = time.monotonic() + 0.065 if velocity else None


def main():
    caps = {e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT],
            e.EV_REL: [e.REL_X, e.REL_Y, *AXES, *AXES.values()]}
    while True:
        for path in Path("/sys/class/input").glob("event*/device/uniq"):
            try:
                if path.read_text().strip().lower() != MOUSE:
                    continue
                with closing(InputDevice("/dev/input/" + path.parents[1].name)) as mouse:
                    if mouse.uniq.lower() == MOUSE:
                        with closing(UInput(caps, name="Magic Mouse Momentum")) as output:
                            follow(mouse, output)
            except OSError:
                continue
        time.sleep(2)


if __name__ == "__main__":
    main()
