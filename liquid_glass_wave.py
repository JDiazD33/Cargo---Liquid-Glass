"""Finite-difference solver for the surface of a driven liquid bath."""
from __future__ import annotations

import math

import numpy as np


class WaveSimulation:
    """Damped wave equation on a square oil field with reflecting glass walls."""

    def __init__(self, distance: np.ndarray, fps: int, viscosity: float):
        side = distance.shape[0]
        dx = 2.0 / side
        wave_speed = 1.32
        # The 2D five-point stencil requires c*dt/dx <= 1/sqrt(2).
        self.steps = math.ceil(wave_speed / (fps * dx * 0.64))
        dt = 1.0 / (fps * self.steps)
        self.laplacian_scale = (wave_speed * dt / dx) ** 2
        self.source_scale = 8.2 * dt * dt

        oil = distance >= 0.0
        self.horizontal_open = oil[:, 1:] & oil[:, :-1]
        self.vertical_open = oil[1:] & oil[:-1]
        axis = (np.arange(side, dtype=np.float32) + 0.5) * dx - 1.0
        x, y = axis[None, :], axis[:, None]
        radius = np.hypot(x + 0.110, y - 0.058)
        self.driver = np.exp(-np.square(radius / 0.083)) * oil
        radius = np.hypot(x - 0.36, y + 0.21)
        self.secondary = np.exp(-np.square(radius / 0.110)) * oil

        # An absorbing rim models energy lost in the edge of the bath.
        edge = np.maximum(np.abs(x), np.abs(y))
        sponge = np.square(np.clip((edge - 0.72) / 0.28, 0.0, 1.0))
        damping = (0.55 + 3.85 * viscosity + 15.0 * sponge) * (0.5 * dt)
        self.history = 1.0 - damping
        self.inverse_drag = 1.0 / (1.0 + damping)
        self.surface = np.zeros(distance.shape, dtype=np.float32)
        self._previous = np.zeros_like(self.surface)
        self._next = np.empty_like(self.surface)
        self._laplacian = np.empty_like(self.surface)
        self._scratch = np.empty_like(self.surface)
        self._x_flux = np.empty(self.horizontal_open.shape, dtype=np.float32)
        self._y_flux = np.empty(self.vertical_open.shape, dtype=np.float32)

    def advance(self, phase: float, phase_step: float, amplitude: float, harmonic: float):
        """Advance exactly one frame, applying the forcing at integration substeps."""
        drive = self.source_scale * max(0.0, amplitude - 0.1)
        for substep in range(self.steps):
            current = self.surface
            np.subtract(current[:, 1:], current[:, :-1], out=self._x_flux)
            self._x_flux *= self.horizontal_open
            np.subtract(current[1:], current[:-1], out=self._y_flux)
            self._y_flux *= self.vertical_open

            lap = self._laplacian
            lap.fill(0.0)
            lap[:, :-1] += self._x_flux
            lap[:, 1:] -= self._x_flux
            lap[:-1] += self._y_flux
            lap[1:] -= self._y_flux

            next_surface = self._next
            np.multiply(current, 2.0, out=next_surface)
            np.multiply(self._previous, self.history, out=self._scratch)
            next_surface -= self._scratch
            lap *= self.laplacian_scale
            next_surface += lap
            angle = phase + phase_step * (substep / self.steps)
            np.multiply(self.driver, drive * math.cos(angle), out=self._scratch)
            next_surface += self._scratch
            side_drive = drive * (0.12 + 0.38 * harmonic) * math.sin(1.65 * angle + 0.71)
            np.multiply(self.secondary, side_drive, out=self._scratch)
            next_surface += self._scratch
            next_surface *= self.inverse_drag
            self.surface, self._previous, self._next = next_surface, current, self._previous
