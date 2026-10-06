/**
 * The one writer of iOS's audio session category.
 *
 * `navigator.audioSession.type` decides whether this page *mixes* with other
 * apps or *takes over* from them, and it used to be set from three places with
 * no shared idea of what the app was doing. Voice wrote `playback` on every tap
 * anywhere in a room, music on or off — and `playback` is the category that
 * stops Spotify. So someone who muted everything to play their own music had it
 * killed by the next touch on the screen.
 *
 * The rule is now a function of two facts:
 *
 * - **Microphone open** → `play-and-record`. A call has to own the session;
 *   that is what every phone does, and nothing else routes the mic.
 * - **Our music audible** → `playback`. The player asked to hear our bed, which
 *   means it should not be ducked by, or mixed under, someone else's.
 * - **Otherwise** → `ambient`. Sound effects and other players' voices mix
 *   *with* whatever else is playing instead of stopping it. Leaving it on
 *   `auto` is not enough: WebKit picks a non-mixing category for any playing
 *   media element, and every voice peer is one.
 *
 * The cost of `ambient` is that it follows the ringer's silent switch. That is
 * the deal on iPhone for any audio that mixes, and it is the setting a player
 * gets only by turning our music off.
 *
 * Other browsers have no such API and ignore all of this.
 */

type SessionType = 'auto' | 'playback' | 'transient' | 'transient-solo' | 'ambient' | 'play-and-record';

type NavigatorWithAudioSession = Navigator & {
  audioSession?: { type: SessionType };
};

let micOpen = false;
let musicAudible = false;

export function sessionTypeFor(state: { micOpen: boolean; musicAudible: boolean }): SessionType {
  if (state.micOpen) return 'play-and-record';
  if (state.musicAudible) return 'playback';
  return 'ambient';
}

/**
 * Write the category. Also called on gestures, because iOS can reset it after
 * an interruption (a call, Siri) without telling the page.
 */
export function applyAudioSession(): void {
  if (typeof navigator === 'undefined') return;
  try {
    const session = (navigator as NavigatorWithAudioSession).audioSession;
    if (!session) return;
    const type = sessionTypeFor({ micOpen, musicAudible });
    if (session.type !== type) session.type = type;
  } catch {
    // Experimental WebKit API: audio still plays, just with the default policy.
  }
}

export function setMicOpen(open: boolean): void {
  micOpen = open;
  applyAudioSession();
}

export function setMusicAudible(audible: boolean): void {
  musicAudible = audible;
  applyAudioSession();
}
