"""Bright-target tracking and image-space performance analysis.

Centroids and control requests are software estimates. They do not measure
physical position, motor velocity, or motion latency.
"""
import math
import statistics


def target_centroid(frame, roi, threshold=400, min_pixels=4, max_fraction=0.35,
                   min_contrast=180.0, window_radius=15):
    """Detect the brightest compact target in a 12-bit frame ROI.

    The threshold is an absolute DN floor. A second per-frame contrast test
    requires the peak to exceed the subsampled ROI 95th percentile by
    ``min_contrast``. The centroid uses a thresholded local window around the
    peak, preventing a distant bright object elsewhere in the ROI from
    pulling its location. ROI upper bounds are exclusive.
    """
    import numpy as np
    a = np.asarray(frame)
    if a.ndim != 2 or not a.size:
        raise ValueError("frame must be a nonempty 2D pixel array")
    if len(roi) != 4:
        raise ValueError("ROI must be x0,y0,x1,y1")
    x0, y0, x1, y1 = map(int, roi)
    if not (0 <= x0 < x1 <= a.shape[1] and 0 <= y0 < y1 <= a.shape[0]):
        raise ValueError("ROI lies outside the frame or is empty")
    if not math.isfinite(threshold) or not math.isfinite(min_contrast) or min_contrast < 0:
        raise ValueError("threshold and min_contrast must be finite; contrast must be nonnegative")
    if type(min_pixels) is not int or min_pixels < 1 or not 0 < max_fraction <= 1:
        raise ValueError("invalid target area limits")
    if type(window_radius) is not int or window_radius < 1:
        raise ValueError("window_radius must be a positive integer")

    cut = a[y0:y1, x0:x1].astype(np.float64, copy=False)
    sample = cut[::4, ::4]
    bg_med = float(np.median(sample))
    bg_p95 = float(np.percentile(sample, 95))
    bg_mad = float(np.median(np.abs(sample - bg_med)))
    rel_y, rel_x = np.unravel_index(int(np.argmax(cut)), cut.shape)
    peak = float(cut[rel_y, rel_x])
    contrast = peak - bg_p95
    if peak < threshold:
        return {"valid": False, "reason": "below_brightness_floor", "pixels": 0,
                "peak": peak, "threshold": float(threshold), "background_p95": bg_p95}
    if contrast < min_contrast:
        return {"valid": False, "reason": "insufficient_local_contrast", "pixels": 0,
                "peak": peak, "threshold": bg_p95 + min_contrast, "background_p95": bg_p95}

    py0, py1 = max(0, rel_y-window_radius), min(cut.shape[0], rel_y+window_radius+1)
    px0, px1 = max(0, rel_x-window_radius), min(cut.shape[1], rel_x+window_radius+1)
    patch = cut[py0:py1, px0:px1]
    local_threshold = bg_med + 0.50*(peak-bg_med)
    mask = patch >= local_threshold
    count = int(mask.sum())
    if count < min_pixels:
        return {"valid": False, "reason": "too_few_pixels", "pixels": count,
                "peak": peak, "threshold": local_threshold, "background_p95": bg_p95}
    if count / patch.size > max_fraction:
        return {"valid": False, "reason": "target_ambiguous_or_saturated", "pixels": count,
                "peak": peak, "threshold": local_threshold, "background_p95": bg_p95}
    weights = np.where(mask, np.maximum(patch-local_threshold, 1.0), 0.0)
    total = float(weights.sum())
    yy, xx = np.indices(patch.shape, dtype=np.float64)
    return {"valid": True, "x": x0+px0+float((weights*xx).sum()/total),
            "y": y0+py0+float((weights*yy).sum()/total), "pixels": count,
            "peak": peak, "threshold": local_threshold, "background_p95": bg_p95,
            "background_mad": bg_mad, "contrast": contrast}


def tracking_overlay(frame, target):
    """Build an 8-bit RGB preview with image centerline and target centroid."""
    import numpy as np
    a = np.asarray(frame)
    if a.ndim != 2 or not a.size:
        raise ValueError("frame must be a nonempty 2D pixel array")
    gray = np.clip(a.astype(np.float32)*(255.0/4095.0), 0, 255).astype(np.uint8)
    rgb = np.repeat(gray[:, :, None], 3, axis=2)
    center = (a.shape[1]-1)//2
    rgb[:, center, :] = np.array([0, 255, 0], dtype=np.uint8)
    if target.get("valid"):
        x, y = int(round(target["x"])), int(round(target["y"]))
        if 0 <= x < a.shape[1] and 0 <= y < a.shape[0]:
            rgb[max(0, y-4):min(a.shape[0], y+5), x, :] = [255, 0, 255]
            rgb[y, max(0, x-4):min(a.shape[1], x+5), :] = [255, 0, 255]
    return rgb


