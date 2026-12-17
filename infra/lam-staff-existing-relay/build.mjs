// Builds the single module deployed as lam-bug-relay: reviewed reporter bundle + Staff wrapper.
// Usage: node build.mjs <out.js>
import {readFileSync, writeFileSync} from "node:fs";
import {createHash} from "node:crypto";

const here = new URL(".", import.meta.url);
const read = p => readFileSync(new URL(p, here), "utf8").replace(/\r\n/g, "\n");
let relay = read("../../SignalementLAM/worker.js");

function once(text, from, to) {
  const parts = text.split(from);
  if (parts.length !== 2) throw new Error("expected exactly one occurrence of: " + from.slice(0, 80));
  return parts[0] + to + parts[1];
}
// 1. The private-beta cutoff ends: reporting stays available.
relay = once(relay, "return Date.now()>=zt||![", "return![");
// 2. The supervisor's trusted installation is exempt from the daily caps.
relay = once(relay, "AND (SELECT COUNT(*) FROM reports WHERE device=? AND day=?)<3",
  "AND ((SELECT COUNT(*) FROM reports WHERE device=? AND day=?)<3 OR EXISTS(SELECT 1 FROM staff_trusted_devices WHERE device=?))");
relay = once(relay, "AND (SELECT COUNT(*) FROM reports WHERE day=?)<30",
  "AND ((SELECT COUNT(*) FROM reports WHERE day=?)<30 OR EXISTS(SELECT 1 FROM staff_trusted_devices WHERE device=?))");
relay = once(relay, ",a.device,a.id,i,n,a.device,n,a.device,i,i).run()", ",a.device,a.id,i,n,a.device,n,a.device,i,a.device,i,a.device).run()");
relay = once(relay, "export{re as default};", "const __lamRelay=re;");

const strip = src => src.replace(/^import .*$/gm, "").replace(/^export default .*$/gm, "").replace(/^export /gm, "");
const staff = strip(read("staff.mjs"));
const wrapper = strip(read("same-worker.mjs"));
const out = `${relay}
const __lamStaff=(()=>{
${staff}
${wrapper}
return {withStaffOnExistingRelay};
})();
export default __lamStaff.withStaffOnExistingRelay(__lamRelay);
`;
writeFileSync(process.argv[2], out);
console.log(createHash("sha256").update(out).digest("hex"), out.length);
