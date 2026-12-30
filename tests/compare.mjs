// The reference graph mirrors the two consumer patterns documented in README.
import { writeFileSync } from "node:fs";
import * as Output from "alchemy/Output";
import * as Effect from "effect/Effect";

const names = ["chat", "engine", "migrated", "compute"];
const resources = names.map((FQN) => new Output.ResourceExpr({ FQN }));
const [chat, engine, migrated, compute] = resources;
let calls;
const shared = Output.map(chat.label, (value) => {
  calls += "s";
  return value;
});
const ids = Output.map(Output.all(shared, engine.label), (pair) => {
  calls += "j";
  return pair.join(",");
});
const ready = Output.map(Output.all(shared, migrated, compute), ([label]) => {
  calls += "r";
  return label;
});
const combined = Output.named(Output.all(ids, ready, shared, Output.literal(null)), "CONFIG_IDS");

// Index zero means the binding itself is absent. Other cases include
// undefined as an own property, which a JSON round trip would erase.
function snapshot(code, name) {
  return [
    undefined,
    undefined,
    null,
    {},
    { label: undefined },
    { label: null },
    { label: name },
    { label: "β,測試" },
    { label: "" },
  ][code];
}

function encode(value) {
  if (value === undefined) return "missing";
  if (value === null) return "null";
  if (typeof value === "string") return "text:" + value;
  throw new Error("Unexpected reference output");
}

const rows = [];
for (let n = 0; n < 9 ** 2 * 4 ** 2; n++) {
  const codes = [n % 9, Math.floor(n / 9) % 9, Math.floor(n / 81) % 4, Math.floor(n / 324)];
  const bindings = {};
  for (const [i, code] of codes.entries()) {
    if (code !== 0) bindings[names[i]] = snapshot(code, names[i]);
  }
  calls = "";
  const dependencies = Object.keys(Output.upstream(combined));
  const result = Effect.runSync(Effect.match(Output.evaluate(combined, bindings), {
    onSuccess: (values) => values.map(encode),
    onFailure: (error) => {
      if (error._tag !== "MissingSourceError") throw error;
      return null;
    },
  }));
  rows.push({ codes, dependencies, calls, result });
}
writeFileSync(process.argv[2], JSON.stringify(rows));
console.log("Alchemy reference cases", rows.length, "resolved", rows.filter((r) => r.result).length);
