#!/usr/bin/env node
import { readFileSync } from "node:fs";
import { Lexer, splitProgram, commandPosition } from "./fm-arm-command-policy.mjs";
import { invokesEntrypoints } from "./fm-ask-user-command-policy.mjs";

const entries = ["fm-send.sh", "fm-brief.sh", "fm-spawn.sh"];
const basename = (value) => value.split("/").at(-1);

function analyze(command) {
  const lexed = new Lexer(command).tokenize();
  const { nodes, separators } = splitProgram(lexed.tokens);
  const actions = [];
  let reads = [];
  let whole = !lexed.error && nodes.length > 0 && separators.every((s) => ["newline", ";", "&&"].includes(s));
  for (const node of nodes) {
    const position = commandPosition(node);
    const name = basename(position.command?.value ?? "");
    const args = position.words.slice(position.index + 1).map((word) => word.value);
    if (entries.includes(name) && !(args.length === 1 && ["--help", "-h"].includes(args[0]))) actions.push({ name, args });
    if (name === "lavish-axi" && args.some((arg) => /\.(html|md)$/.test(arg)) && !["poll", "end", "stop", "export", "playbook", "design", "--help"].includes(args[0])) actions.push({ name, args });
    if (/^(python3?|bun|node)$/.test(name) && /\bdecisions\b/.test(command) && /\b(add|render|show)\s*\(/.test(command)) actions.push({ name: "question", args: [] });
    if (name !== "cat" || position.index !== 0 || args.length === 0 || node.some((t) => t.type !== "word" || !t.literal || t.subs.length)) whole = false;
    if (args.some((arg) => arg !== "--" && arg.startsWith("-"))) whole = false;
    reads.push(...position.words.slice(position.index + 1).filter((word) => word.value !== "--").map((word) => ({ path: word.value, glob: word.unquotedExpansion && !word.quoted })));
  }
  const onlyHelp = !lexed.error && nodes.length === 1 && actions.length === 0 && positionIsHelp(nodes[0]);
  const protectedCall = actions.length > 0 || (!onlyHelp && invokesEntrypoints(command, entries));
  return { protected: protectedCall, actions, reads: whole ? reads : [] };
}

function positionIsHelp(node) {
  const p = commandPosition(node);
  const args = p.words.slice(p.index + 1);
  return entries.includes(basename(p.command?.value ?? "")) && args.length === 1 && ["--help", "-h"].includes(args[0].value);
}

try {
  const input = JSON.parse(readFileSync(0, "utf8"));
  process.stdout.write(JSON.stringify(analyze(input.command || "")) + "\n");
} catch (error) {
  process.stderr.write(`${error.message}\n`);
  process.exitCode = 1;
}
