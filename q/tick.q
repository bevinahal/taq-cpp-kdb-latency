/ TP with tplog always enabled + async RDB fan-out + runtime stats[]
/ Run: taskset -c 3 q tick.q -p 5010

/ --- TP Log Setup (Always Enabled) ---
logdate:string .z.d
logpath:hsym `$("/mnt/tplog/sym",logdate)
system "mkdir -p tplog"
if[()~key logpath; logpath set ()]
L:hopen logpath
-1 "TP log open: ",string logpath;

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

  //L enlist (`upd;t;x);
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

-1 "tick.q listening on port ",string system"p";
