/ Minimal TP + optional tplog + pub/sub fan-out for RDB
/ Run: taskset -c 3 q tick.q -p 5010

/ --- Optional TP Log (set LOG_ENABLED:1b to enable) ---
LOG_ENABLED:1b
if[LOG_ENABLED;
  logdate:string .z.d;
  logpath:hsym `$("./tplog/sym",logdate);
  system "mkdir -p tplog";
  if[()~key logpath; logpath set ()];
  L:hopen logpath;
  -1 "TP log open: ",string logpath;
 ]

/ --- Subscriber Registry (.u.w) ---
.u.w:`trade`quote!(();())
.u.sub:{[t;s]
  if[t~`; :.u.sub[;s] each key .u.w];
  .u.w[t]:distinct .u.w[t], .z.w;
  -1 "Subscribed handle ",string[.z.w]," to ",string t;
  (t; ())
 }
.z.pc:{[h] .u.w::.u.w except\: h}

/ --- Latency & Counters ---
lat:([] tbl:`symbol$(); send_ns:`long$(); recv_ns:`long$(); lat_ns:`long$(); nrows:`long$())
cnt:`trade`quote!0 0

.u.upd:{[t;x]
  recv:`long$.z.p;
  n:count first x;

  if[LOG_ENABLED; L enlist (`upd;t;x)];

  / Fan-out async to subscribed RDBs
  {neg[x](`upd;y;z)}[;t;x] each .u.w[t];

  cnt[t]+:n;
  s:`long$first $[t=`trade; x 3; x 5];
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

-1 "tick.q listening on port ",string system"p";
