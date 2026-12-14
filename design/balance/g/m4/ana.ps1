# M4 analysis of the run JSON in design/balance/g/m4/runs (PowerShell, no Luau run needed).
#   powershell -File design/balance/g/m4/ana.ps1 A     Part A table (yen / earned / herd at 30, 60, 120 played min)
#   powershell -File design/balance/g/m4/ana.ps1 B     Part B table (per stage, branch, seed)
#   powershell -File design/balance/g/m4/ana.ps1 E     Part E (reward window rule) over every run file
param([string]$what = "A")
$dir = "design/balance/g/m4/runs"
function M($x) { if ($null -eq $x) { return "-" }; $a=[math]::Abs($x); if ($a -ge 1e9) { "{0:N2}B" -f ($x/1e9) } elseif ($a -ge 1e6) { "{0:N2}M" -f ($x/1e6) } elseif ($a -ge 1e3) { "{0:N1}k" -f ($x/1e3) } else { "{0:N0}" -f $x } }

if ($what -eq "A") {
  $vars = "optimizer","passes","boosts","skips"
  $rows = @{}
  foreach ($v in $vars) { foreach ($s in 1,2,3) {
    $f = "$dir/partA-$v-$s.json"; if (-not (Test-Path $f)) { continue }
    $r = Get-Content $f -Raw | ConvertFrom-Json
    $rows["$v-$s"] = $r
  } }
  "| variant | seed | R$ | min | wallet | earned (life) | ratio wallet / earned vs optimizer | herd/cap | tier | fac lvls | research | best | skips bought / refused | restock bought/declined | errors |"
  "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
  foreach ($v in $vars) { foreach ($s in 1,2,3) {
    $r = $rows["$v-$s"]; if ($null -eq $r) { continue }
    $o = $rows["optimizer-$s"]
    foreach ($m in 30,60,120) {
      $p = $m*60
      $e = $r.series | Where-Object { $_.played -ge $p } | Select-Object -First 1
      if ($null -eq $e) { $e = $r.series[-1] }
      $oe = $null; if ($o) { $oe = $o.series | Where-Object { $_.played -ge $p } | Select-Object -First 1; if ($null -eq $oe) { $oe = $o.series[-1] } }
      $robux = ($r.purchases.list | Where-Object { $_.played -le $p } | ForEach-Object { $_ })
      $rb = 0; foreach ($x in $robux) { if ($x.kind -eq "pass") { $rb += @{vip=399;offline_plus=249;auto_care=199;big_ranch=299;lucky_genes=199}[$x.id] } else { $rb += @{starter_pack=99;skip_30m=39;skip_2h=119;boost_s=59;boost_l=179;yen_s=49;yen_m=129;yen_l=349;yen_xl=799}[$x.id] } }
      $ratio = "-"; if ($oe -and $v -ne "optimizer") { $ratio = "{0:N2}x / {1:N2}x" -f ($e.yen/[math]::Max($oe.yen,1)), ($e.earnedLife/[math]::Max($oe.earnedLife,1)) }
      $sk = ($r.purchases.list | Where-Object { $_.id -like "skip*" -and $_.played -le $p }).Count
      "| $v | $s | $rb | $m | $(M $e.yen) | $(M $e.earnedLife) | $ratio | $($e.herd)/$($e.cap) | $($e.tier) | $($e.facLevels) | $($e.research) | $($e.best) | $sk / $($r.m4.skipRefused) | $($r.m4.restockBought)/$($r.m4.restockDeclined) | $($r.errorCount) |"
    }
  } }
  ""
  "Bot checks (event log): first sale / pens L1 / tut.more_pens / tut.grade_check (last lesson ack) / Butchery / first staff / acks / rejected"
  foreach ($k in ($rows.Keys | Sort-Object)) { $r = $rows[$k]
    $rej = 0; foreach ($p in $r.rejected.PSObject.Properties) { $rej += $p.Value }
    $cmds = 0; foreach ($p in $r.commands.PSObject.Properties) { $cmds += $p.Value }
    "$k : sale $($r.firsts.first_sale.played)s, pens $($r.firsts.'facility.pens'.played)s, more_pens $($r.firsts.'quest:tut.more_pens'.played)s, grade_check $($r.firsts.'quest:tut.grade_check'.played)s, butchery $($r.firsts.'facility.butchery'.played)s, staff $($r.firsts.first_staff.played)s, acks $($r.m4.acks), cmds $cmds rejected $rej, purchases: " + (($r.purchases.list | ForEach-Object { "$($_.id)@$($_.played)" + $(if ($_.yen) { "=" + (M $_.yen) } else { "" }) }) -join " ")
  }
}

