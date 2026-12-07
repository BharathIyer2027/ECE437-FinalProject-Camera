"""Host API for the DHB1 brushed-DC PWM controller and A5 event records."""
from dataclasses import dataclass
import struct

CLOCK_HZ = 100_800_000
UNIT_0P1MS = 10_080
MAX_DURATION_TICKS = CLOCK_HZ
DEFAULT_PWM_HZ = 20_000.0
DEFAULT_WATCHDOG_MS = 150
MAGIC = 0xEC420105


def pwm_divider(pwm_hz=DEFAULT_PWM_HZ):
    if not isinstance(pwm_hz, (int, float)) or pwm_hz <= 0:
        raise ValueError("PWM frequency must be positive")
    divider = max(1, min(65535, round(CLOCK_HZ / (256.0 * float(pwm_hz)))))
    return divider, CLOCK_HZ / (256.0 * divider)


def permille_to_pwm(duty_permille):
    if type(duty_permille) is not int or not 0 <= duty_permille <= 1000:
        raise ValueError("PWM duty must be integer permille in 0..1000")
    return round(duty_permille * 255 / 1000)


@dataclass(frozen=True)
class MotorEvent:
    sequence: int
    run: bool
    direction: int
    continuous: bool
    pwm_duty: int
    duration_0p1ms: int
    applied_ticks: int
    capture_id: int


def decode_events(raw):
    if len(raw) % 32:
        raise ValueError("Motor events must contain whole 32-byte records")
    events = []
    for words in struct.iter_unpack("<8I", raw):
        magic, flags, seq, duty_word, duration_word, lo, hi, capture_id = words
        running = bool(flags & 1)
        direction = (flags >> 1) & 1
        continuous = bool(flags & 4)
        duty = duty_word & 0xFF
        duration = duration_word & 0xFFFF
        if (magic != MAGIC or flags & ~7 or duty_word > 255 or duration_word > 65535 or
                running != bool(duty) or (continuous and duration != 0) or
                (running and not continuous and duration == 0)):
            raise ValueError("Invalid DHB1 PWM command record")
        events.append(MotorEvent(seq, running, direction, continuous, duty, duration,
                                 lo | hi << 32, capture_id))
    return events


class MotorController:
    """PWM bursts and watchdog-guarded continuous tracking through Part 2 endpoints.

    WI0B: arm[0], direction[1], continuous[3], duty permille[17:8].
    WI0C: one-shot duration in okClk ticks; zero in continuous mode.
    WI0D: source capture ID. WI0E: PWM divider and watchdog milliseconds.
    TI40[3] applies/refreshes a command; TI40[4] clears a stopped watchdog fault.
    """
    def __init__(self, board, pwm_hz=DEFAULT_PWM_HZ,
                 watchdog_ms=DEFAULT_WATCHDOG_MS):
        # RTL stores its timeout in 0.1 ms ticks in a 16-bit counter.
        if type(watchdog_ms) is not int or not 1 <= watchdog_ms <= 6553:
            raise ValueError("watchdog_ms must be an integer in 1..6553")
        self.board = board
        self.pwm_div, self.actual_pwm_hz = pwm_divider(pwm_hz)
        self.watchdog_ms = watchdog_ms
        self.board.wire_in(0x0E, (watchdog_ms << 16) | self.pwm_div)
        status = self.status()
        if status["capability"] != 0x23:
            raise RuntimeError("Bitstream lacks DHB1 motor capability 0x23")

    def status(self):
        value, seq, queue = self.board.wire_outs(0x38, 0x39, 0x3A)
        if value >> 24 != 0x23:
            raise RuntimeError("Motor capability changed; reconfigure the expected bitstream")
        return {"capability": value >> 24, "mapped": bool(value & (1 << 23)),
                "active": bool(value & (1 << 22)), "fault": bool(value & (1 << 21)),
                "state": (value >> 19) & 3, "direction": (value >> 18) & 1,
                "duty_permille": (value >> 8) & 0x3FF,
                "event_sequence": seq, "queued_words": queue & 0xFFFF,
                "event_underflows": queue >> 16}

    def safe_off(self):
        """Drop the arm request; the RTL gates EN low immediately."""
        self.board.wire_in(0x0B, 0)

    def clear_fault(self):
        """Clear a stopped watchdog/request fault while holding the motor off."""
        self.board.wire_in(0x0B, 1)
        self.board.wire_in(0x0C, 0)
        self.board.trigger(4)

    def command(self, direction, duty_permille, duration_ticks=0, capture_id=0,
                continuous=False):
        if type(direction) is not int or direction not in (0, 1):
            raise ValueError("direction must be integer 0 or 1")
        permille_to_pwm(duty_permille)
        if type(duration_ticks) is not int or not 0 <= duration_ticks <= MAX_DURATION_TICKS:
            raise ValueError("duration must be 0..1 second in 100.8 MHz ticks")
        if type(continuous) is not bool:
            raise ValueError("continuous must be bool")
        if continuous and duration_ticks:
            raise ValueError("continuous tracking uses watchdog timeout, not a burst duration")
        if not continuous and bool(duty_permille) != bool(duration_ticks):
            raise ValueError("a one-shot PWM burst needs both nonzero duty and duration")
        if type(capture_id) is not int or not 0 <= capture_id < 2**32:
            raise ValueError("capture_id must be an unsigned 32-bit frame ID")
        status = self.status()
        if status["fault"]:
            raise RuntimeError("Motor controller fault is set; stop and clear it explicitly")
        if not status["mapped"]:
            raise RuntimeError("Pmod A motor pins are not mapped in this bitstream")
        duration_0p1ms = (duration_ticks + UNIT_0P1MS - 1) // UNIT_0P1MS
        if duration_0p1ms > 65535:
            raise ValueError("duration exceeds the motor controller range")
        arm = int(duty_permille != 0)
        control = (arm | (direction << 1) | (int(continuous and arm) << 3) |
                   (duty_permille << 8))
        self.board.wire_in(0x0B, control)
        self.board.wire_in(0x0C, 0 if continuous else duration_ticks)
        self.board.wire_in(0x0D, capture_id)
        self.board.trigger(3)

    def read_events(self):
        status = self.status()
        count = status["queued_words"] // 8
        if not count:
            return [], b""
        raw = bytearray(count * 32)
        got = self.board.dev.ReadFromPipeOut(0xA5, raw)
        if got != len(raw):
            raise IOError(f"Short motor event transfer: {got}/{len(raw)}; terminate acquisition")
        return decode_events(raw), bytes(raw)
