/ Minimal RDB matched to fh_uds_tq.cpp schemas
/ Run: taskset -c 0 q rdb.q -p 5011

STORE_ROWS:0b   / Set 1b only on small slices so you don't hit 16 GB RAM cap

/ Schemas matching fh_uds_tq.cpp column order
trade:([] sym:`symbol$(); price:`float$(); size:`long$(); sendTs:`timestamp$(); seq:`long$())
quote:([] sym:`symbol$(); bid:`float$(); ask:`float$(); bSize:`long$(); aSize:`long$(); sendTs:`timestamp$(); seq:`long$())

lat:([] tbl:`symbol$(); send_ns:`long$(); recv_ns:`long$(); lat_ns:`long$(); nrows:`long$())
cnt:`trade`quote!0 0

upd:{[t;x]
  recv:`long$.z.p;
  n:count first x;
  cnt[t]+:n;
  s:`long$first $[t=`trade; x 3; x 5];
  `lat insert (t; s; recv; recv-s; n);
  if[STORE_ROWS; t insert x];
 }

stats:{[]
  pct:{[v;p] s:asc v; s floor p * -1 + count s};
  show cnt;
  show .Q.w[];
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

/ Subscribe to TP on :5010 (Unix Domain Socket via empty host)
tp:hopen `::5010
tp (`.u.sub; `trade; `);
tp (`.u.sub; `quote; `);
-1 "rdb.q subscribed to TP :5010 (STORE_ROWS=",string[STORE_ROWS],")";
