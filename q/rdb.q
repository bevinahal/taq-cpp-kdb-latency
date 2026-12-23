/ RDB with full table insert + auto-drop & GC when memory > 8 GB
/ Run: taskset -c 0 q rdb.q -p 5011

MAX_MEM_BYTES: 8589934592   / 8 GB in bytes
CHECK_EVERY: 10000          / Check memory every N batches to keep hot path fast
batch_cnt: 0
drop_cnt: 0

/ Schemas matching fh_uds_tq.cpp column order
trade:([] sym:`symbol$(); price:`float$(); size:`long$(); sendTs:`timestamp$(); seq:`long$())
quote:([] sym:`symbol$(); bid:`float$(); ask:`float$(); bSize:`long$(); aSize:`long$(); sendTs:`timestamp$(); seq:`long$())

lat:([] tbl:`symbol$(); send_ns:`long$(); recv_ns:`long$(); lat_ns:`long$(); nrows:`long$())
cnt:`trade`quote!0 0

check_mem:{[]
  used:.Q.w[][`used];
  if[used > MAX_MEM_BYTES;
    drop_cnt+:1;
    t_rows:count trade;
    q_rows:count quote;
    trade::0#trade;
    quote::0#quote;
    .Q.gc[];
    -1 "[MEM-GUARD] Dropped data (#",string[drop_cnt],") | used_before=",
       string[floor used%1048576]," MB | cleared trade=",string[t_rows],
       " quote=",string[q_rows]," | used_after=",string[floor .Q.w[][`used]%1048576]," MB";
  ];
 }

upd:{[t;x]
  recv:`long$.z.p;
  n:count first x;
  cnt[t]+:n;
  s:`long$first $[t=`trade; x 3; x 5];
  `lat insert (t; s; recv; recv-s; n);
  t insert x;

  batch_cnt+:1;
  if[0 = batch_cnt mod CHECK_EVERY; check_mem[]];
 }

stats:{[]
  pct:{[v;p] s:asc v; s floor p * -1 + count s};
  show cnt;
  show .Q.w[];
  -1 "Memory drops triggered: ",string[drop_cnt]," | Current rows in RAM: trade=",string[count trade],", quote=",string[count quote];
  if[count lat;
    show select n:count i,
      rows:sum nrows,
      elapsed_sec:((max recv_ns) - min send_ns) % 1e9,
      rows_per_sec:(sum nrows) % ((max recv_ns) - min send_ns) % 1e9,
      p50_us:(pct[lat_ns;0.5])%1000f,
      p95_us:(pct[lat_ns;0.95])%1000f,
      p99_us:(pct[lat_ns;0.99])%1000f,
      p999_us:(pct[lat_ns;0.999])%1000f,
      max_us:(max lat_ns)%1000f
    by tbl from lat;

    t0:min lat`send_ns;
    t1:max lat`recv_ns;
    dur:(t1 - t0) % 1e9;
    -1 "Overall run time: ",string[dur]," s | Total rows: ",string[sum lat`nrows]," | Avg rate: ",string[floor (sum lat`nrows) % dur]," rows/s";
    -1 "Start: ",string[`timestamp$t0]," | End: ",string[`timestamp$t1];
  ];
 }

/ Subscribe to TP on :5010
tp:hopen `::5010
tp (`.u.sub; `trade; `);
tp (`.u.sub; `quote; `);
-1 "rdb.q subscribed to TP :5010 (auto-drop threshold = 8 GB)";
