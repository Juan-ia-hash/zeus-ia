const $ = id => document.getElementById(id);
let history = [];
let active;
function turn(author, content) {
  const node = document.createElement("article");
  const label = document.createElement("strong");
  label.textContent = author;
  const text = document.createTextNode(content);
  node.append(label, text);
  $("thread").append(node);
  return text;
}
$("reset").onclick = () => {
  if (active) return;
  history = [];
  $("thread").replaceChildren();
  $("status").textContent = "";
};
$("stop").onclick = () => active?.abort();
$("form").onsubmit = async event => {
  event.preventDefault();
  const content = $("message").value.trim();
  if (!content || active) return;
  active = new AbortController();
  $("stop").disabled = false;
  $("send").disabled = $("reset").disabled = true;
  $("status").textContent = "Conectando con ZEUS…";
  const request = [...history.slice(-22), { role: "user", content }];
  turn("Tú", content);
  const answer = turn("ZEUS AI", "");
  try {
    const response = await fetch("/api/chat", {
      method: "POST", signal: active.signal,
      headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ messages: request, stream: true })
    });
    if (!response.ok) throw new Error((await response.json().catch(() => ({}))).error || "ZEUS no está disponible en este momento.");
    let pending = "";
    let ended = false;
    let finished = false;
    for await (const chunk of response.body.pipeThrough(new TextDecoderStream())) {
      pending += chunk;
      let end;
      while ((end = pending.indexOf("\n\n")) >= 0) {
        const frame = pending.slice(0, end);
        pending = pending.slice(end + 2);
        if (!frame.startsWith("data: ")) continue;
        const raw = frame.slice(6);
        if (raw === "[DONE]") { ended = true; continue; }
        const data = JSON.parse(raw);
        if (data.error) throw new Error(data.error.message ?? "Error en el motor");
        const choice = data.choices?.[0];
        if (choice?.delta?.content) answer.appendData(choice.delta.content);
        if (choice?.finish_reason) finished = true;
        $("status").textContent = "Conectado · Qwen3-4B Q4_K_M";
      }
    }
    if (!ended || !finished) throw new Error("La conexión se interrumpió.");
    history = [...request, { role:"assistant", content: answer.data }];
    $("message").value = "";
  } catch (error) {
    $("status").textContent = active.signal.aborted ? "Generación detenida." : error.message;
  } finally {
    active = undefined;
    $("stop").disabled = true;
    $("send").disabled = $("reset").disabled = false;
  }
};
