"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const crypto = require("node:crypto");
const source = fs.readFileSync(require.resolve("../web/app.js"), "utf8");
const section = (start, end) => source.slice(source.indexOf(start), source.indexOf(end));
const app = vm.createContext({crypto, state: {current: "chat"}});
vm.runInContext(section("function settledPrefix", "let refreshVersion") +
  section("const uncertainSends", "let startingHomeConversation"), app);

async function main() {
  const keys = [];
  app.api = async (path, options) => {
    assert.equal(path, "conversations/chat/messages");
    assert.equal(JSON.parse(options.body).content, "hi");
    keys.push(options.headers["Idempotency-Key"]);
    if (keys.length < 3) throw new Error("response lost");
  };
  await assert.rejects(app.sendStandard("chat", "hi"), /response lost/);
  await app.sendStandard("chat", "hi");
  assert.equal(keys.length, 3);
  assert.ok(keys[0]);
  assert.deepEqual(keys, Array(3).fill(keys[0]));
  await app.sendStandard("chat", "hi");
  assert.notEqual(keys[3], keys[0]);
  let calls = 0;
  app.api = async () => { calls++; throw Object.assign(new Error("busy"), {status: 409}); };
  await assert.rejects(app.sendStandard("chat", "hi"), /busy/);
  assert.equal(calls, 1);

  const user = {role: "user", id: "u"};
  const failed = {role: "assistant", id: "a", status: "audio_failed", finished_at: "old"};
  const done = {...failed, status: "complete"};
  const next = {...done, id: "b"};
  const path = "conversations/chat/messages";
  const requests = [];
  app.api = async url => { requests.push(url); return [done, next]; };
  assert.deepEqual(await app.loadHistory("chat", [user, failed, next]), [user, done, next]);
  assert.equal(requests[0], path + "?after=u");
  assert.equal(app.settledPrefix([user, {...done, finished_at: null}]), 1);
  assert.equal(app.settledPrefix([user, done, next]), 3);
  app.api = async url => {
    requests.push(url);
    if (url.includes("?")) throw Object.assign(new Error("cursor expired"), {status: 409});
    return [];
  };
  assert.deepEqual(await app.loadHistory("chat", [user, done]), []);
  assert.deepEqual(requests.slice(1), [path + "?after=a", path]);
  console.log("Standard chat retry and history synchronization checks passed");
}
main().catch(error => { console.error(error); process.exitCode = 1; });
