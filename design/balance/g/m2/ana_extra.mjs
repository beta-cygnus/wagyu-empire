// M2 extra figures from the run JSON of run_m2.luau.  node design/balance/g/m2/ana_extra.mjs <prefix> [seeds]
import fs from "node:fs";
const prefix = process.argv[2] || "design/balance/g/m2/runs/nc";
const seeds = (process.argv[3] || "1,2,3").split(",").map(Number);
const k = (y) => (Math.abs(y) >= 1e6 ? (y / 1e6).toFixed(2) + "M" : Math.abs(y) >= 1e3 ? (y / 1e3).toFixed(1) + "k" : String(Math.round(y)));
const ORG = ["sales.auction.yen", "sales.cuts.yen", "sales.contracts.yen", "sales.retail.yen"];
for (const s of seeds) {
	const r = JSON.parse(fs.readFileSync(`${prefix}-${s}.json`, "utf8"));
	const m = r.m2, ev = m.ev;
	const leave = m.sess.filter((x) => !x.starting), joins = m.sess.filter((x) => x.starting);
	const rew = (pred) => ev.filter((e) => e.n === "Rewards.Granted" && pred(e)).reduce((a, e) => a + e.yen, 0);
	const isAch = (e) => e.reason.startsWith("achievement");
	console.log(`\n# seed ${s}`);
	for (const n of [1, 3]) {
		const L = leave[n - 1];
		const all = rew((e) => e.s <= n), noAch = rew((e) => e.s <= n && !isAch(e));
		console.log(`- sessions 1-${n}: earned ¥${k(L.earnedLife)}; rewards ¥${k(all)} (${(100 * all / L.earnedLife).toFixed(1)}%); without achievements ¥${k(noAch)} (${(100 * noAch / (L.earnedLife - all + noAch)).toFixed(1)}% of earned-without-achievements)`);
	}
	const per = [];
	for (let mi = 0; mi < 15; mi++) per.push(rew((e) => e.s === 1 && e.p >= mi * 60 && e.p < (mi + 1) * 60 && !isAch(e)));
	console.log(`- reward yen/min 0-15 without achievements: ${per.map(Math.round).join(" / ")}; mean ¥${Math.round(per.reduce((a, b) => a + b, 0) / 15)}`);
	const orgOf = (x) => ORG.reduce((a, key) => a + (x.runStats[key] || 0), 0);
	// online organic per session and offline per gap
	for (let i = 0; i < leave.length; i++) {
		const J = joins[i], L = leave[i];
		const online = orgOf(L) - orgOf(J);
		const split = ORG.map((key) => key.split(".")[1] + " " + k((L.runStats[key] || 0) - (J.runStats[key] || 0))).join(", ");
		const rOn = rew((e) => e.s === i + 1);
		let line = `- session ${i + 1} online: organic ¥${k(online)} (${split}) = ¥${k(online / 20)}/min; rewards ¥${k(rOn)}`;
		const off = r.offline[i];
		if (off && joins[i + 1]) line += `; following gap: earned ¥${k(off.earned)} = ¥${k(off.earned / (off.away / 60))}/away-min (${(100 * (off.earned / (off.away / 60)) / (online / 20)).toFixed(0)}% of this session's online organic per min), ¥${k(off.earned / Math.max(1, off.simulated / 60))}/simulated-min`;
		console.log(line);
	}
	// claims shown incl. collection milestones in the first 10 min
	const t10 = m.tel.filter((x) => x.s === 1 && x.p < 600);
	const over = t10.filter((x) => x.off + x.coll > 3);
	console.log(`- first 10 min: seconds with more than 3 claims shown (quests/dailies/achievements/gifts + collection milestones): ${over.length}${over.length ? " at " + [...new Set(over.map((x) => x.p))].slice(0, 6).join(",") + " s; e.g. " + over[0].offk + " + " + over[0].coll + " collection" : ""}`);
	const coll = ev.filter((e) => e.n === "Rewards.Granted" && e.s === 1 && e.reason.startsWith("collection") && e.p < 600).map((e) => `${e.reason}@${e.p}s ¥${e.yen}`);
	console.log(`- collection milestones claimed in first 10 min: ${coll.join(", ")}`);
	const a = r.series.filter((x) => x.played <= 1800).slice(-1)[0];
	console.log(`- at played 30 min: contracts done ${a.contracts}, sold ${a.sold}, processed ${a.processed}`);
}
