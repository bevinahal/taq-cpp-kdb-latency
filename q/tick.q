/ Pure pub/sub TP (no tplog — handled by logger.q) + .z.W tracking + runtime stats[]
/ Run: taskset -c 3 q q/tick.q -p 5010

/ --- Subscriber Registry (.u.w) ---
.u.w:`trade`quote!(();())
.u.sub:{[t;s]
  if[t~`; :.u.sub[;s] each key .u.w];
  .u.w[t]:distinct .u.w[t], .z.w;
  -1 "Subscribed handle ",string[.z.w]," to ",string t;
  (t; ())
 }
.z.pc:{[h] .u.w::.u.w except\: h}

/ --- Latency, Counters & .z.W Queue Stats ---
lat:([] tbl:`symbol$(); send_ns:`long$(); recv_ns:`long$(); lat_ns:`long$(); nrows:`long$())
cnt:`trade`quote!0 0

CHECK_W_EVERY:1000
upd_cnt:0
zw_max_bytes:0j
zw_max_msgs:0j
zw_nonzero_hits:0j

zw_log:([] ts:`timestamp$(); handle:`int$(); q_msgs:`long$(); q_bytes:`long$())

check_zw:{[]
  w:.z.W;
  if[count w;
    h:`int$key w;
    s:value w;
    nm:`long$count each s;
    nb:`long$sum each s;
    idx:where nm > 0;
    if[count idx;
      zw_nonzero_hits::zw_nonzero_hits + count idx;
      zw_max_bytes::max (zw_max_bytes; max nb idx);
      zw_max_msgs::max (zw_max_msgs; max nm idx);
      `zw_log insert flip `ts`handle`q_msgs`q_bytes!((count idx)#.z.p; h idx; nm idx; nb idx);
    ];
  ];
 }

.u.upd:{[t;x]
  if[not t in key .u.w; -2 string[.z.p]," noupdate: ",string t; :()];
  recv:`long$.z.p;
  n:count first x;

  / Fan-out only (logger.q subscribes and writes tplog)
  {neg[x](`upd;y;z)}[;t;x] each .u.w[t];

  //cnt[t]+:n;
  @[`cnt;t;+;n];
  s:`long$first $[t=`trade; x 3; x 5];
  `lat insert (t; s; recv; recv-s; n);

  //upd_cnt+:1;
  .[`upd_cnt;();+;1];
  if[0 = upd_cnt mod CHECK_W_EVERY; check_zw[]];
 }

zw_stats:{[]
  -1 "--- .z.W Outbound Queue Summary (sampled every ",string[CHECK_W_EVERY]," batches) ---";
  -1 "Non-zero samples: ",string[zw_nonzero_hits]," | Peak msgs: ",string[zw_max_msgs]," | Peak bytes: ",string[zw_max_bytes];
  if[count zw_log;
    show select samples:count i, max_msgs:max q_msgs, avg_msgs:avg q_msgs, max_bytes:max q_bytes, avg_bytes:avg q_bytes by handle from zw_log;
  ];
  -1 "Current live .z.W:";
  show .z.W;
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
  zw_stats[];
 }

-1 "tick.q listening on port ",string[system"p"]," (pub/sub only; tplog offloaded to logger.q)";
