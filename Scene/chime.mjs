// Mono PCM with a raised-cosine attack and release. No transient or high harmonics.
export function chime() {
  const rate = 24000, samples = rate * 0.85;
  const wav = Buffer.alloc(44 + 2 * samples);
  wav.write('RIFF');
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(rate, 24);
  wav.writeUInt32LE(rate * 2, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write('data', 36);
  wav.writeUInt32LE(samples * 2, 40);
  function note(t, hz) {
    if (t <= 0 || t >= 0.65) return 0;
    const fade = Math.min(t / 0.095, (0.65 - t) / 0.555);
    return Math.sin(Math.PI * fade / 2) ** 2 * Math.sin(2 * Math.PI * hz * t);
  }
  for (let i = 0; i < samples; ++i) {
    const t = i / rate;
    const signal = 0.078 * note(t, 329.63) + 0.057 * note(t - 0.2, 392);
    wav.writeInt16LE(Math.round(32767 * signal), 44 + 2 * i);
  }
  return wav;
}
