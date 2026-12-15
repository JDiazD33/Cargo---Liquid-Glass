#!/usr/bin/env python3
"""Render a sculpted glass emblem in a studio-lit acoustic ripple field."""
from __future__ import annotations

import argparse
from contextlib import contextmanager, ExitStack
import ctypes
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import wave

import numpy as np
from PIL import Image, ImageChops, ImageOps

from liquid_glass_wave import WaveSimulation


LIMITS = {
    "freq_hz": (20.0, 240.0),
    "amplitude": (0.1, 3.0),
    "viscosity": (0.05, 1.0),
    "dispersion": (0.0, 3.0),
}
DEFAULTS = {
    "freq_hz": 68.0,
    "amplitude": 1.25,
    "viscosity": 0.34,
    "dispersion": 1.0,
    "harmonic_ratio": 0.22,
    "palette": "liquid-glass",
}

# Linear RGB light colors: room fill, key softbox, left strip, right strip, rim.
PALETTES = {
    "liquid-glass": (
        (0.62, 0.75, 1.0), (0.87, 0.96, 1.0), (0.23, 0.63, 1.0),
        (0.84, 0.72, 1.0), (0.67, 0.86, 1.0),
    ),
    "cyan-magenta": (
        (0.46, 0.46, 1.0), (0.81, 0.94, 1.0), (0.025, 0.80, 1.0),
        (1.0, 0.035, 0.43), (0.69, 0.67, 1.0),
    ),
    "rainbow-77": (
        (0.70, 0.46, 0.93), (1.0, 0.88, 0.70), (0.13, 0.91, 0.85),
        (1.0, 0.29, 0.084), (0.85, 0.73, 1.0),
    ),
    "cyan-lab": (
        (0.29, 0.65, 0.82), (0.66, 0.92, 1.0), (0.018, 0.80, 1.0),
        (0.25, 1.0, 0.81), (0.33, 0.91, 1.0),
    ),
    "cobalt": (
        (0.035, 0.12, 0.64), (0.56, 0.78, 1.0), (0.018, 0.22, 1.0),
        (0.090, 0.17, 0.83), (0.25, 0.56, 1.0),
    ),
    "amethyst": (
        (0.23, 0.065, 0.43), (0.96, 0.71, 1.0), (0.72, 0.20, 1.0),
        (0.49, 0.24, 1.0), (0.65, 0.32, 1.0),
    ),
    "jade": (
        (0.055, 0.37, 0.16), (0.64, 1.0, 0.79), (0.045, 1.0, 0.47),
        (0.44, 0.86, 0.13), (0.18, 0.84, 0.49),
    ),
    "amber": (
        (0.52, 0.28, 0.073), (1.0, 0.83, 0.58), (1.0, 0.65, 0.16),
        (0.94, 0.39, 0.11), (1.0, 0.68, 0.27),
    ),
}
COLOR_BATHS = {"cobalt", "amethyst", "jade", "amber"}

ACCENTS = str.maketrans("áéíóúü", "aeiouu")
EXPLICIT_HZ = re.compile(r"(\d+(?:\.\d+)?)\s*hz\b")
WAV_WINDOW = 4096
WAV_BLOCK = 32768
PCM_FORMATS = {1: ("u1", 128.0), 2: ("<i2", 32768.0), 4: ("<i4", 2147483648.0)}
SOURCE_DIR = os.path.dirname(os.path.realpath(__file__))
_METAL_LOCK = threading.Lock()
_METAL_LIBRARY = None
OIL_INDICES = (1.448, 1.456, 1.464)
GLASS_ABSORPTION = (0.33, 0.14, 0.065)
DOF_DISK = (
    (1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0),
    (0.7071, 0.7071), (-0.7071, 0.7071), (0.7071, -0.7071), (-0.7071, -0.7071),
    (0.43, 0.0), (-0.43, 0.0), (0.0, 0.43), (0.0, -0.43),
)


def parse_prompt(prompt: str) -> dict[str, float | str]:
    """Translate Spanish or English acoustic and lighting cues to render settings."""
    words = re.sub(r"(?<=\d),(?=\d)", ".", prompt.casefold().translate(ACCENTS))
    settings = DEFAULTS.copy()

    explicit = EXPLICIT_HZ.search(words)
    if explicit:
        low, high = LIMITS["freq_hz"]
        settings["freq_hz"] = min(high, max(low, float(explicit[1])))
    elif re.search(r"\b(?:sub[ -]?graves?|sub[ -]?bass|subsonic)\b", words):
        settings["freq_hz"] = 32.0
    elif re.search(r"\b(?:graves?|bajos?|bass|low[ -]?(?:end|frequency|tones?))\b", words):
        settings["freq_hz"] = 58.0
    elif re.search(r"\b(?:agud[oa]s?|treble|high[ -]?(?:pitched|frequency|tones?))\b", words):
        settings["freq_hz"] = 185.0

    if re.search(r"\b(?:fuertes?|potentes?|strong|powerful|heavy|intens[oa]s?|intense)\b", words):
        settings["amplitude"] = 2.35
    elif re.search(r"\b(?:sutil(?:es)?|suaves?|subtle|delicad[oa]s?|gentle|soft)\b", words):
        settings["amplitude"] = 0.62

    if re.search(r"\b(?:sin|no|without)\s+(?:chromatic\s+)?(?:dispersion|prism[as]?)\b", words):
        settings["dispersion"] = 0.0
    elif re.search(r"\b(?:prism(?:a|as|atic)?|cromatic[oa]s?|chromatic|dispersion)\b", words):
        settings["dispersion"] = 1.9
        if re.search(r"\b(?:much[oa]|alta|maxima|lots?\s+of|a\s+lot\s+of|high|maximum|strong)\b", words):
            settings["dispersion"] = 2.7
        elif re.search(r"\b(?:poca|baja|ligera|low|slight|subtle|sutil)\b", words):
            settings["dispersion"] = 0.65

    cyan = re.search(r"\b(?:cian|cyan)\b", words)
    if cyan and re.search(r"\bmagenta\b", words):
        settings["palette"] = "cyan-magenta"
    elif re.search(r"\b(?:arco[ -]?iris|rainbow(?:-77)?|apple\s*tv)\b", words):
        settings["palette"] = "rainbow-77"
    elif re.search(r"\b(?:cobalto|cobalt)\b", words):
        settings["palette"] = "cobalt"
    elif re.search(r"\b(?:amatista|amethyst)\b", words):
        settings["palette"] = "amethyst"
    elif re.search(r"\bjade\b", words):
        settings["palette"] = "jade"
    elif re.search(r"\b(?:ambar|amber)\b", words):
        settings["palette"] = "amber"
    elif cyan or re.search(r"\b(?:laboratorio|lab(?:oratory)?)\b", words):
        settings["palette"] = "cyan-lab"
    return settings


