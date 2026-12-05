"""Hotkey state machine: hold to talk, double-tap to lock, Esc to cancel.

Pure logic with injected timestamps (seconds), so it is testable without a
keyboard. Each method returns the list of actions the caller must perform:

  start    begin recording (always on key down, so no audio is lost)
  lock     recording continues without holding the key
  stop     stop recording, transcribe and paste
  discard  stop recording and drop the audio (isolated short tap)
  cancel   stop recording, keep the audio as a dismissed dictation (Esc)
"""

IDLE, HOLDING, TAP_PENDING, LOCKED = "idle", "holding", "tap_pending", "locked"


class HotkeyMachine:
    def __init__(self, tap_max: float = 0.25, double_tap_window: float = 0.3,
                 double_tap_lock: bool = True):
        self.tap_max = tap_max
        self.double_tap_window = double_tap_window
        self.double_tap_lock = double_tap_lock
        self.reset()

    def reset(self):
        self.state = IDLE
        self._down_at = 0.0
        # Time after which a pending first tap is discarded; None when no tap is pending.
        self.deadline: float | None = None

    def key_down(self, t: float) -> list[str]:
        if self.state == IDLE:
            self.state, self._down_at = HOLDING, t
            return ["start"]
        if self.state == TAP_PENDING:
            if t <= self.deadline:
                self.state, self.deadline = LOCKED, None
                return ["lock"]
            # The timer did not fire in time: drop the old tap, this press starts over.
            self.reset()
            self.state, self._down_at = HOLDING, t
            return ["discard", "start"]
        if self.state == LOCKED:
            self.reset()
            return ["stop"]
        return []  # HOLDING: key repeat

    def key_up(self, t: float) -> list[str]:
        if self.state != HOLDING:
            return []  # release of the locking or unlocking press
        if t - self._down_at >= self.tap_max:
            self.reset()
            return ["stop"]
        if self.double_tap_lock:
            self.state, self.deadline = TAP_PENDING, t + self.double_tap_window
            return []
        self.reset()
        return ["discard"]

    def timeout(self, t: float) -> list[str]:
        if self.state == TAP_PENDING and t > self.deadline:
            self.reset()
            return ["discard"]
        return []

    def escape(self) -> list[str]:
        if self.state == IDLE:
            return []
        self.reset()
        return ["cancel"]
