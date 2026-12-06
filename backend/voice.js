(() => {
"use strict";
const mic = document.createElement("button");
mic.type = "button"; mic.textContent = "Micrófono";
document.querySelector("#composer .actions").prepend(mic);
const panel = document.createElement("dialog");
panel.className = "zeus-voice";
panel.innerHTML = '<div class="voice-orb" aria-hidden="true"></div><h2>ZEUS Voice</h2><p role="status"></p><label>Voz <select><option value="0">Español · M</option><option value="1">Español · F</option></select></label> <button type="button" data-record>Pulsar para hablar</button> <button type="button" data-stop>Interrumpir</button> <button type="button" data-end>Finalizar</button>';
document.body.append(panel);
const voiceStatus = panel.querySelector("[role=status]");
const record = panel.querySelector("[data-record]");
const orb = panel.querySelector(".voice-orb");
let capture, abort, playback, turn = 0;
const state = label => { voiceStatus.textContent = label; };
function wav(samples, rate) {
  const count = Math.min(480000, Math.floor(samples.length * 16000 / rate));
  const data = new DataView(new ArrayBuffer(44 + count * 2));
  for (const [position, word] of [[0,"RIFF"],[8,"WAVE"],[12,"fmt "],[36,"data"]]) {
    [...word].forEach((letter, i) => data.setUint8(position+i,letter.charCodeAt(0)));
  }
  for (const [position, value] of [[4,36+2*count],[16,16],[24,16000],[28,32000],[40,2*count]]) data.setUint32(position,value,true);
  for (const [position, value] of [[20,1],[22,1],[32,2],[34,16]]) data.setUint16(position,value,true);
  for (let i=0;i<count;i++) {
    const begin = Math.floor(i*rate/16000), end = Math.max(begin+1,Math.floor((i+1)*rate/16000));
    let sum = 0;
    for (let j=begin;j<end;j++) sum += samples[j] || 0;
    data.setInt16(44+i*2, Math.max(-1,Math.min(1,sum/(end-begin)))*32767,true);
  }
  return data.buffer;
}
async function requestVoice(route, body) {
  const response = await fetch("/voice/"+route,{method:"POST",body,signal:abort.signal,
    headers:{"X-Zeus-Voice":"1","X-Zeus-Session":session,"X-Zeus-Speaker":panel.querySelector("select").value}});
  if (!response.ok) throw new Error((await response.json()).error || "Voz temporalmente no disponible.");
  return response;
}
function release() {
  if (!capture) return;
  capture.stream.getTracks().forEach(track => track.stop());
  capture.context.close().catch(() => {});
  capture = undefined;
  orb.style.setProperty("--level",0);
}
function interrupt() {
  ++turn;
  release();
  abort?.abort();
  if (playback) { playback.pause(); URL.revokeObjectURL(playback.src); playback = undefined; }
  if (busy) document.getElementById("stop").click();
  record.disabled = false;
  record.textContent = "Pulsar para hablar";
  state("Micrófono silenciado.");
}
async function finish() {
  const id = ++turn;
  const { samples, context } = capture;
  const rate = context.sampleRate;
  release();
  abort = new AbortController();
  record.disabled = true;
  try {
    state("Transcribiendo…");
    const result = await requestVoice("transcribe",wav(samples,rate));
    const {text} = await result.json();
    if (id !== turn) return;
    if (!text || busy) throw new Error("No se pudo enviar la transcripción.");
    state("Pensando…");
    document.getElementById("prompt").value = text;
    const previous = history;
    await generate(false);
    if (id !== turn) return;
    if (history === previous || history.at(-1)?.role !== "assistant") throw new Error("ZEUS no pudo completar la respuesta.");
    state("Preparando voz…");
    const spoken = history.at(-1).content;
    const response = await requestVoice("speak",spoken.slice(0,400));
    const blob = await response.blob();
    if (id !== turn) return;
    playback = new Audio(URL.createObjectURL(blob));
    const graph = new AudioContext();
    try {
      const source = graph.createMediaElementSource(playback);
      const meter = graph.createAnalyser();
      source.connect(meter).connect(graph.destination);
      const samples = new Float32Array(meter.fftSize);
      state("Hablando…");
      await playback.play();
      while (id === turn && !playback.ended && !playback.paused) {
        meter.getFloatTimeDomainData(samples);
        const volume = Math.sqrt(samples.reduce((sum,v) => sum+v*v,0)/samples.length);
        orb.style.setProperty("--level",Math.min(1,volume*5));
        await new Promise(resolve => setTimeout(resolve,50));
      }
      orb.style.setProperty("--level",0);
    } finally { await graph.close(); }
    if (id === turn) { URL.revokeObjectURL(playback.src); playback = undefined; state(spoken.length > 400 ? "La respuesta completa está en el chat." : "Pulsa para hacer otra pregunta."); }
  } catch (error) {
    if (id === turn) state(error.message);
  } finally {
    if (id === turn) { record.disabled = false; record.textContent = "Pulsar para hablar"; }
  }
}
record.onclick = async () => {
  if (capture) { await finish(); return; }
  if (busy || !session) { state("Espera a que ZEUS esté disponible."); return; }
  const id = ++turn;
  record.disabled = true;
  try {
    const stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:true,channelCount:1}});
    if (id !== turn) { stream.getTracks().forEach(track => track.stop()); return; }
    const context = new AudioContext();
    const recorder = context.createScriptProcessor(4096,1,1);
    capture = {stream,context,samples:[]};
    const current = capture;
    recorder.onaudioprocess = event => {
      if (capture !== current) return;
      const data = event.inputBuffer.getChannelData(0);
      let square = 0;
      for (const value of data) { current.samples.push(value); square += value*value; }
      orb.style.setProperty("--level",Math.min(1, Math.sqrt(square/data.length)*5));
      if (current.samples.length >= 30*context.sampleRate) void finish();
    };
    context.createMediaStreamSource(stream).connect(recorder);
    recorder.connect(context.destination);
    await context.resume();
    state("Escuchando…");
    record.textContent = "Silenciar y enviar";
  } catch(error) { release(); state(error.message); }
  finally { if (id===turn) record.disabled=false; }
};
mic.onclick = () => { panel.show(); state("Pulsa para permitir el micrófono. La transcripción aparece en el chat."); };
panel.querySelector("[data-stop]").onclick = interrupt;
panel.querySelector("[data-end]").onclick = () => { interrupt(); panel.close(); };
panel.addEventListener("cancel",interrupt);



window.addEventListener("pagehide", interrupt);

})();