class _PcmWaveReader(wave.Wave_read):
    """Accept the extensible PCM header as well on Python 3.9."""

    def _read_fmt_chunk(self, chunk) -> None:
        common = chunk.read(16)
        if len(common) != 16:
            raise EOFError("incomplete WAV format header")
        tag = int.from_bytes(common[:2], "little")
        bits = int.from_bytes(common[14:16], "little")
        if tag in (1, 0xFFFE) and bits not in (8, 16, 32):
            raise wave.Error("expected 8-, 16-, or 32-bit PCM")
        chunk.seek(0)
        if tag != 0xFFFE:
            super()._read_fmt_chunk(chunk)
            return

        header = chunk.read(40)
        pcm_guid = bytes.fromhex("0100000000001000800000aa00389b71")
        if (
            len(header) != 40
            or int.from_bytes(header[16:18], "little") < 22
            or header[24:40] != pcm_guid
        ):
            raise wave.Error("only integer PCM WAV audio is supported")
        self._nchannels = int.from_bytes(header[2:4], "little")
        self._framerate = int.from_bytes(header[4:8], "little")
        if not self._nchannels:
            raise wave.Error("WAV file must have at least one channel")
        self._sampwidth = bits // 8
        self._framesize = self._nchannels * self._sampwidth
        self._comptype = "NONE"
        self._compname = "not compressed"


def _read_mono(audio: wave.Wave_read, count: int) -> np.ndarray:
    width = audio.getsampwidth()
    if audio.getcomptype() != "NONE" or width not in PCM_FORMATS:
        raise ValueError("expected an 8-, 16-, or 32-bit integer PCM WAV file")
    dtype, scale = PCM_FORMATS[width]
    channels = audio.getnchannels()
    raw = audio.readframes(count)
    if len(raw) != count * channels * width:
        raise ValueError("incomplete PCM data in WAV file")
    if width > 1 and not np.little_endian:
        dtype = dtype.replace("<", ">")  # wave yields native-endian samples.
    samples = np.frombuffer(raw, dtype=dtype).reshape(-1, channels)
    mono = samples.mean(axis=1, dtype=np.float32)
    if width == 1:
        mono -= 128.0
    mono /= scale
    return mono