if ($what -eq "B" -or $what -eq "D") {
  $set = if ($what -eq "B") { "core" } else { "passes" }
  "| stage | branch | seed | wallet change | organic earned | all earned (incl. rewards) | fac lvls + research gained | herd after / cap (before) | finished after | sold (offline) | refills / declined (unprofitable, wallet, noPen, noBreed) | refill spend | feed spent | grades sold | rewards | errors |"
  "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
  $data = @{}
  foreach ($s in 1,2,3) { $f = "$dir/partB-$set-$s.json"; if (Test-Path $f) { $data[$s] = Get-Content $f -Raw | ConvertFrom-Json } }
  $first = $data.Values | Select-Object -First 1
  if ($null -eq $first) { return }
  for ($i = 0; $i -lt $first.stages.Count; $i++) {
    foreach ($bn in ($first.stages[$i].branches | ForEach-Object { $_.name })) {
      foreach ($s in 1,2,3) { $d = $data[$s]; if ($null -eq $d -or $d.stages.Count -le $i) { continue }
        $st = $d.stages[$i]; $b = $st.branches | Where-Object { $_.name -eq $bn }; if ($null -eq $b) { continue }
        $g = ($b.acc.grades.PSObject.Properties | Sort-Object Name | ForEach-Object { "$($_.Name)x$($_.Value)" }) -join " "
        "| $([int]($st.stage/60))m | $bn | $s | $(M $b.dYen) | $(M $b.dOrganic) | $(M ($b.after.earned - $st.before.earned)) | +$($b.after.facLevels - $st.before.facLevels) / +$($b.after.research - $st.before.research) | $($b.after.herd)/$($b.after.cap) ($($st.before.herd)) | $($b.after.finished) | $($b.dSold) ($($b.acc.offlineSold)) | $($b.dRestock) / $($b.dDeclined) ($($b.dDeclUnprofitable), $($b.dDeclWallet), $($b.dDeclNoPen), $($b.dDeclNoBreed)) | $(M $b.dRestockSpent) | $(M $b.dFeed) | $g | $(M $b.acc.rewards) | $($b.acc.errorCount) |"
      }
    }
  }
  ""
  "Ratios per stage and seed"
  for ($i = 0; $i -lt $first.stages.Count; $i++) { foreach ($s in 1,2,3) { $d = $data[$s]; if ($null -eq $d -or $d.stages.Count -le $i) { continue }
    $st = $d.stages[$i]; $y = @{}; $o = @{}; foreach ($b in $st.branches) { $y[$b.name] = $b.dYen; $o[$b.name] = $b.dOrganic }
    $q = $st.quotes
    if ($set -eq "core") {
      "stage $([int]($st.stage/60))m seed $s : wallet $(M $st.before.yen), herd $($st.before.herd)/$($st.before.cap), yenPerMin $(M $st.before.yenPerMin), ema $(M $st.before.ema); 2h/30m skip = {0:N2}; skip30/play30 = {1:N2}; skip2h/play2h = {2:N2}; skip30/away30 = {3:N2}; skip2h/away2h = {4:N2}; skip30/away60 = {5:N2}; boost_s gain vs play30 = {6}; boost_l gain vs play2h = {7}; ORGANIC: skip30/play30 = {8:N2}; skip2h/play2h = {9:N2}; skip30/away30 = {10:N2}; skip2h/away2h = {11:N2}; boost_s gain {12}; boost_l gain {13}; packs: starter $(M $q.starter_pack) yen_s $(M $q.yen_s) yen_m $(M $q.yen_m) yen_l $(M $q.yen_l) yen_xl $(M $q.yen_xl)" -f `
        ($y["skip_2h"]/$y["skip_30m"]), ($y["skip_30m"]/$y["play_30m"]), ($y["skip_2h"]/$y["play_2h"]), ($y["skip_30m"]/$y["away_30m"]), ($y["skip_2h"]/$y["away_2h"]), ($y["skip_30m"]/$y["away_60m"]), (M ($y["boost_s+play_30m"]-$y["play_30m"])), (M ($y["boost_l+play_2h"]-$y["play_2h"])), ($o["skip_30m"]/$o["play_30m"]), ($o["skip_2h"]/$o["play_2h"]), ($o["skip_30m"]/$o["away_30m"]), ($o["skip_2h"]/$o["away_2h"]), (M ($o["boost_s+play_30m"]-$o["play_30m"])), (M ($o["boost_l+play_2h"]-$o["play_2h"]))
    } else {
      $line = "stage $([int]($st.stage/60))m seed $s : play30 $(M $y['play_30m'])"
      foreach ($b in $st.branches) { if ($b.name -ne "play_30m") { $line += "; $($b.name) gain $(M ($b.dYen - $y['play_30m']))" } }
      $line
    }
  } }
}

if ($what -eq "E") {
  "| run | payments | minute-priced yen paid | over the G8 ledger (not floor) | over a sliding 30-min window | worst paid / organic in a window (excluding floor-only windows) | organic while away/skipping (not in window) |"
  "|---|---|---|---|---|---|---|"
  foreach ($f in Get-ChildItem "$dir/partA-*.json") { $r = Get-Content $f.FullName -Raw | ConvertFrom-Json; $e = $r.m4.rule
    "| $($f.BaseName) | $($e.payments) | $(M $e.paidYen) | $($e.ledgerOver) ($(M $e.ledgerOverYen)) | $($e.slideOver) (max excess $(M $e.slideMaxExcess)) | {0:N2} | $(M $e.offlineOrganic) |" -f $e.slideMaxRatio }
  foreach ($f in Get-ChildItem "$dir/partB-*.json") { $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    $e = $r.mainRule; if ($e) { "| $($f.BaseName) main line | $($e.payments) | $(M $e.paidYen) | $($e.ledgerOver) ($(M $e.ledgerOverYen)) | $($e.slideOver) (max excess $(M $e.slideMaxExcess)) | {0:N2} | $(M $e.offlineOrganic) |" -f $e.slideMaxRatio }
    $n=0; $pay=0; $lo=0; $so=0; $mx=0; $worst=0
    foreach ($st in $r.stages) { foreach ($b in $st.branches) { $e=$b.rule; $n += $e.payments; $pay += $e.paidYen; $lo += $e.ledgerOver; $so += $e.slideOver; if ($e.slideMaxExcess -gt $mx) { $mx = $e.slideMaxExcess }; if ($e.slideMaxRatio -gt $worst) { $worst = $e.slideMaxRatio } } }
    "| $($f.BaseName) all branches | $n | $(M $pay) | $lo | $so (max excess $(M $mx)) | {0:N2} | - |" -f $worst
  }
}
