// M2 analysis of the run JSON written by run_m2.luau.  node design/balance/g/m2/ana_m2.mjs <prefix> [seeds]
// e.g. node design/balance/g/m2/ana_m2.mjs design/balance/g/m2/runs/nc 1,2,3
import fs from "node:fs";

const prefix = process.argv[2] || "design/balance/g/m2/runs/nc";
const seeds = (process.argv[3] || "1,2,3").split(",").map(Number);
const runs = {};
for (const s of seeds) runs[s] = JSON.parse(fs.readFileSync(`${prefix}-${s}.json`, "utf8"));

const mmss = (p) => (p == null ? "-" : `${Math.floor(p / 60)}:${String(Math.round(p) % 60).padStart(2, "0")}`);
const k = (y) => (y >= 1e6 ? (y / 1e6).toFixed(2) + "M" : y >= 1e3 ? (y / 1e3).toFixed(1) + "k" : String(Math.round(y)));
const out = [];
const P = (...a) => out.push(a.join(" "));

for (const s of seeds) {
	const r = runs[s], m = r.m2;
	const ev = m.ev, tel = m.tel;
	const tel1 = tel.filter((x) => x.s === 1);
	const firstCalf = ev.find((e) => e.n === "Herd.CalfBought");
	const sales = ev.filter((e) => e.n === "Market.CowSold" && !e.off);
	const firstSale = sales[0], secondSale = sales[1];
	P(`\n## seed ${s}  (errors ${r.errorCount}, rejected ${JSON.stringify(r.rejectedBy)}, policy at start ${JSON.stringify(m.sess[0].policy)})`);

	// 1. minute by minute ------------------------------------------------------------
	P(`\n### minute by minute, session 1 (seed ${s})`);
	P("| min | herd/cap end | yen start | tutorial steps current | A s | C s | sales n / yen | rewards n / yen | max claims shown | upgradable (any s) | other events |");
	P("|---|---|---|---|---|---|---|---|---|---|---|");
	for (let mi = 0; mi < 15; mi++) {
		const w = tel1.filter((x) => x.p >= mi * 60 && x.p < (mi + 1) * 60);
		if (!w.length) continue;
		const steps = [...new Set(w.map((x) => x.tq.replace("tut.", "")))].join(", ");
		const A = w.filter((x) => x.A).length, C = w.filter((x) => x.C).length;
		const ew = ev.filter((e) => e.s === 1 && !e.off && e.p >= mi * 60 && e.p < (mi + 1) * 60);
		const sl = ew.filter((e) => e.n === "Market.CowSold");
		const rw = ew.filter((e) => e.n === "Rewards.Granted" && e.yen > 0);
		const fu = [...new Set(w.flatMap((x) => (x.fu ? x.fu.split(",") : [])))].join(",");
		const other = [];
		const cb = ew.filter((e) => e.n === "Herd.CalfBought");
		if (cb.length) other.push(`${cb.length} calves bought`);
		for (const e of ew.filter((e) => e.n === "Facilities.Upgraded")) other.push(`${e.id} L${e.level} @${mmss(e.p)}`);
		const un = ew.filter((e) => e.n === "Unlocks.Granted").map((e) => e.flag);
		if (un.length) other.push(`unlocks: ${un.join(",")}`);
		const last = w[w.length - 1];
		P(`| ${mi} | ${last.herd}/${last.cap} | ${k(w[0].yen)} | ${steps} | ${A} | ${C} | ${sl.length} / ${k(sl.reduce((a, e) => a + (e.total || 0), 0))} | ${rw.length} / ${k(rw.reduce((a, e) => a + e.yen, 0))} | ${Math.max(...w.map((x) => x.off + x.coll))} | ${fu || "-"} | ${other.join("; ")} |`);
	}

	// 2. tutorial steps ----------------------------------------------------------------
	P(`\n### tutorial steps (seed ${s}; played time)`);
	P("| step | current | completed | claimed | kind at current | possible at current | facility check at current |");
	P("|---|---|---|---|---|---|---|");
	for (const q of m.stepOrder) {
		const st = m.steps[q];
		const c = st.current;
		let fac = "";
		if (c.fac) fac = `L${c.fac.level}->${c.fac.level + 1} cost ${c.fac.nextCost}, reqMet ${c.fac.reqMet}${c.fac.reqMet ? "" : " missing " + JSON.stringify(c.fac.missing)}, afford ${c.fac.afford} (yen ${c.yen}, finished ${c.finished})`;
		P(`| ${q} | ${mmss(c.p)} | ${st.done ? mmss(st.done.p) : "-"} | ${st.claimed ? mmss(st.claimed.p) : "-"} | ${c.kind} | ${c.possible} | ${fac} |`);
	}
	// facility-step first moment the requirement was met (from telemetry upgradable list is affordability-bound; use steps)
	// 3. dead zone ----------------------------------------------------------------------
	const t0 = firstCalf.t, t1 = firstSale.t;
	const zone = tel1.filter((x) => x.t > t0 && x.t < t1);
	const longest = (key) => {
		let best = { len: 0 }, cur = null;
		for (const x of zone) {
			if (!x[key]) { if (!cur) cur = { from: x.p, to: x.p, len: 1 }; else { cur.to = x.p; cur.len++; } if (cur.len > best.len) best = { ...cur }; }
			else cur = null;
		}
		return best;
	};
	const LA = longest("A"), LB = longest("B"), LC = longest("C");
	P(`\n### dead zone seed ${s}: first calf ${mmss(firstCalf.p)}, first sale ${mmss(firstSale.p)}`);
	P(`- longest without a guided step action (A): ${LA.len}s (${mmss(LA.from)}-${mmss(LA.to)})`);
	P(`- longest without any action incl. claims/purchases/sales (B): ${LB.len}s (${mmss(LB.from)}-${mmss(LB.to)})`);
	P(`- longest without any action incl. a ready care action (C): ${LC.len}s (${mmss(LC.from)}-${mmss(LC.to)})`);
	P(`- seconds in zone: ${zone.length}; with A ${zone.filter((x) => x.A).length}; B ${zone.filter((x) => x.B).length}; C ${zone.filter((x) => x.C).length}`);

	// 4. first sale +30 s ---------------------------------------------------------------
	const w30 = ev.filter((e) => e.s === 1 && e.t >= t1 && e.t <= t1 + 30);
	const tw = tel1.filter((x) => x.t >= t1 && x.t <= t1 + 30);
	const rw30 = w30.filter((e) => e.n === "Rewards.Granted");
	P(`\n### first sale + 30 s (seed ${s}): sale ${k(firstSale.total)} ${firstSale.label} at ${mmss(firstSale.p)}`);
	P(`- unlocks: ${w30.filter((e) => e.n === "Unlocks.Granted").map((e) => e.flag).join(", ") || "none"}`);
	P(`- claims shown ready: max at once ${Math.max(...tw.map((x) => x.off))} (+ collection ${Math.max(...tw.map((x) => x.coll))}); held max ${Math.max(...tw.map((x) => x.held))}; offered keys seen: ${[...new Set(tw.flatMap((x) => (x.offk ? x.offk.split(",") : [])))].join(", ")}`);
	P(`- rewards paid: ${rw30.length} grants, ¥${Math.round(rw30.reduce((a, e) => a + e.yen, 0))} (${rw30.filter((e) => e.yen > 0).map((e) => e.reason + " " + e.yen).join("; ")})`);
	P(`- sales in window: ${w30.filter((e) => e.n === "Market.CowSold").map((e) => e.total).join(", ")}`);
	P(`- facilities upgradable during window: ${[...new Set(tw.flatMap((x) => (x.fu ? x.fu.split(",") : [])))].join(",") || "none"}; upgrades bought: ${w30.filter((e) => e.n === "Facilities.Upgraded").map((e) => e.id + " L" + e.level).join(", ") || "none"}`);
	const openTel = tel1.find((x) => !x.dl);
	P(`- daily quests open at ${openTel ? mmss(openTel.p) : "never in s1"}; second sale at ${secondSale ? mmss(secondSale.p) : "-"}; gate = later of 2nd sale and 6:00`);
	const ten = tel1.filter((x) => x.p < 600);
	P(`- first 10 min: max claims shown at once ${Math.max(...ten.map((x) => x.off))}, incl. collection milestones ${Math.max(...ten.map((x) => x.off + x.coll))}, max held ${Math.max(...ten.map((x) => x.held))}`);
	const after = tel1.filter((x) => x.p >= 600);
	if (after.length) P(`- 10-20 min: max claims shown at once ${Math.max(...after.map((x) => x.off + x.coll))}`);

	// 5. reward yen per minute -------------------------------------------------------------
	const rewardsS1 = ev.filter((e) => e.n === "Rewards.Granted" && e.s === 1);
	const perMin = [];
	for (let mi = 0; mi < 15; mi++) perMin.push(Math.round(rewardsS1.filter((e) => e.p >= mi * 60 && e.p < (mi + 1) * 60).reduce((a, e) => a + e.yen, 0)));
	const r15 = perMin.reduce((a, b) => a + b, 0);
	P(`\n### reward yen per minute, first 15 min (seed ${s}): ${perMin.join(" / ")}; total ¥${r15} = ¥${Math.round(r15 / 15)}/min`);
	const byReason = {};
	for (const e of rewardsS1.filter((e) => e.p < 900)) { const c = e.reason.split(/[:.]/)[0]; byReason[c] = (byReason[c] || 0) + e.yen; }
	P(`- by kind (0-15 min): ${JSON.stringify(byReason)}`);
	const leave = m.sess.filter((x) => !x.starting), join = m.sess.filter((x) => x.starting);
	const share = (n) => {
		const L = leave[n - 1];
		if (!L) return "n/a";
		const rew = ev.filter((e) => e.n === "Rewards.Granted" && e.s <= n).reduce((a, e) => a + e.yen, 0);
		const rs = L.runStats;
		const org = (rs["sales.auction.yen"] || 0) + (rs["sales.cuts.yen"] || 0) + (rs["sales.contracts.yen"] || 0) + (rs["sales.retail.yen"] || 0);
		const earned = L.earnedLife;
		return `earned ¥${k(earned)}, rewards (event sum) ¥${k(rew)} = ${(100 * rew / earned).toFixed(1)}%, organic ¥${k(org)} = ${(100 * org / earned).toFixed(1)}%`;
	};
	P(`- session 1: ${share(1)}`);
	P(`- sessions 1-3 (incl. the two offline gaps): ${share(3)}`);
	const onlineRew = ev.filter((e) => e.n === "Rewards.Granted" && e.s <= 3 && !e.off).reduce((a, e) => a + e.yen, 0);
	P(`- rewards events tagged offline in s<=3: ${ev.filter((e) => e.n === "Rewards.Granted" && e.off && e.s <= 3).length}; online reward yen s1-3 ¥${k(onlineRew)}`);

	// 6. herd and income at 10 and 30 min played --------------------------------------------
	const ser = r.series;
	const org = (x) => x.auction + x.cuts + x.contractYen + x.retail;
	const at = (p) => ser.filter((x) => x.played <= p).slice(-1)[0];
	for (const p of [600, 1800, 3600]) {
		const a = at(p), b = at(p - 600);
		if (!a || !b) continue;
		P(`- played ${p / 60} min (elapsed ${mmss(a.t)}): herd ${a.herd}/${a.cap}, stars ${JSON.stringify(a.stars)}, organic over prev 10 played min ¥${k((org(a) - org(b)) / 10)}/min, all yen ¥${k((a.earned - b.earned) / 10)}/min, EMA ¥${k(a.ema)}/min, wallet ¥${k(a.yen)}, best ${a.best}, fac ${JSON.stringify(a.fac)}`);
	}

	// 7. session openings ---------------------------------------------------------------------
	P(`\n### session openings (seed ${s})`);
	P("| session | offline earned (catchUp) | simulated / away | sold offline (auction yen) | processed offline | restock bought (spent) / declined (reasons) | feed yen / all spent offline | herd at leave (stars) -> on return | finished waiting | wallet leave -> return | A/B/C s of first 30 | first-30s options |");
	P("|---|---|---|---|---|---|---|---|---|---|---|---|");
	const joins = m.sess.filter((x) => x.starting && x.t > 0);
	for (let i = 0; i < joins.length; i++) {
		const J = joins[i], L = leave[i];
		if (!L) continue;
		const d = (key) => (J.runStats[key] || 0) - (L.runStats[key] || 0);
		const off = r.offline[i];
		const sn = i + 2;
		const w = tel.filter((x) => x.s === sn).slice(0, 30);
		const opts = new Set();
		let maxClaims = 0;
		for (const x of w) {
			if (x.A) opts.add(`tutorial ${x.tq.replace("tut.", "")} (${x.k})`);
			maxClaims = Math.max(maxClaims, x.off + x.coll);
			if (x.calf) opts.add("calf affordable+free pen");
			if (x.fu) opts.add(`upgrade ${x.fu.split(",").length} buildings`);
			if (x.fin) opts.add(`${x.fin} finished to sell`);
		}
		opts.add(`up to ${maxClaims} claims shown`);
		const decl = ["unprofitable", "wallet", "noPen", "noBreed"].filter((r2) => d("restock.declined." + r2)).map((r2) => `${r2} ${d("restock.declined." + r2)}`).join(", ");
		P(`| ${sn} | ¥${k(off.earned)} | ${Math.round(off.simulated / 60)} / ${Math.round(off.away / 60)} min | ${d("cows.sold")} (¥${k(d("sales.auction.yen"))}) | ${d("cows.processed")} | ${d("restock.bought")} (¥${k(d("restock.spent"))}) / ${d("restock.declined")}${decl ? " (" + decl + ")" : ""} | ¥${k(d("feed.yen"))} / ¥${k(d("yen.spent"))} | ${L.herd}/${L.cap} ${JSON.stringify(L.stages.stars)} staff ${L.stages.staff} -> ${J.herd}/${J.cap} | ${J.finishedNow} | ¥${k(L.yen)} -> ¥${k(J.yen)} | ${w.filter((x) => x.A).length}/${w.filter((x) => x.B).length}/${w.filter((x) => x.C).length} | ${[...opts].join("; ")} |`);
	}

	// competence checks ------------------------------------------------------------------------
	const pensUps = ev.filter((e) => e.n === "Facilities.Upgraded" && e.id === "pens");
	const pensReady = [];
	let prev = false;
	for (const x of tel) { const has = (x.fu || "").split(",").includes("pens"); if (has && !prev) pensReady.push(x.p); prev = has; }
	P(`\n### bot checks (seed ${s})`);
	P(`- pens levels bought at played: ${pensUps.map((e) => "L" + e.level + " " + mmss(e.p) + (e.off ? "(off)" : "")).join(", ")}; pens upgradable (afford+req) first seen at: ${pensReady.map(mmss).join(", ")}`);
	let calfIdle = 0, run = 0;
	for (const x of tel) { if (x.calf) { run++; calfIdle = Math.max(calfIdle, run); } else run = 0; }
	P(`- longest stretch with a free pen AND an affordable calf: ${calfIdle}s; seconds with free pen+affordable calf: ${tel.filter((x) => x.calf).length} of ${tel.length}`);
	P(`- tutorial at end: ${tel[tel.length - 1].tq}; steps claimed: ${m.stepOrder.filter((q) => m.steps[q].claimed).length}`);
	const up = ev.filter((e) => e.n === "Facilities.Upgraded" && !e.off).map((e) => `${e.id}${e.level}@${mmss(e.p)}`);
	P(`- all upgrades: ${up.join(" ")}`);
	P(`- staff: ${ev.filter((e) => e.n === "Staff.Hired").map((e) => e.id + "@" + mmss(e.p)).join(" ") || "none"}`);
}
const dest = process.argv[4];
if (dest) fs.writeFileSync(dest, out.join("\n") + "\n");
console.log(out.join("\n"));