def _loudest_wav_window(audio: wave.Wave_read) -> np.ndarray:
    """Find the maximum-RMS mono window at single-frame steps in bounded memory."""
    block = min(WAV_BLOCK, max(1, (1024 * 1024) // (audio.getnchannels() * audio.getsampwidth())))
    remaining = audio.getnframes()
    overlap = np.empty(0, dtype=np.float32)
    best_window = overlap
    best_energy = -1.0

    while remaining:
        count = min(block, remaining)
        mono = _read_mono(audio, count)
        remaining -= count
        segment = np.concatenate((overlap, mono))

        if segment.size >= WAV_WINDOW:
            # For equal-length windows, maximizing sum of squares maximizes RMS.
            prefix = np.empty(segment.size + 1, dtype=np.float64)
            prefix[0] = 0.0
            np.cumsum(np.square(segment), dtype=np.float64, out=prefix[1:])
            energy = prefix[WAV_WINDOW:] - prefix[:-WAV_WINDOW]
            start = int(energy.argmax())
            if energy[start] > best_energy:
                best_window = segment[start:start + WAV_WINDOW].copy()
                best_energy = float(energy[start])
        overlap = segment[-(WAV_WINDOW - 1):].copy()

    # Short recordings use all the available frames.
    return best_window if best_energy >= 0.0 else overlap


def analyze_wav(path: str | os.PathLike) -> dict[str, float]:
    """Return dominant Hz, amplitude from 20–80 Hz RMS, and 250–4000 Hz power share."""
    with _PcmWaveReader(os.fspath(path)) as audio:
        rate = audio.getframerate()
        if rate <= 0:
            raise ValueError("WAV sample rate must be positive")
        signal = _loudest_wav_window(audio)
    if not signal.size:
        raise ValueError("WAV file has no samples")
    return _analyze_samples(signal, rate)


def _analyze_samples(signal: np.ndarray, rate: int) -> dict[str, float]:
    quiet = {"freq_hz": DEFAULTS["freq_hz"], "amplitude": 0.1, "harmonic_ratio": 0.0}
    if signal.size < 4:
        return quiet

    signal -= signal.mean()
    hann = np.hanning(signal.size).astype(np.float32)
    fft_size = 4 * WAV_WINDOW
    spectrum = np.fft.rfft(signal * hann, n=fft_size)
    power = np.square(np.abs(spectrum)).astype(np.float32, copy=False)
    power[0] = 0.0
    if power.max() <= 1e-16:
        return quiet

    peak = int(power.argmax())
    offset = 0.0
    if 1 < peak < power.size - 1:
        left, center, right = np.log(np.maximum(power[peak - 1:peak + 2], 1e-30))
        curvature = float(left + right - 2.0 * center)
        if curvature < 0.0:
            offset = float(np.clip(0.5 * (left - right) / curvature, -0.5, 0.5))

    bins = np.fft.rfftfreq(fft_size, 1.0 / rate)
    power[1:-1] *= 2.0  # The one-sided spectrum has two conjugate bins except at DC and Nyquist.
    sub_power = float(power[(bins >= 20.0) & (bins <= 80.0)].sum())
    mid_power = float(power[(bins >= 250.0) & (bins <= 4000.0)].sum())
    sub_rms = math.sqrt(sub_power / (fft_size * float(np.dot(hann, hann))))
    return {
        "freq_hz": (peak + offset) * rate / fft_size,
        "amplitude": min(3.0, max(0.1, 4.25 * sub_rms)),
        "harmonic_ratio": mid_power / float(power.sum()),
    }


def _animation_audio(audio: wave.Wave_read, time: float) -> dict[str, float | bool]:
    """Sample a centered Hann/FFT window at the exact time of one video frame."""
    rate, length = audio.getframerate(), audio.getnframes()
    center = round(time * rate)
    if center >= length:
        return {**_analyze_samples(np.empty(0, dtype=np.float32), rate), "audible": False}
    start = max(0, center - WAV_WINDOW // 2)
    count = min(length, center + WAV_WINDOW // 2) - start
    audio.setpos(start)
    signal = _read_mono(audio, count)
    audible = np.max(np.abs(signal), initial=0.0) > 1e-4
    return {**_analyze_samples(signal, rate), "audible": audible}


def _squared_edt(features: np.ndarray) -> np.ndarray:
    """Exact squared Euclidean distance to a nonempty set of feature pixels."""
    height, width = features.shape
    rows = np.flatnonzero(features.any(axis=1))
    columns = np.arange(width, dtype=np.int32)
    rows_with_features = features[rows]

    # First separable pass. With binary costs the closest site on each side suffices.
    left = np.where(rows_with_features, columns, -width)
    right = np.where(rows_with_features, columns, 2 * width)
    np.maximum.accumulate(left, axis=1, out=left)
    np.minimum.accumulate(right[:, ::-1], axis=1, out=right[:, ::-1])
    np.subtract(columns, left, out=left)
    np.subtract(right, columns, out=right)
    np.minimum(left, right, out=left)
    np.square(left, out=left)
    horizontal = np.ascontiguousarray(left.T)
    del rows_with_features, left, right

    # Second pass: Felzenszwalb–Huttenlocher's lower envelope of parabolas.
    # Each crossing is the first integer row where the new site wins a tie.
    sites = rows.tolist()
    next_sites = sites[1:]
    sites_squared = [row * row for row in sites]
    locations = [0] * len(sites)
    offsets = [0] * len(sites)
    starts = [0] * len(sites)
    result = np.empty((width, height), dtype=np.float32)

    for column, costs in enumerate(horizontal):
        lifted = [cost + square for cost, square in zip(costs.tolist(), sites_squared)]
        end = 0
        locations[0] = sites[0]
        offsets[0] = lifted[0]
        starts[0] = -height
        for site, offset in zip(next_sites, lifted[1:]):
            while True:
                denominator = 2 * (site - locations[end])
                start = (offset - offsets[end] + denominator - 1) // denominator
                if end == 0 or start > starts[end]:
                    break
                end -= 1
            end += 1
            locations[end] = site
            offsets[end] = offset
            starts[end] = start

        active = 0
        strip = [0] * height
        for row in range(height):
            while active < end and row >= starts[active + 1]:
                active += 1
            site = locations[active]
            strip[row] = row * (row - 2 * site) + offsets[active]
        result[column] = strip
    return result.T


def _logo_geometry(path: str | os.PathLike, resolution: int,
                   logo_relief: bool = False) -> tuple[np.ndarray, np.ndarray | None]:
    """Center a silhouette and, optionally, align its luminance as a relief map."""
    with Image.open(path) as source:
        source.draft(None, (2 * resolution, 2 * resolution))
        image = ImageOps.exif_transpose(source)
        image.thumbnail((2 * resolution, 2 * resolution), Image.Resampling.LANCZOS)
        alpha = image.convert("RGBA").getchannel("A")
        alpha_min, alpha_max = alpha.getextrema()
        if alpha_max == 0:
            raise ValueError("logo is fully transparent")
        if logo_relief and alpha_min == alpha_max:
            raise ValueError("--logo-relief needs a logo with a transparent silhouette")

        if alpha_min < alpha_max:
            coverage = alpha
            threshold = (alpha_max + 1) // 2
        else:
            luminance = image.convert("L")
            width, height = luminance.size
            border = np.concatenate((
                np.asarray(luminance.crop((0, 0, width, 1))).ravel(),
                np.asarray(luminance.crop((0, height - 1, width, height))).ravel(),
                np.asarray(luminance.crop((0, 0, 1, height))).ravel(),
                np.asarray(luminance.crop((width - 1, 0, width, height))).ravel(),
            ))
            background = int(np.median(border))
            coverage = ImageChops.difference(luminance, Image.new("L", luminance.size, background))
            threshold = max(1, (coverage.getextrema()[1] + 1) // 2)

        lookup = [0] * threshold + [255] * (256 - threshold)
        bounds = coverage.point(lookup).getbbox()
        if bounds is None:
            raise ValueError("logo has no silhouette in its alpha or luminance channel")
        coverage = coverage.crop(bounds)
        relief = image.convert("L").crop(bounds) if logo_relief else None

    span = max(1, min(resolution - 1, round(resolution * 0.62)))
    scale = span / max(coverage.size)
    width, height = (max(1, round(dimension * scale)) for dimension in coverage.size)
    mask = np.asarray(coverage.resize((width, height), Image.Resampling.LANCZOS)) >= threshold
    if not mask.any():
        raise ValueError("logo silhouette is too thin at the selected resolution")
    canvas = np.zeros((resolution, resolution), dtype=bool)
    left, top = (resolution - width) // 2, (resolution - height) // 2
    area = np.s_[top:top + height, left:left + width]
    canvas[area] = mask
    relief_grid = None
    if relief is not None:
        relief_grid = np.zeros(canvas.shape, dtype=np.float32)
        relief_grid[area] = np.asarray(relief.resize((width, height), Image.Resampling.LANCZOS), dtype=np.float32) / 255.0
    return canvas, relief_grid


def compute_logo_sdf(path: str | os.PathLike, resolution: int, *, smooth: bool = True) -> np.ndarray:
    """Return exact signed pixel-center distances scaled to a two-unit-wide canvas."""
    mask, _ = _logo_geometry(path, resolution)
    return _signed_logo_distance(mask, resolution, smooth)


def _signed_logo_distance(mask: np.ndarray, resolution: int, smooth: bool) -> np.ndarray:
    outside = _squared_edt(mask)
    inside = _squared_edt(~mask)
    np.sqrt(outside, out=outside)
    np.sqrt(inside, out=inside)
    distance = outside - inside
    if smooth:
        # Place the interface halfway across boundary pixels, then soften the raster staircase.
        distance += np.where(mask, np.float32(0.5), np.float32(-0.5))
        padded = np.pad(distance, 1, mode="edge")
        horizontal = (padded[:, :-2] + 6.0 * padded[:, 1:-1] + padded[:, 2:]) * 0.125
        distance = (horizontal[:-2] + 6.0 * horizontal[1:-1] + horizontal[2:]) * 0.125
    distance *= 2.0 / resolution
    return distance


def _capsule_sdf(x, y, ax, ay, bx, by, radius) -> np.ndarray:
    dx, dy = bx - ax, by - ay
    px, py = x - ax, y - ay
    along = np.clip((px * dx + py * dy) / (dx * dx + dy * dy), 0.0, 1.0)
    return np.hypot(px - along * dx, py - along * dy) - radius


def procedural_emblem_sdf(x: np.ndarray, y: np.ndarray) -> np.ndarray:
    """Return the distance field of a tilted eighth note and a transducer ring."""
    tilt = 0.24
    u = x * math.cos(tilt) + y * math.sin(tilt)
    v = y * math.cos(tilt) - x * math.sin(tilt)
    head_x, head_y = u + 0.094, v - 0.181
    head_u = 0.966 * head_x - 0.259 * head_y
    head_v = 0.259 * head_x + 0.966 * head_y
    note = (np.hypot(head_u / 0.144, head_v / 0.103) - 1.0) * 0.103
    np.minimum(note, _capsule_sdf(u, v, 0.020, 0.174, 0.020, -0.251, 0.032), out=note)
    flag = (
        (0.020, -0.251, 0.076, -0.191, 0.029),
        (0.076, -0.191, 0.172, -0.140, 0.032),
        (0.172, -0.140, 0.209, -0.087, 0.029),
        (0.209, -0.087, 0.205, -0.038, 0.023),
    )
    for segment in flag:
        np.minimum(note, _capsule_sdf(u, v, *segment), out=note)
    ring = np.abs(np.hypot(x, y) - 0.490) - 0.027
    return np.minimum(note, ring, out=note)


def _smoothstep(value: np.ndarray) -> np.ndarray:
    t = np.clip(value, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _height_field(x, y, distance, freq_hz, amplitude, viscosity, harmonic_ratio,
                  time_phase=0.0, wave_surface=None, relief=None):
    radius = np.hypot(x, y)
    angle = np.arctan2(y, x)
    depth = np.maximum(-distance, 0.0)
    oil_distance = np.maximum(distance, 0.0)
    glass = _smoothstep(depth / 0.027)

    if wave_surface is None:
        # Scene units absorb the wave speed and the scale of the oil bath.
        wave_number = math.tau * (1.5 + freq_hz / 21.0)
        phase = wave_number * np.hypot(radius, 0.012) - time_phase
        damping = np.exp(-(0.48 + 2.2 * viscosity) * radius)
        radial = np.cos(phase + 0.52) + (0.11 + 0.28 * harmonic_ratio) * np.cos(1.63 * phase - 0.42)
        mode = max(3, round(3.0 + freq_hz / 23.0))
        faraday = np.cos(mode * angle + 0.41) * np.sin(0.86 * phase - 0.22)
        faraday *= np.square(radius / (radius + 0.22))
        waves = amplitude * 0.009 * damping * (radial + (0.63 + 0.55 * harmonic_ratio) * faraday)
        waves *= 1.0 - 0.89 * glass

        angular_shift = 0.79 * np.cos(3.0 * angle) * np.square(radius / (radius + 0.025))
        diffracted = np.cos(1.15 * wave_number * oil_distance + angular_shift - 0.68 * time_phase)
        diffracted *= np.exp(-(11.0 + 19.0 * viscosity) * oil_distance)
        waves += 0.0036 * amplitude * diffracted * (1.0 - glass)
    else:
        # The optical surface joins the meniscus before it reaches the rigid wall.
        waves = wave_surface * _smoothstep(oil_distance / 0.024)

    # The flat continuation under the glass makes the meniscus join the bevel smoothly.
    meniscus = 0.010 * np.exp(1.0 - np.hypot(1.0, oil_distance / 0.018))
    bevel = 0.043 * _smoothstep(depth / 0.046)
    dome = 0.010 * np.square(depth / (depth + 0.057))
    if relief is not None:
        dome += 0.046 * relief * glass
    return waves + meniscus + bevel + dome, glass, radius


def sample_studio_env(u: np.ndarray, v: np.ndarray, palette: str, channel: int) -> np.ndarray:
    """Sample one channel of a linear HDR studio with large softboxes and strip lights."""
    fill, key, left, right, _ = PALETTES[palette]
    horizontal = 0.936 * u + 0.352 * v
    vertical = 0.936 * v - 0.352 * u

    ambient = (0.013 + 0.047 * np.exp(-0.92 * (u * u + v * v))) * fill[channel]
    key_profile = np.square((horizontal + 0.16) / 0.88)
    softbox = np.exp(-np.square((vertical + 0.72) / 0.117) - key_profile * key_profile)
    left_strip = np.exp(-np.square((horizontal + 0.67 + 0.17 * vertical) / 0.19)
                        - np.square((vertical + 0.03) / 0.77))
    right_strip = np.exp(-np.square((horizontal - 0.62 - 0.12 * vertical) / 0.157)
                         - np.square((vertical - 0.12) / 0.79))
    lower = np.exp(-np.square((vertical - 0.64) / 0.11) - np.square((horizontal - 0.10) / 0.66))
    light = ambient + 2.05 * key[channel] * softbox + 1.30 * left[channel] * left_strip
    light += 1.18 * right[channel] * right_strip + 0.49 * key[channel] * lower

    if palette == "rainbow-77":
        # Additional offset softboxes give the spectrum spatial separation.
        for center, color in ((-0.32, (0.13, 0.30, 1.0)),
                              (0.02, (0.77, 0.11, 0.85)),
                              (0.32, (1.0, 0.68, 0.10))):
            band = np.square((horizontal - center) / 0.14) + np.square((vertical + 0.21) / 0.69)
            light += 0.31 * color[channel] * np.exp(-band)
    return light


def _layered_projection(ray_x, ray_y, ray_z, normal_x, normal_y, lens, thickness,
                        surface_index, oil_index, absorption):
    # A gently recessed back face steers the internal ray before it continues in oil.
    back_x, back_y = -0.24 * lens * normal_x, -0.24 * lens * normal_y
    back_z = 1.0 / np.sqrt(1.0 + back_x * back_x + back_y * back_y)
    back_x *= back_z
    back_y *= back_z
    incidence = np.clip(-(ray_x * back_x + ray_y * back_y + ray_z * back_z), 0.0, 1.0)
    ratio = surface_index / oil_index
    discriminant = 1.0 - np.square(ratio) * (1.0 - np.square(incidence))
    bend = ratio * incidence - np.sqrt(np.maximum(discriminant, 0.0))
    exit_z = ratio * ray_z + bend * back_z

    glass_path = thickness * lens / np.maximum(-ray_z, 0.001)
    oil_path = (0.83 - thickness * lens) / np.maximum(-exit_z, 0.001)
    shift_x = glass_path * ray_x + oil_path * (ratio * ray_x + bend * back_x)
    shift_y = glass_path * ray_y + oil_path * (ratio * ray_y + bend * back_y)
    interface = np.square((surface_index - oil_index) / (surface_index + oil_index))
    interface += (1.0 - interface) * np.power(1.0 - incidence, 5)
    transmission = np.where(discriminant >= 0.0, 1.0 - interface * lens, 0.0)
    transmission *= np.exp(-absorption * glass_path)
    return shift_x, shift_y, transmission


def _shade_strip(x, y, distance, step, indices, palette, freq_hz, amplitude, viscosity,
                 harmonic_ratio, time_phase=0.0, wave_surface=None, thickness=0.0, relief=None,
                 light_offset=(0.0, 0.0)):
    height, glass, radius = _height_field(x, y, distance, freq_hz, amplitude,
                                        viscosity, harmonic_ratio, time_phase, wave_surface, relief)
    slope_y, slope_x = np.gradient(height, step, step)
    focus = -np.gradient(slope_x, step, axis=1) - np.gradient(slope_y, step, axis=0)
    caustic = 1.0 - np.exp(-np.maximum(focus - 1.15, 0.0) / 19.0)
    caustic *= 0.40 + 0.60 * np.exp(-np.abs(distance) / 0.43)

    # Orthographic incident ray I=(0,0,-1), with surface facing the camera.
    cos_incident = 1.0 / np.sqrt(1.0 + slope_x * slope_x + slope_y * slope_y)
    normal_x, normal_y = -slope_x * cos_incident, -slope_y * cos_incident
    sin_squared = np.maximum(1.0 - cos_incident * cos_incident, 0.0)
    grazing = 1.0 - cos_incident
    fresnel = 0.042 + 0.958 * np.square(np.square(grazing)) * grazing
    reflection_u = 0.56 * x + 1.03 * (2.0 * cos_incident * normal_x)
    reflection_v = 0.56 * y + 1.03 * (2.0 * cos_incident * normal_y)
    light_u, light_v = light_offset
    reflection_u += light_u
    reflection_v += light_v
    transmission_u, transmission_v = x + 0.52 * light_u, y + 0.52 * light_v
    vignette = 1.0 - 0.68 * _smoothstep((radius - 0.37) / 0.93)

    rim = np.exp(-np.square((distance + 0.008) / 0.023))
    rim *= (0.18 + 0.82 * np.sqrt(sin_squared)) * (0.31 + 0.69 * np.abs(0.64 * normal_x - 0.77 * normal_y))
    if palette in COLOR_BATHS:
        transmitted_weight = (1.0 - fresnel) * (0.082 + 0.51 * glass)
        reflected_weight = fresnel * (0.30 + 0.70 * glass)
        bath_fill = 0.022 + 0.019 * np.exp(-2.0 * radius * radius) + 0.016 * glass
    else:
        transmitted_weight = (1.0 - fresnel) * (0.34 + 0.25 * glass)
        reflected_weight = fresnel
        bath_fill = 0.0
    caustic_weight = caustic * (0.048 + 0.034 * glass)
    rim_color = PALETTES[palette][-1]
    rgb = np.empty((*height.shape, 3), dtype=np.float32)
    lens = _smoothstep(np.maximum(-distance, 0.0) / 0.015) if thickness > 0.0 else None

    for channel, index in enumerate(indices):
        oil = OIL_INDICES[channel]
        surface_index = index if lens is None else oil + (index - oil) * lens
        eta = 1.0 / surface_index
        normal_weight = eta * cos_incident - np.sqrt(1.0 - eta * eta * sin_squared)
        ray_z = -eta + normal_weight * cos_incident
        if lens is None:
            shift = -0.83 * normal_weight / ray_z
            through = sample_studio_env(transmission_u + shift * normal_x,
                                        transmission_v + shift * normal_y, palette, channel)
        else:
            shift_x, shift_y, transmission = _layered_projection(
                normal_weight * normal_x, normal_weight * normal_y, ray_z, normal_x, normal_y,
                lens, thickness, surface_index, oil, GLASS_ABSORPTION[channel],
            )
            through = sample_studio_env(transmission_u + shift_x, transmission_v + shift_y,
                                        palette, channel) * transmission
        reflected = sample_studio_env(reflection_u, reflection_v, palette, channel)
        color = transmitted_weight * through + reflected_weight * reflected
        color += caustic_weight * (0.39 * rim_color[channel] + 1.16 * through)
        color += rim * (0.21 * rim_color[channel] + 1.25 * reflected + 0.39 * through)
        rgb[..., channel] = vignette * (color + bath_fill * rim_color[channel])
    return rgb


def _aces_display(linear: np.ndarray) -> np.ndarray:
    """Narkowicz's ACES Filmic fit followed by a display gamma of 1/2.2."""
    mapped = linear * (2.51 * linear + 0.03) / (linear * (2.43 * linear + 0.59) + 0.14)
    np.clip(mapped, 0.0, 1.0, out=mapped)
    return np.power(mapped, 1.0 / 2.2, out=mapped)


def _write_display(pixels, linear, rng):
    display = _aces_display(linear)
    grain = rng.standard_normal(display.shape[:2], dtype=np.float32)
    display += 0.0030 * grain[..., None]
    np.clip(display, 0.0, 1.0, out=display)
    pixels[...] = np.rint(display * 255.0)


def _defocus_strip(radiance, distance, axis, top, bottom, aperture):
    """Gather a circular aperture in linear light while keeping the emblem in focus."""
    side = axis.size
    r = np.hypot(axis[None, :], axis[top:bottom, None])
    amount = _smoothstep((distance[top:bottom] - 0.045) / 0.42)
    radial = 0.42 + 0.58 * _smoothstep((r - 0.35) / 0.78)
    radius = (side * 0.024 * aperture) * amount * radial
    x = np.arange(side, dtype=np.int32)[None, :]
    y = np.arange(top, bottom, dtype=np.int32)[:, None]
    gathered = radiance[top:bottom].copy()
    for dx, dy in DOF_DISK:
        sx = np.clip(x + np.rint(dx * radius).astype(np.int32), 0, side - 1)
        sy = np.clip(y + np.rint(dy * radius).astype(np.int32), 0, side - 1)
        gathered += radiance[sy, sx]
    gathered *= 1.0 / (len(DOF_DISK) + 1)
    np.copyto(gathered, radiance[top:bottom], where=(radius < 0.5)[..., None])
    return gathered


def _box_vertical(field, radius):
    width = 2 * radius + 1
    padded = np.pad(field, ((radius, radius), (0, 0)), mode="edge")
    sums = np.empty((padded.shape[0] + 1, padded.shape[1]), dtype=np.float64)
    sums[0] = 0.0
    np.cumsum(padded, axis=0, dtype=np.float64, out=sums[1:])
    return ((sums[width:] - sums[:-width]) / width).astype(np.float32)


def _refine_glass_edges(distance, resolution):
    """Low-pass the raster staircase before differentiating a layered glass bevel."""
    radius = max(1, round(0.0035 * resolution))
    # Narrow silhouettes need their original field to retain their contours.
    if distance.min() > -5.0 * radius * 2.0 / resolution:
        return distance
    for _ in range(3):
        distance = _box_vertical(_box_vertical(distance, radius).T, radius).T
    return distance


class _RenderScene:
    def __init__(self, resolution: int, logo: str | os.PathLike | None, layered=False, logo_relief=False):
        if resolution < 2:
            raise ValueError("resolution must be at least 2 pixels")
        self.resolution = resolution
        self.step = 2.0 / resolution
        self.axis = (np.arange(resolution, dtype=np.float32) + 0.5) * self.step - 1.0
        self.distance, self.relief = None, None
        if logo_relief and logo is None:
            raise ValueError("--logo-relief requires --logo")
        if logo is not None:
            mask, self.relief = _logo_geometry(logo, resolution, logo_relief)
            self.distance = _signed_logo_distance(mask, resolution, smooth=True)
            if layered:
                self.distance = _refine_glass_edges(self.distance, resolution)

    def cache_distance(self) -> np.ndarray:
        if self.distance is None:
            self.distance = np.empty((self.resolution, self.resolution), dtype=np.float32)
            for top in range(0, self.resolution, 128):
                ys = self.axis[top:top + 128, None]
                self.distance[top:top + 128] = procedural_emblem_sdf(self.axis[None, :], ys)
        return self.distance

    def render(self, *, freq_hz, amplitude, viscosity, dispersion, harmonic_ratio, palette,
               time_phase=0.0, wave_surface=None, thickness=0.0, dof=0.0,
               light_offset=(0.0, 0.0)) -> Image.Image:
        x = self.axis[None, :]
        offset = 0.006 * dispersion
        indices = (1.464 - offset, 1.472, 1.484 + offset)
        pixels = np.empty((self.resolution, self.resolution, 3), dtype=np.uint8)
        rng = np.random.default_rng(77)
        linear_frame = None
        if dof > 0.0:
            self.cache_distance()
            linear_frame = np.empty(pixels.shape, dtype=np.float32)
        if wave_surface is not None and wave_surface.shape[0] != self.resolution:
            size = (self.resolution, self.resolution)
            wave_surface = np.asarray(Image.fromarray(wave_surface).resize(size, Image.Resampling.BILINEAR))
        for top in range(0, self.resolution, 128):
            bottom = min(top + 128, self.resolution)
            sample_top, sample_bottom = max(0, top - 2), min(self.resolution, bottom + 2)
            y = self.axis[sample_top:sample_bottom, None]
            distance = (procedural_emblem_sdf(x, y) if self.distance is None
                        else self.distance[sample_top:sample_bottom])
            wave_strip = None if wave_surface is None else wave_surface[sample_top:sample_bottom]
            relief = None if self.relief is None else self.relief[sample_top:sample_bottom]
            linear = _shade_strip(x, y, distance, self.step, indices, palette, freq_hz,
                                  amplitude, viscosity, harmonic_ratio, time_phase, wave_strip,
                                  thickness, relief, light_offset)
            visible = linear[top - sample_top:bottom - sample_top]
            if linear_frame is None:
                _write_display(pixels[top:bottom], visible, rng)
            else:
                linear_frame[top:bottom] = visible
        if linear_frame is not None:
            for top in range(0, self.resolution, 128):
                bottom = min(top + 128, self.resolution)
                blurred = _defocus_strip(linear_frame, self.distance, self.axis, top, bottom, dof)
                _write_display(pixels[top:bottom], blurred, rng)
        return Image.fromarray(pixels)


def render_liquid_glass(
    resolution: int = 1200, *, logo: str | os.PathLike | None = None,
    freq_hz: float = 68.0, amplitude: float = 1.25, viscosity: float = 0.34,
    dispersion: float = 1.0, harmonic_ratio: float = 0.22, palette: str = "liquid-glass",
    backend: str = "cpu", wave_model: str = "analytic", wave_grid: int = 256,
    optics: str = "single", glass_thickness: float = 2.0, dof: float = 0.0,
    logo_relief: bool = False,
) -> Image.Image:
    """Render a deterministic RGB image, with a two-row halo for each optical strip."""
    thickness = _scene_thickness(optics, glass_thickness)
    with ExitStack() as work:
        scene = _open_scene(resolution, logo, backend, work, layered=thickness > 0.0, logo_relief=logo_relief)
        settings = {"freq_hz": freq_hz, "amplitude": amplitude, "viscosity": viscosity,
                    "dispersion": dispersion, "harmonic_ratio": harmonic_ratio, "palette": palette,
                    "thickness": thickness, "dof": dof}
        return _render_still(scene, settings, wave_model, wave_grid)


def _run_tool(argv: list[str], failure: str) -> None:
    result = subprocess.run(argv, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if result.returncode:
        raise RuntimeError(f"{failure}: {result.stderr.strip() or f'exit {result.returncode}'}")


def _native_build(source: str, target: str, frameworks: list[str], *, library=False) -> None:
    if sys.platform != "darwin":
        raise RuntimeError("the native backend requires macOS")
    argv = ["/usr/bin/clang", "-fobjc-arc", "-fblocks", "-Wno-deprecated-declarations", "-O2"]
    if library:
        argv.append("-dynamiclib")
    argv.extend((os.path.join(SOURCE_DIR, source), "-o", target))
    for framework in frameworks:
        argv.extend(("-framework", framework))
    _run_tool(argv, f"could not build {source}")


def _metal_library():
    global _METAL_LIBRARY
    with _METAL_LOCK:
        if _METAL_LIBRARY is None:
            with tempfile.TemporaryDirectory(prefix="liquid-glass-metal-") as folder:
                path = os.path.join(folder, "liquid_glass_metal.dylib")
                _native_build("liquid_glass_metal.m", path, ["Foundation", "Metal"], library=True)
                _METAL_LIBRARY = ctypes.CDLL(path)
    return _METAL_LIBRARY


class _MetalScene:
    def __init__(self, scene: _RenderScene):
        self._scene = scene
        self._native = _metal_library()
        pointer = ctypes.c_void_p
        size = ctypes.c_size_t
        self._native.glass_metal_create.argtypes = [ctypes.c_char_p, ctypes.c_uint32, pointer, pointer, pointer, size]
        self._native.glass_metal_create.restype = pointer
        self._native.glass_metal_render.argtypes = [pointer, pointer, pointer, pointer, pointer, size]
        self._native.glass_metal_render.restype = ctypes.c_int
        self._native.glass_metal_pixels.argtypes = [pointer]
        self._native.glass_metal_pixels.restype = pointer
        self._native.glass_metal_destroy.argtypes = [pointer]
        self._native.glass_metal_destroy.restype = None

        self.resolution = scene.resolution
        self._error = ctypes.create_string_buffer(8192)
        self._time = ctypes.c_double()
        distances = np.ascontiguousarray(scene.cache_distance())
        relief = None if scene.relief is None else scene.relief.ctypes.data
        shader = os.path.join(SOURCE_DIR, "liquid_glass.metal")
        self._handle = self._native.glass_metal_create(os.fsencode(shader), self.resolution,
            distances.ctypes.data, relief, self._error, len(self._error))
        if not self._handle:
            raise RuntimeError(self._error.value.decode(errors="replace"))
        view_size = self.resolution * self.resolution * 4
        shared = (ctypes.c_uint8 * view_size).from_address(self._native.glass_metal_pixels(self._handle))
        self._pixels = np.ctypeslib.as_array(shared).reshape(self.resolution, self.resolution, 4)

    @property
    def last_gpu_seconds(self) -> float:
        return self._time.value

    def close(self):
        if self._handle:
            self._pixels = None
            self._native.glass_metal_destroy(self._handle)
            self._handle = None

    def cache_distance(self) -> np.ndarray:
        return self._scene.cache_distance()

    def render(self, *, freq_hz, amplitude, viscosity, dispersion, harmonic_ratio, palette,
               time_phase=0.0, wave_surface=None, thickness=0.0, dof=0.0,
               light_offset=(0.0, 0.0)) -> Image.Image:
        offset = 0.006 * dispersion
        palette_colors = np.asarray(PALETTES[palette], dtype=np.float32).ravel()
        wave_grid = 0 if wave_surface is None else wave_surface.shape[0]
        parameters = np.array([math.tau * (1.5 + freq_hz / 21.0), amplitude, viscosity,
                               harmonic_ratio, time_phase, max(3, round(3.0 + freq_hz / 23.0)),
                               1.464 - offset, 1.484 + offset, palette == "rainbow-77",
                               *palette_colors, wave_grid, thickness, dof, palette in COLOR_BATHS,
                               self._scene.relief is not None, *light_offset], dtype=np.float32)
        wave_pointer = None if wave_surface is None else wave_surface.ctypes.data
        status = self._native.glass_metal_render(self._handle, parameters.ctypes.data, wave_pointer,
            ctypes.byref(self._time), self._error, len(self._error))
        if status:
            raise RuntimeError(self._error.value.decode(errors="replace"))
        return Image.fromarray(self._pixels).convert("RGB")


def _open_scene(resolution, logo, backend, work: ExitStack, *, layered=False, logo_relief=False):
    scene = _RenderScene(resolution, logo, layered, logo_relief)
    if backend == "cpu":
        return scene
    if backend != "metal":
        raise ValueError(f"unknown rendering backend {backend!r}")
    metal = _MetalScene(scene)
    work.callback(metal.close)
    return metal


@contextmanager
def _audio_for_analysis(path: str | None):
    if not path or os.path.splitext(path)[1].lower() != ".mp3":
        yield path
        return
    with tempfile.TemporaryDirectory(prefix="liquid-glass-audio-") as folder:
        wav = os.path.join(folder, "analysis.wav")
        ffmpeg = shutil.which("ffmpeg")
        if ffmpeg:
            argv = [ffmpeg, "-v", "error", "-i", os.path.abspath(path), "-ac", "1",
                    "-ar", "48000", "-c:a", "pcm_s16le", wav]
        elif sys.platform == "darwin":
            argv = ["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000", "-c", "1",
                    os.path.abspath(path), wav]
        else:
            raise RuntimeError("MP3 analysis requires FFmpeg on this platform")
        _run_tool(argv, "could not decode MP3")
        yield wav


def _wave_simulation(scene, model, grid, viscosity, fps):
    if model == "analytic":
        return None
    if model != "pde" or grid < 16:
        raise ValueError("wave model must be analytic or pde, with a grid of at least 16 cells per side")
    grid = min(grid, scene.resolution)
    distance = scene.cache_distance()
    if grid != scene.resolution:
        distance = np.asarray(Image.fromarray(distance).resize((grid, grid), Image.Resampling.BILINEAR))
    return WaveSimulation(distance, fps, viscosity)


def _scene_thickness(optics, centimeters):
    if optics == "single":
        return 0.0
    if optics != "layered" or not 0.2 <= centimeters <= 6.0:
        raise ValueError("layered optics require a glass thickness from 0.2 to 6 cm")
    return centimeters / 10.0  # The two-unit canvas represents a 20 cm oil bath.


def _phase_step(freq_hz, fps, scale=0.063):
    # Slow the visible carrier so it stays below the movie's Nyquist limit.
    return math.tau * min(scale * freq_hz, 0.36 * fps) / fps


def _render_still(scene, settings, wave_model, wave_grid):
    fps = 60
    simulation = _wave_simulation(scene, wave_model, wave_grid, settings["viscosity"], fps)
    if simulation is None:
        return scene.render(**settings)
    step = _phase_step(settings["freq_hz"], fps)
    for frame in range(54):
        simulation.advance(frame * step, step, settings["amplitude"], settings["harmonic_ratio"])
    return scene.render(**settings, wave_surface=simulation.surface)


def _fluid_pose(image: Image.Image, angle: float) -> Image.Image:
    """Apply a gentle camera roll and push with enough overscan to fill the frame."""
    roll = math.radians(3.6) * math.sin(angle)
    zoom = 1.073 + 0.049 * (1.0 - math.cos(angle))
    c, s = math.cos(roll) / zoom, math.sin(roll) / zoom
    center = image.width * 0.5
    inverse = (c, s, center * (1.0 - c - s), -s, c, center * (1.0 + s - c))
    return image.transform(image.size, Image.Transform.AFFINE, inverse, Image.Resampling.BICUBIC)


def _frame_sequence(scene, settings, overrides, audio, fps, count, simulation=None, motion="subtle"):
    fluid = motion == "fluid"
    phase = 0.0
    settle = 0.14 if fluid else 0.047
    mix = 1.0 - math.exp(-1.0 / (fps * settle))
    duration = count / fps
    period = max(2.8, duration / max(1, round(duration / 4.0)))
    carrier = 0.031 if fluid else 0.063
    frame_settings = settings.copy()
    for frame in range(count):
        if audio is not None:
            acoustic = _animation_audio(audio, frame / fps)
            min_freq, max_freq = LIMITS["freq_hz"]
            acoustic["freq_hz"] = min(max_freq, max(min_freq, acoustic["freq_hz"]))
            # The log frequency avoids audible octave jumps becoming sudden geometry changes.
            if acoustic["audible"]:
                previous = frame_settings["freq_hz"]
                frame_settings["freq_hz"] = previous * (acoustic["freq_hz"] / previous) ** mix
            for key in ("amplitude", "harmonic_ratio"):
                alpha = 1.0 if frame == 0 else mix
                frame_settings[key] += alpha * (acoustic[key] - frame_settings[key])
            frame_settings.update(overrides)
        surface = None if simulation is None else simulation.surface
        visible_settings = frame_settings
        light_offset = (0.0, 0.0)
        if fluid:
            angle = math.tau * (frame / fps) / period
            sine, cosine = math.sin(angle), math.cos(angle)
            light_offset = (0.30 * sine, 0.14 * (1.0 - cosine) - 0.055 * sine)
            strength = 0.1 + 1.65 * (frame_settings["amplitude"] - 0.1)
            visible_settings = {**frame_settings, "amplitude": strength}
        image = scene.render(**visible_settings, time_phase=phase, wave_surface=surface, light_offset=light_offset)
        yield _fluid_pose(image, angle) if fluid else image
        phase_step = _phase_step(frame_settings["freq_hz"], fps, carrier)
        if simulation is not None:
            simulation.advance(phase, phase_step, visible_settings["amplitude"], frame_settings["harmonic_ratio"])
        phase += phase_step


def _encode_movie(frames, resolution, fps, count, codec, audio, path):
    folder = os.path.dirname(os.path.abspath(path))
    suffix = ".mov" if codec == "prores" else ".mp4"
    with tempfile.TemporaryDirectory(prefix=".liquid_glass_", dir=folder) as scratch:
        out = os.path.join(scratch, "movie" + suffix)
        ffmpeg = shutil.which("ffmpeg")
        if ffmpeg:
            argv = [ffmpeg, "-v", "error", "-f", "rawvideo", "-pixel_format", "rgb24",
                    "-video_size", f"{resolution}x{resolution}", "-framerate", str(fps), "-i", "pipe:0"]
            if audio:
                argv.extend(("-i", os.path.abspath(audio), "-map", "0:v:0", "-map", "1:a:0"))
            argv.extend(("-t", f"{count / fps:.9f}"))
            if codec == "prores":
                argv.extend(("-c:v", "prores_ks", "-profile:v", "2", "-pix_fmt", "yuv422p10le",
                             "-c:a", "pcm_s16le"))
            else:
                argv.extend(("-c:v", "libx264", "-preset", "fast", "-crf", "18", "-pix_fmt", "yuv420p",
                             "-c:a", "aac", "-movflags", "+faststart"))
            argv.append(out)
        else:
            helper = os.path.join(scratch, "liquid_glass_video")
            _native_build("liquid_glass_video.m", helper,
                          ["Foundation", "AVFoundation", "CoreMedia", "CoreVideo", "AudioToolbox"])
            argv = [helper, out, str(resolution), str(fps), str(count), codec,
                    os.path.abspath(audio) if audio else "-"]
        with tempfile.TemporaryFile() as errors:
            with subprocess.Popen(argv, stdin=subprocess.PIPE, stderr=errors) as encoder:
                try:
                    with encoder.stdin as pipe:
                        for image in frames:
                            pipe.write(image.tobytes())
                except BrokenPipeError:
                    pass
                except BaseException:
                    encoder.terminate()
                    raise
                status = encoder.wait()
            if status or not os.path.isfile(out) or os.path.getsize(out) == 0:
                errors.seek(0)
                reason = errors.read().decode(errors="replace").strip()
                raise RuntimeError(f"movie encoding failed: {reason or f'exit {status}'}")
        os.replace(out, path)


def _bounded_number(low: float, high: float):
    def convert(value: str) -> float:
        try:
            number = float(value)
        except ValueError:
            raise argparse.ArgumentTypeError("expected a number") from None
        if not low <= number <= high:
            raise argparse.ArgumentTypeError(f"expected a value from {low:g} to {high:g}")
        return number
    return convert


def _save_png(image: Image.Image, path: str) -> None:
    folder = os.path.dirname(path) or "."
    temporary = os.path.join(folder, f".liquid_glass_{os.urandom(8).hex()}.png")
    stream = open(temporary, "xb")
    try:
        with stream:
            image.save(stream, format="PNG", compress_level=4)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-p", "--prompt", default="", help="lighting and acoustic cues in Spanish or English")
    parser.add_argument("-l", "--logo", help="optional PNG/JPG silhouette")
    parser.add_argument("--logo-relief", action="store_true", help="use a transparent logo's luminance as surface relief")
    parser.add_argument("-a", "--audio", help="optional PCM WAV (8/16/32 bit) or MP3 file")
    parser.add_argument("--freq", dest="freq_hz", type=_bounded_number(*LIMITS["freq_hz"]),
                        help="acoustic frequency in Hz (20–240)")
    parser.add_argument("--amplitude", type=_bounded_number(*LIMITS["amplitude"]), help="wave amplitude (0.1–3)")
    parser.add_argument("--viscosity", type=_bounded_number(*LIMITS["viscosity"]), help="oil viscosity (0.05–1)")
    parser.add_argument("--dispersion", type=_bounded_number(*LIMITS["dispersion"]), help="RGB dispersion (0–3)")
    parser.add_argument("--palette", choices=PALETTES, help="studio lighting palette")
    parser.add_argument("-r", "--resolution", type=int, default=1200, help="square image size in pixels (default: 1200)")
    parser.add_argument("--animate", action="store_true", help="export an animated MP4 or ProRes MOV")
    parser.add_argument("--motion", choices=("subtle", "fluid"), default="subtle",
                        help="gentle waves or a slower, more visible glass and camera motion")
    parser.add_argument("--fps", type=int, default=60, help="animation frames per second (default: 60)")
    parser.add_argument("--duration", type=_bounded_number(0.001, 24 * 60 * 60),
                        help="animation length in seconds (default: audio length or 3 seconds)")
    parser.add_argument("--codec", choices=("mp4", "prores"), help="movie codec, default inferred from output")
    parser.add_argument("--backend", choices=("cpu", "metal"), default="cpu", help="render on CPU or use Apple Metal")
    parser.add_argument("--wave-model", choices=("analytic", "pde"), default="analytic",
                        help="analytic ripples or damped 2D wave simulation")
    parser.add_argument("--wave-grid", type=int, default=256, help="PDE grid size per side (default: 256)")
    parser.add_argument("--optics", choices=("single", "layered"), default="single",
                        help="single interface or air/glass/oil refraction")
    parser.add_argument("--glass-thickness", type=_bounded_number(0.2, 6.0), default=2.0,
                        help="layered glass thickness in cm (default: 2)")
    parser.add_argument("--dof", type=_bounded_number(0.0, 1.0), default=0.0,
                        help="circular depth-of-field aperture (0 disables blur)")
    parser.add_argument("-o", "--output", help="output PNG, MP4, or ProRes MOV path")
    args = parser.parse_args(argv)
    if args.resolution < 2:
        parser.error("--resolution must be at least 2 pixels")
    if not 16 <= args.wave_grid <= 768:
        parser.error("--wave-grid must be from 16 to 768")
    if args.animate:
        if not 1 <= args.fps <= 120:
            parser.error("--fps must be from 1 to 120")
        if args.resolution < 16 or args.resolution % 2:
            parser.error("video resolution must be even and at least 16 pixels")
    elif args.duration is not None or args.codec is not None or args.motion != "subtle":
        parser.error("--duration, --codec, and --motion fluid require --animate")

    settings = parse_prompt(args.prompt)
    settings.update(thickness=_scene_thickness(args.optics, args.glass_thickness), dof=args.dof)
    overrides = {name: getattr(args, name) for name in (*LIMITS, "palette")
                 if getattr(args, name) is not None}
    try:
        with ExitStack() as work:
            audio_path = work.enter_context(_audio_for_analysis(args.audio))
            scene = _open_scene(args.resolution, args.logo, args.backend, work,
                                layered=args.optics == "layered", logo_relief=args.logo_relief)
            if args.animate:
                if args.backend == "cpu":
                    scene.cache_distance()
                audio, length = None, 3.0
                if audio_path:
                    audio = work.enter_context(_PcmWaveReader(os.fspath(audio_path)))
                    if audio.getframerate() <= 0 or audio.getnframes() <= 0:
                        raise ValueError("audio must contain samples at a positive sample rate")
                    length = audio.getnframes() / audio.getframerate()
                count = max(1, math.ceil((args.duration or length) * args.fps - 1e-9))
                codec = args.codec or ("prores" if (args.output or "").lower().endswith(".mov") else "mp4")
                suffix = ".mov" if codec == "prores" else ".mp4"
                output = args.output or "liquid_glass_animation" + suffix
                if not output.lower().endswith(suffix):
                    raise ValueError(f"{codec} video output must end in {suffix}")
                settings.update(overrides)
                simulation = _wave_simulation(scene, args.wave_model, args.wave_grid, settings["viscosity"], args.fps)
                frames = _frame_sequence(scene, settings, overrides, audio, args.fps, count, simulation, args.motion)
                _encode_movie(frames, args.resolution, args.fps, count, codec, args.audio, output)
                print(f"Rendered {count} frames at {args.fps} fps ({count / args.fps:.3f} s) to {output} on {args.backend}")
                return 0
            if audio_path:
                settings.update(analyze_wav(audio_path))
                low, high = LIMITS["freq_hz"]
                settings["freq_hz"] = min(high, max(low, settings["freq_hz"]))
            settings.update(overrides)
            image = _render_still(scene, settings, args.wave_model, args.wave_grid)
            output = args.output or "liquid_glass_render.png"
            _save_png(image, output)
    except (OSError, RuntimeError, ValueError, EOFError, wave.Error, Image.DecompressionBombError) as error:
        parser.error(str(error) or "unexpected end of input")

    print(f"Rendered {image.width}×{image.height} PNG to {output} "
          f"(freq={settings['freq_hz']:.2f} Hz, amplitude={settings['amplitude']:.2f}, "
          f"viscosity={settings['viscosity']:.2f}, dispersion={settings['dispersion']:.2f}, "
          f"palette={settings['palette']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
