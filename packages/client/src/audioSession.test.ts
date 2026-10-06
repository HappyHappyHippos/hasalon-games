import { afterEach, describe, expect, it, vi } from 'vitest';
import { sessionTypeFor, setMicOpen, setMusicAudible } from './audioSession';

describe('audio session policy', () => {
  afterEach(() => {
    setMicOpen(false);
    setMusicAudible(false);
    vi.unstubAllGlobals();
  });

  it('mixes with other apps unless our music or a call needs the session', () => {
    expect(sessionTypeFor({ micOpen: false, musicAudible: false })).toBe('ambient');
    expect(sessionTypeFor({ micOpen: false, musicAudible: true })).toBe('playback');
    expect(sessionTypeFor({ micOpen: true, musicAudible: false })).toBe('play-and-record');
    expect(sessionTypeFor({ micOpen: true, musicAudible: true })).toBe('play-and-record');
  });

  it('hands the session back to Spotify the moment our music is muted', () => {
    const audioSession = { type: 'auto' };
    vi.stubGlobal('navigator', { audioSession });

    setMusicAudible(true);
    expect(audioSession.type).toBe('playback');
    setMusicAudible(false);
    expect(audioSession.type).toBe('ambient');
  });

  it('returns to the music rule when the microphone closes', () => {
    const audioSession = { type: 'auto' };
    vi.stubGlobal('navigator', { audioSession });

    setMusicAudible(true);
    setMicOpen(true);
    expect(audioSession.type).toBe('play-and-record');
    setMicOpen(false);
    expect(audioSession.type).toBe('playback');
  });

  it('does nothing where the API does not exist', () => {
    vi.stubGlobal('navigator', {});
    expect(() => setMusicAudible(true)).not.toThrow();
  });
});
