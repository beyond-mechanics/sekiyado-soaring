// 効果音：風切り音（対気速度・横滑り）、エンジン（回転数）、車輪の転がり、昇降計の電子音、
// 失速前のバフェット、エアブレーキの低い唸り、ウインチ索の振動、索の離脱音。WebAudio で合成。
export function makeAudio() {
  let ctx, master, windGain, windFilter, buffetGain, buffetLfo, brakeGain, cableGain, cableOsc, noiseBuf, engGain, eng1, eng2, engFilter, rollGain, varioOsc, varioGain, enabled = true, lastBeep = 0;
  function noiseBuffer() {
    const len = ctx.sampleRate * 2, b = ctx.createBuffer(1, len, ctx.sampleRate), d = b.getChannelData(0);
    let last = 0; for (let i = 0; i < len; i++) { const w = Math.random() * 2 - 1; last = (last + 0.02 * w) / 1.02; d[i] = last * 3.5; }
    return b;
  }
  function unlock() {
    try {
      if (!ctx) {
        ctx = new AudioContext(); master = ctx.createGain(); master.gain.value = 0; master.connect(ctx.destination);
        const nb = noiseBuffer(); noiseBuf = nb;
        const src = ctx.createBufferSource(); src.buffer = nb; src.loop = true;
        windFilter = ctx.createBiquadFilter(); windFilter.type = 'bandpass'; windFilter.Q.value = 0.7;
        windGain = ctx.createGain(); windGain.gain.value = 0; src.connect(windFilter); windFilter.connect(windGain); windGain.connect(master); src.start();
        const src2 = ctx.createBufferSource(); src2.buffer = nb; src2.loop = true; src2.playbackRate.value = 0.5;
        const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 160;
        rollGain = ctx.createGain(); rollGain.gain.value = 0; src2.connect(lp); lp.connect(rollGain); rollGain.connect(master); src2.start();
        eng1 = ctx.createOscillator(); eng1.type = 'sawtooth'; eng2 = ctx.createOscillator(); eng2.type = 'square';
        engFilter = ctx.createBiquadFilter(); engFilter.type = 'lowpass'; engFilter.frequency.value = 600;
        engGain = ctx.createGain(); engGain.gain.value = 0;
        const g2 = ctx.createGain(); g2.gain.value = 0.35;
        eng1.connect(engFilter); eng2.connect(g2); g2.connect(engFilter); engFilter.connect(engGain); engGain.connect(master); eng1.start(); eng2.start();
        // 失速前のバフェット：低い雑音を 7〜9 Hz で揺らす
        const src3 = ctx.createBufferSource(); src3.buffer = nb; src3.loop = true; src3.playbackRate.value = 0.35;
        const lp3 = ctx.createBiquadFilter(); lp3.type = 'lowpass'; lp3.frequency.value = 90;
        buffetGain = ctx.createGain(); buffetGain.gain.value = 0;
        const am = ctx.createGain(); am.gain.value = 0.5; buffetLfo = ctx.createOscillator(); buffetLfo.frequency.value = 8;
        const lfoAmp = ctx.createGain(); lfoAmp.gain.value = 0.5; buffetLfo.connect(lfoAmp); lfoAmp.connect(am.gain);
        src3.connect(lp3); lp3.connect(am); am.connect(buffetGain); buffetGain.connect(master); src3.start(); buffetLfo.start();
        // エアブレーキ：板が出ると中低域の乱流音
        const src4 = ctx.createBufferSource(); src4.buffer = nb; src4.loop = true; src4.playbackRate.value = 0.8;
        const bp4 = ctx.createBiquadFilter(); bp4.type = 'bandpass'; bp4.frequency.value = 220; bp4.Q.value = 0.9;
        brakeGain = ctx.createGain(); brakeGain.gain.value = 0; src4.connect(bp4); bp4.connect(brakeGain); brakeGain.connect(master); src4.start();
        // ウインチ索：張力で鳴る低い唸り（機体に伝わる振動）
        cableOsc = ctx.createOscillator(); cableOsc.type = 'triangle'; cableOsc.frequency.value = 55;
        cableGain = ctx.createGain(); cableGain.gain.value = 0; cableOsc.connect(cableGain); cableGain.connect(master); cableOsc.start();
        varioOsc = ctx.createOscillator(); varioOsc.type = 'sine'; varioGain = ctx.createGain(); varioGain.gain.value = 0;
        varioOsc.connect(varioGain); varioGain.connect(master); varioOsc.start();
      }
      ctx.resume().catch(() => {});
    } catch { /* 音なしで継続 */ }
  }
  function hush() { if (ctx) master.gain.setTargetAtTime(0, ctx.currentTime, 0.02); }
  return {
    unlock, hush,
    toggle() { enabled = !enabled; if (enabled) unlock(); else hush(); return enabled; },
    get enabled() { return enabled; },
    // 索の離脱・索切れの「ガツン」という音
    clunk(strength = 0.6) {
      if (!ctx || !enabled) return;
      const now = ctx.currentTime, src = ctx.createBufferSource(); src.buffer = noiseBuf;
      const f = ctx.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = 700;
      const g = ctx.createGain(); g.gain.setValueAtTime(0.0, now); g.gain.linearRampToValueAtTime(0.9 * strength, now + 0.005); g.gain.exponentialRampToValueAtTime(0.001, now + 0.25);
      src.connect(f); f.connect(g); g.connect(master); src.start(now, Math.random()); src.stop(now + 0.3);
    },
    update({ running, airspeed, rpm, rolling, te, cockpit, varioOn, beta = 0, stall = 0, brake = 0, winch = 0, groundSpeed = 0 }) {
      if (!ctx) return;
      const now = ctx.currentTime;
      master.gain.setTargetAtTime(enabled && running ? 0.5 : 0, now, 0.05);
      const w = Math.min(1, airspeed / 45);
      // 横滑りするとキャノピーに当たる風の音が大きく、高くなる
      const slip = Math.min(1, Math.abs(beta) / 0.15);
      windGain.gain.setTargetAtTime(w * w * (cockpit ? 0.18 : 0.32) * (1 + slip * 1.2), now, 0.1);
      windFilter.frequency.setTargetAtTime(250 + airspeed * 28 + slip * 600, now, 0.1);
      buffetGain.gain.setTargetAtTime(Math.min(1, stall * 2.5) * 0.5, now, 0.08);
      buffetLfo.frequency.setTargetAtTime(7 + airspeed * 0.05, now, 0.2);
      brakeGain.gain.setTargetAtTime(brake * Math.min(1, airspeed / 30) ** 2 * 0.25, now, 0.15);
      cableGain.gain.setTargetAtTime(Math.min(1, winch / 6000) * 0.05, now, 0.1);
      cableOsc.frequency.setTargetAtTime(45 + winch / 120, now, 0.1);
      const on = rpm > 300;
      engGain.gain.setTargetAtTime(on ? 0.05 + 0.1 * Math.min(1, rpm / 5500) : 0, now, 0.15);
      // Rotax 912：4気筒 4ストローク、減速比 2.43 → 点火周波数 = rpm/60*2
      eng1.frequency.setTargetAtTime(Math.max(20, rpm / 60 * 2), now, 0.1);
      eng2.frequency.setTargetAtTime(Math.max(10, rpm / 60 / 2.43 * 2), now, 0.1);
      engFilter.frequency.setTargetAtTime(300 + rpm * 0.25, now, 0.1);
      rollGain.gain.setTargetAtTime(rolling ? Math.min(0.5, Math.max(airspeed, groundSpeed) / 20) : 0, now, 0.05);
      // 昇降計：上昇でピッ音（強いほど高く速く）、強い下降で低い連続音
      if (!varioOn) { varioGain.gain.setTargetAtTime(0, now, 0.02); return; }
      if (te > 0.25) {
        const interval = Math.max(0.12, 0.6 - te * 0.09);
        varioOsc.frequency.setTargetAtTime(600 + Math.min(5, te) * 140, now, 0.02);
        if (now - lastBeep > interval) {
          lastBeep = now;
          varioGain.gain.cancelScheduledValues(now); varioGain.gain.setValueAtTime(0.0, now);
          varioGain.gain.linearRampToValueAtTime(0.16, now + 0.01); varioGain.gain.setValueAtTime(0.16, now + interval * 0.45); varioGain.gain.linearRampToValueAtTime(0, now + interval * 0.5);
        }
      } else if (te < -2.5) {
        varioOsc.frequency.setTargetAtTime(330 + te * 12, now, 0.05); varioGain.gain.setTargetAtTime(0.05, now, 0.05);
      } else if (now - lastBeep > 0.7) varioGain.gain.setTargetAtTime(0, now, 0.03);
    }
  };
}
