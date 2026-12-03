import { readFileSync } from "node:fs";
import vm from "node:vm";

const files = ["admin.html"];
for (const file of files) {
  const html = readFileSync(file, "utf8");
  const matches = [...html.matchAll(/<script\\b([^>]*)>([\\s\\S]*?)<\\/script>/gi)];
  let checked = 0;
  for (const [index, match] of matches.entries()) {
    const attrs = match[1] ?? "";
    const source = match[2] ?? "";
    if (/\\bsrc\\s*=/i.test(attrs) || !source.trim()) continue;
    if (/\\btype\\s*=\\s*["']application\\/ld\\+json["']/i.test(attrs)) continue;
    new vm.Script(source, { filename: `${file}:inline-script-${index + 1}` });
    checked++;
  }
  if (checked === 0) throw new Error(`No inline JavaScript scripts checked in ${file}`);
  console.log(`${file}: ${checked} inline script(s) passed syntax validation`);
}
