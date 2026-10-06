import { describe, expect, it } from 'vitest';
import { DEFAULT_MUSIC_VOLUME, sliderToVolume, volumeToSlider } from './music';

describe('music volume slider', () => {
  it('keeps every saved volume where it was', () => {
    for (const volume of [0, 0.01, DEFAULT_MUSIC_VOLUME, 0.25, 0.5, 1]) {
      expect(sliderToVolume(volumeToSlider(volume))).toBeCloseTo(volume, 2);
    }
  });

  it('puts the default near the middle of the track, not in the bottom sixth', () => {
    expect(volumeToSlider(DEFAULT_MUSIC_VOLUME)).toBe(40);
  });

  it('spends the travel evenly in loudness rather than in gain', () => {
    // Linear, the top half of the slider was a 2x change — barely audible.
    expect(sliderToVolume(50) / sliderToVolume(100)).toBeCloseTo(0.25);
    expect(sliderToVolume(0)).toBe(0);
    expect(sliderToVolume(100)).toBe(1);
  });

  it('clamps out-of-range input', () => {
    expect(sliderToVolume(-5)).toBe(0);
    expect(sliderToVolume(140)).toBe(1);
    expect(volumeToSlider(2)).toBe(100);
  });
});
