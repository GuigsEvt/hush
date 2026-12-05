"""Global key listener: reports hotkey down/up and Esc.

The keys offered in the app (fn, right-hand modifiers, function keys) use a listen-only Quartz
event tap, which needs Input Monitoring only and is retried until that permission is granted.
Any other key name (from a hand-edited settings file) falls back to pynput, matched with
dictate.parse_hotkey; pynput also needs Accessibility.
"""

import logging
import threading
import time

import Quartz
from pynput import keyboard

from dictate import parse_hotkey

log = logging.getLogger("hush.keys")

FN_FLAG = 0x800000  # NX_SECONDARYFNMASK
KEYCODE_ESC = 53

# Modifier hotkeys: the device-dependent flag bit set while that exact key is down (IOLLEvent.h).
MODIFIER_BITS = {
    "fn": FN_FLAG, "globe": FN_FLAG,
    "ctrl_l": 0x01, "shift_l": 0x02, "shift_r": 0x04, "cmd_l": 0x08, "cmd_r": 0x10,
    "alt_l": 0x20, "alt_r": 0x40, "ctrl_r": 0x2000,
}
# Plain hotkeys: virtual key codes (Events.h).
KEYCODES = {"f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
            "f9": 101, "f10": 109, "f11": 103, "f12": 111}

KEY_DOWN, KEY_UP, FLAGS_CHANGED = Quartz.kCGEventKeyDown, Quartz.kCGEventKeyUp, Quartz.kCGEventFlagsChanged


def tap_supports(hotkey: str) -> bool:
    return hotkey in MODIFIER_BITS or hotkey in KEYCODES


def hotkey_state(hotkey: str, event_type: int, keycode: int, flags: int, autorepeat: bool) -> bool | None:
    """Whether the hotkey is down after this event, or None when the event says nothing about it."""
    if hotkey in MODIFIER_BITS:
        return bool(flags & MODIFIER_BITS[hotkey]) if event_type == FLAGS_CHANGED else None
    if event_type in (KEY_DOWN, KEY_UP) and keycode == KEYCODES[hotkey] and not autorepeat:
        return event_type == KEY_DOWN
    return None


class KeyListener:
    def __init__(self, hotkey: str, on_hotkey, on_esc, on_error):
        self.hotkey = hotkey.strip().lower()
        self.on_hotkey, self.on_esc, self.on_error = on_hotkey, on_esc, on_error
        self._stopped = threading.Event()
        self._loop = None
        self._pynput = None

    def start(self):
        if tap_supports(self.hotkey):
            threading.Thread(target=self._run_tap, name="key-tap", daemon=True).start()
        else:
            self._start_pynput()

    def stop(self):
        self._stopped.set()
        if self._loop is not None:
            Quartz.CFRunLoopStop(self._loop)
        if self._pynput is not None:
            self._pynput.stop()

    # --- Quartz event tap -----------------------------------------------------

    def _run_tap(self):
        held = False

        def callback(proxy, event_type, event, refcon):
            nonlocal held
            if event_type in (Quartz.kCGEventTapDisabledByTimeout, Quartz.kCGEventTapDisabledByUserInput):
                Quartz.CGEventTapEnable(tap, True)
            else:
                keycode = Quartz.CGEventGetIntegerValueField(event, Quartz.kCGKeyboardEventKeycode)
                if event_type == KEY_DOWN and keycode == KEYCODE_ESC:
                    self.on_esc()
                    return event
                autorepeat = bool(Quartz.CGEventGetIntegerValueField(event, Quartz.kCGKeyboardEventAutorepeat))
                down = hotkey_state(self.hotkey, event_type, keycode, Quartz.CGEventGetFlags(event), autorepeat)
                if down is not None and down != held:
                    held = down
                    self.on_hotkey(down)
            return event

        mask = (Quartz.CGEventMaskBit(FLAGS_CHANGED) | Quartz.CGEventMaskBit(KEY_DOWN)
                | Quartz.CGEventMaskBit(KEY_UP))
        reported = False
        while not self._stopped.is_set():
            # Without Input Monitoring, macOS may still create the tap but never feed it: one made
            # before the grant stays deaf after it. So wait for the permission, then create the tap.
            tap = None
            if Quartz.CGPreflightListenEventAccess():
                tap = Quartz.CGEventTapCreate(Quartz.kCGSessionEventTap, Quartz.kCGHeadInsertEventTap,
                                              Quartz.kCGEventTapOptionListenOnly, mask, callback, None)
            if tap is not None:
                break
            if not reported:  # retried until Input Monitoring is granted
                self.on_error("input_monitoring", "Hush cannot see the keyboard. Grant Input Monitoring.")
                reported = True
            time.sleep(2)
        else:
            return
        source = Quartz.CFMachPortCreateRunLoopSource(None, tap, 0)
        self._loop = Quartz.CFRunLoopGetCurrent()
        Quartz.CFRunLoopAddSource(self._loop, source, Quartz.kCFRunLoopDefaultMode)
        Quartz.CGEventTapEnable(tap, True)
        log.info("key tap active (%s)", self.hotkey)
        if not self._stopped.is_set():
            Quartz.CFRunLoopRun()
        Quartz.CGEventTapEnable(tap, False)

    # --- other keys: pynput ---------------------------------------------------

    def _start_pynput(self):
        target = parse_hotkey(self.hotkey)
        escape_is_hotkey = target == keyboard.Key.esc

        def on_press(key):
            if key == target:
                self.on_hotkey(True)
            elif key == keyboard.Key.esc and not escape_is_hotkey:
                self.on_esc()

        def on_release(key):
            if key == target:
                self.on_hotkey(False)

        self._pynput = keyboard.Listener(on_press=on_press, on_release=on_release)
        self._pynput.start()
