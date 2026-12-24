/ logger.q - Chained async logger writing tplog to /mnt/tplog
\p 5012
logdir:"/mnt/tplog"
tpPort:":unix://5010"   / or `::5010

/ Open daily log file
openLog:{[d]
    p:hsym `$(logdir,"/sym",string d);
    if[()~key p; p set ()];
    hopen p
 };

L:openLog .z.d;

/ Subscriber callback: simply append to tplog on disk
upd:{[t;x]
    L enlist (`upd;t;x);
 };

/ Connect & subscribe to primary TP
h:hopen tpPort;
h(".u.sub";`;`);