def control_request(target_x, frame_width, deadband_px, direction_sign=1,
                    duty_min=95, duty_max=210, kp=0.9):
    """Convert horizontal image error to guarded continuous DC-motor PWM.

    Duty follows the supplied friend project law: 8-bit PWM is clamped to
    95..210 and grows as ``95 + kp*(abs(error)-deadband)``. Direction 0 is
    selected for positive signed error. ``direction_sign`` must be calibrated
    for the actual camera/motor orientation before hardware tracking.
    """
    if not all(math.isfinite(v) for v in (target_x, deadband_px, kp)):
        raise ValueError("target, deadband and kp must be finite")
    if type(frame_width) is not int or frame_width <= 0 or not 0 <= target_x < frame_width:
        raise ValueError("invalid target or frame width")
    if type(direction_sign) is not int or direction_sign not in (-1, 1):
        raise ValueError("direction_sign must be -1 or 1")
    if not 0 <= deadband_px < frame_width/2 or not 1 <= duty_min <= duty_max <= 255 or kp < 0:
        raise ValueError("invalid deadband or PWM bounds/gain")
    error = target_x-(frame_width-1)/2
    if abs(error) <= deadband_px:
        return {"error_px": error, "run": False, "direction": 0,
                "pwm_duty": 0, "duty_permille": 0, "duration_ticks": 0,
                "continuous": False}
    signed_error = direction_sign*error
    pwm = int(min(duty_max, max(duty_min, round(duty_min + kp*(abs(error)-deadband_px)))))
    # The endpoint carries permille. The RTL maps this back to an 8-bit duty.
    permille = round(pwm*1000/255)
    return {"error_px": error, "run": True, "direction": 0 if signed_error > 0 else 1,
            "pwm_duty": pwm, "duty_permille": permille, "duration_ticks": 0,
            "continuous": True}


def tracking_control_request(target_x, frame_width, deadband_px, clock_hz=100_800_000,
                             direction_sign=1, duty_min=95, duty_max=210, kp=0.9):
    """Compatibility wrapper for the frame-driven continuous PWM controller."""
    if type(clock_hz) is not int or clock_hz <= 0:
        raise ValueError("clock_hz must be a positive integer")
    return control_request(target_x, frame_width, deadband_px, direction_sign,
                           duty_min, duty_max, kp)


def tracking_metrics(rows, clock_hz=100_800_000):
    valid = [r for r in rows if r.get("valid")]
    errors = [float(r["error_px"]) for r in valid if r.get("error_px") is not None]
    elapsed = ((rows[-1]["capture_eof_ticks"]-rows[0]["capture_eof_ticks"])/clock_hz
               if len(rows) > 1 else 0.0)
    if elapsed < 0:
        raise ValueError("frame timestamps are nonmonotonic")
    ordered = sorted(abs(e) for e in errors)
    return {"frames": len(rows), "valid_targets": len(valid),
            "loss_fraction": (len(rows)-len(valid))/len(rows) if rows else None,
            "valid_target_rate_hz": (len(valid)-1)/elapsed if len(valid)>1 and elapsed>0 else None,
            "rms_error_px": math.sqrt(statistics.mean(e*e for e in errors)) if errors else None,
            "mean_abs_error_px": statistics.mean(map(abs, errors)) if errors else None,
            "p95_abs_error_px": ordered[min(len(ordered)-1, math.ceil(.95*len(ordered))-1)] if ordered else None,
            "timestamp_semantics": "capture EOF, not exposure"}


def latency_ms(capture_ticks, applied_ticks, clock_hz=100_800_000):
    """Difference from capture EOF to FPGA applied-command marker, in ms."""
    if applied_ticks < capture_ticks or clock_hz <= 0:
        raise ValueError("applied event must follow capture EOF and clock must be positive")
    return (applied_ticks-capture_ticks)*1000.0/clock_hz


def associate_motor_events(rows, events, clock_hz=100_800_000):
    """Join applied A5 events to source frames by explicit capture ID."""
    by_capture = {}
    for event in events:
        cid = int(event["capture_id"] if isinstance(event, dict) else event.capture_id)
        if cid in by_capture:
            raise ValueError(f"multiple applied-command events for capture ID {cid}")
        by_capture[cid] = event
    joined = []
    for row in rows:
        cid = int(row["capture_id"])
        event = by_capture.get(cid)
        item = dict(row)
        if event is None:
            item["applied_command"] = None
        else:
            ticks = int(event["applied_ticks"] if isinstance(event, dict) else event.applied_ticks)
            if ticks < row["capture_eof_ticks"]:
                raise ValueError(f"motor event for capture {cid} predates its frame EOF")
            item["applied_command"] = event.__dict__ if hasattr(event, "__dict__") else event
            item["frame_to_command_ms"] = latency_ms(row["capture_eof_ticks"], ticks, clock_hz)
        joined.append(item)
    return joined


def latency_summary(joined, motor_enabled=True):
    values = [r["frame_to_command_ms"] for r in joined if "frame_to_command_ms" in r]
    ordered = sorted(values)
    return {"motor_enabled": bool(motor_enabled), "matched_commands": len(values),
            "unmatched_valid_frames": sum(bool(r.get("motor_request", {}).get("run")) and
                                           r.get("applied_command") is None
                                           for r in joined) if motor_enabled else None,
            "mean_frame_to_command_ms": statistics.mean(values) if values else None,
            "stdev_frame_to_command_ms": statistics.pstdev(values) if values else None,
            "min_frame_to_command_ms": min(values) if values else None,
            "max_frame_to_command_ms": max(values) if values else None,
            "p95_frame_to_command_ms": ordered[min(len(ordered)-1, math.ceil(.95*len(ordered))-1)] if ordered else None,
            "motion_delay_measured": False}
