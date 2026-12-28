"use strict";

class CallDiagnostics {
  constructor(doc) {
    this.doc = doc;
    this.turns = [];
    this.pauses = [];
    this.resumes = [];
    doc.getElementById("clear-stats").addEventListener("click", () => this.reset());
    this.render();
  }

  reset() {
    this.turns.length = this.pauses.length = this.resumes.length = 0;
    this.render();
  }

  begin(round, silence, now) {
    this.turns.push({round, endpoint: now, silence, gaps: 0});
    if (this.turns.length > 100) this.turns.shift();
    this.render();
  }

  update(round, fields) {
    const turn = this.turns.at(-1);
    if (!turn || turn.round !== round) return;
    Object.assign(turn, fields);
    this.render();
  }

  event(kind, ms) {
    if (!Number.isFinite(ms)) return;
    const values = kind === "pause" ? this.pauses : this.resumes;
    values.push(ms);
    if (values.length > 100) values.shift();
    this.render();
  }

  playback(round, kind, now) {
    const turn = this.turns.at(-1);
    if (!turn || turn.round !== round) return;
    if (kind === "gap") turn.gaps++;
    if (kind === "scheduled" && turn.schedule == null) {
      turn.schedule = now - turn.endpoint;
      if (Number.isFinite(turn.silence)) turn.estimated = turn.schedule + turn.silence;
    }
    this.render();
  }

  render() {
    const turn = this.turns.at(-1);
    const format = n => Number.isFinite(n) ? Math.round(n) + " ms" : "—";
    const summary = (label, values) => {
      const sorted = values.filter(Number.isFinite).sort((a, b) => a - b);
      const n = sorted.length;
      if (!n) return label + " · 暂无样本";
      const median = (sorted[Math.floor((n - 1) / 2)] + sorted[Math.floor(n / 2)]) / 2;
      const p95 = n >= 30 ? format(sorted[Math.ceil(n * .95) - 1]) : "满 30 次显示";
      return label + " · " + n + " 次 · 中位 " + format(median) + " · P95 " + p95;
    };
    const fields = turn ? [
      ["尾部静音", format(turn.silence)], ["服务端识别", format(turn.stt)],
      ["任务至首段正文", format(turn.body)], ["任务至首句", format(turn.sentence)],
      ["合成至首块", format(turn.tts)], ["任务至首块", format(turn.audio)],
      ["端点至首次排播", format(turn.schedule)], ["排播间隙", turn.gaps + " 次"],
      ["合成 RTF", Number.isFinite(turn.rtf) ? turn.rtf.toFixed(3) : "—"],
    ] : [];
    this.doc.getElementById("turn-stats").replaceChildren(...fields.map(([label, value]) => {
      const cell = this.doc.createElement("div");
      const number = this.doc.createElement("strong");
      cell.textContent = label;
      number.textContent = value;
      cell.append(number);
      return cell;
    }));
    this.doc.getElementById("call-stats").textContent = [
      summary("语音末尾至首次排播（估算）", this.turns.map(t => t.estimated)),
      summary("插话暂停", this.pauses), summary("误打断恢复", this.resumes),
    ].join("\n");
  }
}

if (typeof module !== "undefined") module.exports = CallDiagnostics;
