/ Minimal TP + latency logger + standard kdb+ tplog
/ Run: taskset -c 3 q tick.q -p 5010

/ --- TP Log Setup ---
logdir:`$":./tplog"
logdate:string .z.d
logpath:hsym `$("./tplog/sym",logdate)

/ Ensure ./tplog directory exists
system "mkdir -p tplog"

/ Create empty log file if it doesn't exist yet (standard kdb+ tplog format)
if[()~key logpath; logpath set ()]

/ Open handle to tplog for appending
L:hopen logpath
-1 "TP log open: ",string logpath;

/ --- Latency & Counters ---
lat:([] tbl:`symbol$(); send_ns:`long$(); recv_ns:`long$(); lat_ns:`long$(); nrows:`long$())
cnt:`trade`quote!0 0

.u.upd:{[t;x] recv:`long$.z.p;
  n:count first x;

  / Append replayable message to tplog (OS page cache write)
  L enlist (`upd;t;x);

  cnt[t]+:n;
  s:`long$first$[t=`trade; x 3; x 5];
  `lat insert (t; s; recv; recv-s; n);
 }

stats:{[]
  pct:{[v;p] s:asc v; s floor p * -1 + count s};
  show cnt;
  if[count lat;
    show select n:count i,
      rows:sum nrows,
      p50_us:(pct[lat_ns;0.5])%1000f,
      p95_us:(pct[lat_ns;0.95])%1000f,
      p99_us:(pct[lat_ns;0.99])%1000f,
      p999_us:(pct[lat_ns;0.999])%1000f,
      max_us:(max lat_ns)%1000f
    by tbl from lat
  ];
 }

\t 0
.z.ts:{[] stats[]}


-1 "tick.q listening on port ",string system"p";
