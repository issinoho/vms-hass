# Platform notes

Surprises found on the nodes, broker or HA, each with how it was observed.
For the samplers' system-service pitfalls, see vms-beszel's docs/NOTES.md (D4).

## 1. The broker (Phase 0, 2026-10-24)

- Mosquitto app (core_mosquitto) 7.1.2 on the user's HA OS (2026.10.3), watchdog on,
  starts with HA. Listens on 1883 (plain), 1884 (WebSocket), 8883 and 8884 (TLS, using
  the HA `ssl` folder's fullchain.pem/privkey.pem; not yet tested).
- HA's MQTT integration was added with the "addon" option, so HA logs in to the broker
  with its own generated account. Discovery is on, prefix `homeassistant`; HA's birth
  message is `online` (not retained) on `homeassistant/status`, its will `offline`.
- The agents log in as a broker-local user (the app's `logins` option), not an HA user.
  Name in `tools/ha.conf`, password in `out/ha/mqtt.pwd` (both git-ignored).
- Checked from the Linux workstation with a hand-built MQTT 3.1.1 CONNECT: CONNACK 0
  with the right password, CONNACK 5 (not authorised) with a wrong one.

## 2. The nodes (Phase 0 probes, 2026-10-24)

| | x86 | IA64 |
| --- | --- | --- |
| OpenVMS | E9.2-4 (QEMU) | V8.4-2L3 (rx2660) |
| TCP/IP | VSI TCP/IP Services V6.0-31 | V6.0-31 |
| SSL3 | V3.0-21 (and SSL31 V3.1-4) | V3.0-22 (and SSL31 V3.1-4) |
| VSI C | V7.7-003 | V7.4-001 |

`SYS$SHARE:SSL3$LIBSSL_SHR32.EXE` is present on both.

- **`/STANDARD=C99` needs `/PREFIX_LIBRARY_ENTRIES=ALL_ENTRIES`.** Without it, the first
  x86 link left `SOCKET`, `CONNECT`, `SEND`, `RECV`, `CLOSE`, `SLEEP`, `HTONS`,
  `INET_ADDR` and `GETHOSTBYNAME` undefined (`%ILINK-W-NUDFSYMS`), and the image failed
  with `%SYSTEM-F-CALLUNDEFSYM`. In strict C99 mode only ISO C names are mapped to
  `DECC$`. vms-beszel's build_vms.com uses the same qualifier for the same reason.
- **`$SEVERITY` is reset by `WRITE`:** `$ if $severity .ne. 1 then write ...` followed
  by `$ if $severity .ne. 1 then exit` never exits. Save it in a symbol first.
- `probes/mqtt_probe.c` (plain BSD sockets, `$GETSYI`) built unchanged on both
  architectures and on Linux. Each node connected to the broker on 1883, logged in as
  the agent user, and its test device appeared in HA with both sensors. x86 uptime as
  sent: 104,025 s; `SHOW SYSTEM` about 50 s later: 1 04:54:37 (104,077 s).
- Empty retained messages on the config and availability topics removed each device
  and its entities from HA's registry (checked with the device list and an entity search).
- Not yet exercised: the last will (the probe always disconnects cleanly) and TLS on
  8883. Both belong in the Phase 1 tests.

## 3. HA and the Phase 1 agent (2026-10-24)

- **HA refuses `expire_after` at the top level of a device-discovery message.** It
  logged `Invalid MQTT device discovery payload for vmshass_test_stub, not a valid
  option at 'expire_after'` and created no entities. The broker had accepted the
  message, so only a live HA could catch this. Moved into each component; a unit test
  now checks for it.
- With it fixed, HA created the device with 29 entities: 23 enabled and the 6 meant
  to be disabled by default. Units, device classes, the serial number (system ID) and
  `hw_version` (architecture) were as sent.
- **`kill -9` makes the device unavailable at once**, not after 1.5 × keepalive: the
  kernel closes the socket, so the broker sees the drop and publishes the will at
  the same instant (22:05:37.6 for both). The keepalive limit is for silent failures,
  such as a node that stops dead; the local tests cover that path.
- On reconnect, the disk sensors (retained state) returned at once and the CPU 5 s
  later, after the second sample (`HA_FIRST_INTERVAL_MS`).
- **Removing a device with disabled entities logs a warning** per disabled entity:
  `No device components to cleanup for vmshass_test_stub, node_id 'None'` (count 6).
  HA never loaded them, so there was nothing to unload. The device and all 29
  entities were removed. Harmless; noted so it isn't mistaken for a fault.

## 4. Local test tools (2026-10-24)

- No Docker on the workstation and no Mosquitto installed. `tools/mosquitto.sh`
  unpacks Ubuntu's mosquitto 2.0.22 packages (plus libdlt3 and libwebsockets19t64)
  into `build/mosq/root`, so the integration tests need no root and change nothing
  system-wide.
- Mosquitto 2 logs `Client <id> disconnected.` for a DISCONNECT, and something else
  for a timeout or a dropped socket; the integration test uses that line to tell an
  orderly stop from a crash.

## 5. Phase 2 on the nodes (2026-10-24)

- Both nodes build with no warnings and pass all 255 unit checks on VMS. A constant
  `0.0 / 0.0` is refused by VSI C (`%CC-W-FLOATOVERFL`); the test divides at run time.
- `--print` agrees with DCL on both nodes:
  - memory agrees with SHOW MEMORY (used = "In Use", neither free nor modified)
  - users agree with SHOW USERS
  - free space agrees with SHOW DEVICE's free blocks × 512
  - CPU modes agree with MONITOR MODES over the same 11 s on x86 (about 62% busy, mostly kernel)
- **Unprivileged process scans see only your own processes** (4 of 39 on x86), so
  interactive users come from `SHOW USERS` through popen, at most once a minute.
  SHOW is installed with privileges.
- x86 has a system-mounted `LDM2585:` (label `MD…`), the boot memory disk, which is
  88.8% full. SHOW DEVICE D doesn't list it, because its name starts with L.
- On IA64, SHOW SYSTEM's uptime is 39 s shorter than `F$GETSYI("BOOTTIME")` implies.
  The agent uses BOOTTIME.
- NICs with zero counters since boot (IA64's EWA0, EIA0, EIB0) are left out until they
  carry traffic. The published key list is saved in DATA_DIR, so sensors gone between
  runs are removed. This removed the six orphaned NIC sensors from the first run.
- Run with only NETMBX and TMPMBX: about 0.5 s of CPU per 2 minutes on x86, 0.1 s on IA64.
- A deleted batch job made HA mark the node unavailable in 2 s (x86) and 10 s (IA64).

## 6. The dashboard (2026-10-25)

- `tools/dashboard.py` generates the "OpenVMS" dashboard (`openvms-servers`) from
  each node's entity stem, disks and NICs. It has an overview of every node, then one
  view per node with every sensor. It was created on the user's HA with the user's OK.
- Per the user's request for all details, the six default-disabled sensors per node
  were enabled in HA's entity registry. That is reversible in the UI, and the agent's
  defaults are unchanged.
- The summary card is a markdown template reading the device registry (`device_attr`:
  model, sw_version, hw_version, serial_number) and the sensors. It was checked with
  HA's template engine before use.
- When a node's disks or NICs change, rerun the generator: the dashboard does not
  follow sensors by itself.
- Phase 3 queue list, chosen by the user on 2026-10-25 (every queue on both nodes):

      tools/dashboard.py \
        x86vms:dka0,dka200,dka300,ldm2585:eia0:sys_batch,x86vms_batch,lpd_ts7500i,tcpip_lpd_in,tcpip_lpd_in_x86vms_1,tcpip_smtp,tcpip_smtp_x86vms_1 \
        myi64:dka800:ewb0:sys_batch,sys_print,canon,tcpip_lpd_in,tcpip_lpd_in_myi64_1,tcpip_smtp,tcpip_smtp_myi64_1

- **VAXVMS added (2026-11-10, asked for by the user):** its overview section, its
  lines in the "All nodes" graphs and its own view were inserted with one
  python_transform, leaving the other nodes' cards as they were. Its six
  default-disabled sensors were enabled, as on the others. The generator's
  four-node command, for the next full rerun:

      tools/dashboard.py \
        x86vms:dka0,dka200,dka300,ldm2585:eia0:sys_batch,x86vms_batch,lpd_ts7500i,tcpip_lpd_in,tcpip_lpd_in_x86vms_1,tcpip_smtp,tcpip_smtp_x86vms_1 \
        myi64:dka800:ewb0:sys_batch,sys_print,canon,tcpip_lpd_in,tcpip_lpd_in_myi64_1,tcpip_smtp,tcpip_smtp_myi64_1 \
        axpbox:dka0,dka400,dka500:ewa0:sys_batch,tcpip_smtp,tcpip_smtp_axpbox_1 \
        vaxvms:dua1:xqa0:sys_batch

## 7. What Phase 3 has to work with (2026-10-25, probes/p3_survey*.com)

- Both nodes are single-member clusters (SHOW CLUSTER lists only themselves).
- No shadow sets. `F$GETSYI("SHADOWING")` is 0 on both, so shadowing is not loaded and
  turning it on needs SYSGEN and a reboot. IA64 has a VOLSHAD licence (to
  30-APR-2027); x86 lists none. SHDRIVER.EXE is not in SYS$LOADABLE_IMAGES on either.
- Every mounted disk has error count 0. There is no way to make one count an error
  on demand. LDDRIVER is present on both (x86 has LDM0 and its boot disk LDM2585).
- Queues: SYS$BATCH and X86VMS_BATCH on x86; on IA64 SYS$BATCH, the CANON printer,
  TCPIP$LPD_IN and TCPIP$SMTP. All available or idle.
- `SHOW DEVICE /ERRORS` is not a qualifier (`%DCL-W-IVQUAL`); the count is in /FULL.
- The error log is SYS$SYSROOT:[SYSERR]ERRLOG.SYS (512 blocks on IA64).

## 8. Item codes for Phase 3 (2026-10-25, probes/hdr_extract.com, hdr_ucb.com)

- DVIDEF, QUIDEF and SYIDEF from SYS$STARLET_C.TLB are identical on x86 and IA64
  for every item used: DVI$_ERRCNT, DVI$_STS, the DVI$_SHDW_* items, QUI$_* and
  QUI$M_QUEUE_*, and SYI$_CLUSTER_*.
- DVI$_STS returns UCB$L_STS. Its bits are in UCBDEF, in SYS$LIB_C.TLB, not in the
  STARLET headers: UCB$M_ONLINE 0x10, UCB$M_MNTVERIP 0x4000. The agent defines the
  two it needs.
- `LIBRARY/EXTRACT` output from SYS$LIB_C.TLB holds NUL bytes, so `grep` calls it
  binary and prints nothing. Use `grep -a`.
- $GETQUI's IOSB status is a longword (JBC$_ codes), unlike $GETDVI's word.

## 9. Phase 3 on the nodes (2026-10-25)

- Both nodes build clean and pass the 314 unit checks.
- `--print` with only NETMBX and TMPMBX lists every queue on the node, with
  states that agree with SHOW QUEUE: 7 on x86, 7 on IA64. $GETQUI needs no
  privilege to display queues.
- A batch queue running a job below its job limit is neither busy nor idle in
  QUI$_QUEUE_STATUS, so it reports "available", as SHOW QUEUE does. Generic queues
  report idle.
- `probes/queue_test.com` (in batch) created HASS_TEST, stopped it with a job
  submitted, started it, paused it and deleted it. At each step the agent agreed
  with SHOW QUEUE: idle/OFF, stopped/1 pending/ON, idle/OFF, paused/ON, then gone.
  Same on both nodes; the queue and its files were removed.
- Neither node is a cluster member (`CLUSTER_MEMBER` FALSE, `VAXCLUSTER` 0), so there
  are no cluster sensors. Every disk reports 0 errors, online, not in mount
  verification.

## 10. A day of history (2026-10-24 22:33 to 2026-10-25 22:33 UTC)

Observed with HA's recorder (hourly statistics and state history) and the agents'
batch logs (AGENT_RUN.LOG on each node).

- **History is complete:** 23 hourly statistics rows for CPU and memory on each
  node, no hour missing.
- **Every outage came from the broker's side**, on both nodes at once, and the
  agents recovered on their own:
  - broker restarts (00:11, 00:16, 18:07, 18:10, 18:13, 19:14 UTC): "the broker
    closed the connection", reconnected within 2 s. HA showed the nodes unavailable
    for about 40 s each time, from before the agents saw the close: HA loses the
    broker first while it shuts down.
  - HA restarts (23:24 and 10:06 UTC): the agents saw `homeassistant/status`
    online and published discovery again; HA was blank for 2-3 s.
  - 18:15 to 19:12 UTC the broker host did not answer: every connect timed out,
    retried every 60-72 s until the broker answered (19:12 IA64, 19:16 x86).
- **The DST change moved x86's boot time by an hour.** At 01:00 UTC x86 went from
  BST to GMT (`SYS$TIMEZONE_DIFFERENTIAL` 0). The agent computes the boot time as
  `time(NULL)` minus (local now - SYI$_BOOTTIME), so the local clock going back
  an hour moved `booted` from 15:48:29Z (right) to 16:48:29Z (wrong). SHOW SYSTEM's
  uptime (2 06:45:30 at 22:34 GMT) is still right.
- **The same arithmetic makes `booted` jitter by a second** (…:29 / …:30), a few
  state changes a day for a value that never changes.
- **Fixed:** the agent now converts SYI$_BOOTTIME with `mktime()` (`tm_isdst` -1),
  which applies the rule for the boot date. `probes/boot_probe.c` showed it right on
  both nodes (x86 15:48:29Z where the old sum gave 16:48:29Z; IA64 22:18:20Z), and
  for dates either side of the change. `--print` from the new build agrees.
- **IA64 changed its clock 21 hours late:** at 22:34 UTC it still showed 23:34
  with `SYS$TIMEZONE_DIFFERENTIAL` 3600 (BST); by 22:56 UTC it showed GMT, offset 0
  (not done by us). The fixed agent was running by then, and `booted` stayed at
  22:18:20Z through the change. The C RTL's
  `time()` and `localtime()` still give the right UTC and GMT, because they follow
  `SYS$TIMEZONE_RULE`. Both nodes' rule is `GMT0BST^1,M3.5.0/01,M10.4.0/02`: the
  4th Sunday of October, not the last (it happened to be the same day in 2026).
- The agents' log timestamps are local time without a zone, so they jumped back an
  hour at 01:00 UTC on x86 and followed the C RTL rule on IA64.

## 11. Phase 3 live in HA (2026-10-25)

- Both agents restarted on the Phase 3 build at 22:45 (x86) and 22:47 UTC
  (IA64). HA has every sensor `tools/dashboard.py` names: 123 entities, none
  missing and none extra. Every disk and queue problem sensor is off.
- `probes/queue_live.com` (in batch, needs OPER) created a queue HASS_TEST, held it
  idle, stopped with a job pending, started, then deleted it, 90 s per state. In HA's
  history, on both nodes: the problem sensor went off, on, off, the state went
  idle, stopped, idle, and pending 0, 1, 0, each about 8 s after the change on the
  node. Deleting the queue removed its four entities from HA (none left in a
  search afterwards), and the procedure removed its job file and log.
- The "OpenVMS" dashboard was replaced, with the user's OK, by the generator's
  output for the Phase 3 queue list (NOTES.md 6). HA's write verified itself, and a
  search of the stored config finds the 2 Problems cards, a problem tile for each
  of the 5 disks and the 14 queue problem tiles.

## 12. Phase 4 install tests (2026-10-25/26, probes/install_test.com, in batch)

- **UIC group 376 is DECnet's** on both nodes (MIRRO$SERVER, MAIL$SERVER and others
  in `[376,*]`). The family's services use 360 (MariaDB), 361 (lighttpd), 362
  (steward) and 377 (beszel); HASS is `[363,1]`. `HASS$CONFIGURE` now refuses a new
  account's group if any account is in it.
- **AUTHORIZE `SHOW/BRIEF [g,*]` with no match** writes nothing to a redirected
  SYS$OUTPUT (the message isn't there either), so "no such user" can't be detected by
  its text: the procedure looks for the UIC `[g,` instead. `F$FAO("!OL")` pads to 11
  digits, so the group is taken from the UIC as typed.
- **The agent deleted the stop file** on its way out, so `HASS$RUN` found no stop
  request and started it again 15 s later (x86, 23:56:31). vms-beszel's agent leaves
  it, and so does this one now; `HASS$CONTROL START` deletes it before starting.
- **The account check came after the node ID.** Started as IAIN (the first configure
  had failed, so `HASS$USER` was unset), the agent couldn't read `[DATA]`, took the
  node ID as missing and tried to write a new one. The check now runs first, and a
  node ID file that exists but can't be read is an error, never replaced.
- **Exit status:** `return 1` from `main` is success on OpenVMS (`%X00000001`); errors
  now return `EXIT_FAILURE`.
- **`HASS$RUN` waited out its whole backoff** (up to 5 minutes) before seeing a stop
  request; it now checks every 5 s.
- Results, both nodes: install, configure (new account, then again on the existing
  one), carry over AGENT.CONF, MQTT.PWD, NODE_ID and PUBLISHED from the hand-run
  tree, START (as HASS via `HASS_LAUNCH`, NETMBX and TMPMBX only); STOP (clean:
  "stop requested", offline), then with `HASS$ROOT` and `HASS$USER` deassigned
  `@SYS$STARTUP:HASS$STARTUP` as a boot would (both defined again, agent started as
  HASS); `PRODUCT REMOVE` (agent stopped, both names deassigned, CONF/DATA/LOG kept),
  reinstall, configure, start. The node IDs stayed `x86vms_1025` and `myi64_1026`,
  and HA has no new device or `_2` entity.
- `tools/kit.sh` on IA64 twice came back with an empty log over ssh (as vms-beszel
  saw); a rerun worked each time.

## 13. The boot lines (2026-10-26, probes/boot_lines.com, asked for by the user)

- Both nodes' `SYSTARTUP_VMS.COM` run their products from a numbered list
  (`st_<n> = "label|procedure"`), which stops at the first missing number. The agent
  is the last service: `st_56` on x86, `st_47` on IA64. `SYSHUTDWN.COM` has
  `$ @SYS$STARTUP:HASS$SHUTDOWN.COM` at the end. Each is a new version, so the one
  before is the backup.
- IA64's `SYSHUTDWN.COM` called `BESZEL$SHTDOWN.COM`, so beszel's agent was never
  stopped cleanly at shutdown. Fixed at the user's request.
- **`SYS$MANAGER` is a search list** (SYS$SPECIFIC, then SYS$COMMON).
  `SYSTARTUP_VMS.COM` is in SYS$SPECIFIC and `SYSHUTDWN.COM` in SYS$COMMON on both.
  `OPEN/WRITE SYS$MANAGER:x` creates the new file in SYS$SPECIFIC, so the first x86
  run left `SYS$SPECIFIC:[SYSMGR]SYSHUTDWN.COM;1` (the old lines plus HASS) in front
  of `SYS$COMMON:[SYSMGR]SYSHUTDWN.COM;5`. It works, as it is found first, but
  shadows the real one. The procedure now writes where `F$SEARCH` finds the file.
  With the user's OK it was deleted, and the HASS line added as
  `SYS$COMMON:[SYSMGR]SYSHUTDWN.COM;6` (`;5` is the backup); nothing is left in
  SYS$SPECIFIC.

## 14. OpenVMS Alpha (2026-11-09, AXPBOX, V8.4-2L2, VSI C 7.4-002)

- The agent builds with no warnings and passes all 314 native checks on Alpha.
- **Memory read 100% used, 0 free** in HA on the first run. `SHOW MEMORY` showed
  501,420 of 524,288 pages free. `$GETRMI` `RMI$_FRLIST` (and `RMI$_MODLIST`)
  with an 8-byte buffer, as on IA64 and x86-64, returned 0 on Alpha (beszel's
  NOTES already say `$GETRMI` wants exact item sizes). `rmi_u()` now retries an
  8-byte item as 4 bytes when it fails or reads 0; a list that really is empty
  reads 0 either way. With it, `--print` gives mem_used 4.3, mem_free 3915 MiB
  (0.1.1).
- The node ID is `axpbox_1028`, from the node name and SCSSYSTEMID (changed from
  1025 to 1028 the evening before, so no older ID was ever published).

## 15. OpenVMS VAX: what the compiler and system have (2026-11-10, probes/vax_cc.com)

VAXVMS: VAXserver 3900 (SIMH), OpenVMS V7.3, Compaq C V6.4-005, Compaq TCP/IP
Services V5.1, 64 MB. There is no SSH, so it is driven over Telnet and FTP with
vms-site-config's `tools/vax.py` (as vms-zlib and vms-bzip2 were), not vms.sh.
`probes/vax_cc.c` was compiled once per feature:

- **No 64-bit integers at all:** `long long` and `__int64` give `%CC-E-NOLONGLONG`
  ("64-bit integral types are not supported on this platform"), and there is no
  `<stdint.h>` (`%CC-F-NOINCLFILEF`) nor `<inttypes.h>`. `long` and pointers are 4 bytes.
- **`/STANDARD=C99` is refused** with `%CC-W-C99NAONVAX`; the compiler falls back to
  "relaxed_ansi89", which still takes `//` comments, mixed declarations, `inline`,
  designated initialisers (an informational), compound literals, `__VA_ARGS__`,
  flexible array members, `restrict`, `__func__` and `<stdbool.h>`.
- **No `snprintf` or `vsnprintf`** (implicit declaration, then undefined at link),
  and no `isnan`.
- **Floating point is VAX D_float** by default: no IEEE, `DBL_MAX` 1.7e38, a 56-bit
  fraction, so a `double` holds every integer up to 2^56 exactly (`9007199254740993.0`
  printed back unchanged). `/FLOAT=G_FLOAT` is accepted.
- **BSD sockets work:** `<sys/socket.h>`, `<netinet/in.h>`, `<arpa/inet.h>`,
  `select()` and `getaddrinfo` all compile and link with `/PREFIX=ALL`.
- **`$GETRMI` and `<rmidef.h>` exist** (RMI$_MODES, RMI$_FRLIST, RMI$_MODLIST compile).
- **No SSL:** no SSL3 (or any OpenSSL) kit, so only plain MQTT is possible (D10).
- Accounts: SYSTEM and IAIN are fully privileged and nothing else can log in, so the
  agent's account check (D9) refuses every existing account; `--print` skips it.
- The only LAN device is XQA0 (DELQA, CSMA/CD).

## 16. The agent on OpenVMS VAX (2026-11-10, D11)

- **What V7.3 VAX lacks, from its own headers** (`probes/vax_hdr.com`): no
  `SYS$LIB_C.TLB`; no DVI$_SHDW_MBR_COUNT, DVI$_SHDW_DEVICE_COUNT,
  DVI$_SHDW_MBR_COPY_DONE or DVI$_SHDW_MBR_MERGE_DONE (the other shadow items and
  every SYI$, RMI$, QUI$ and JPI$ item the agent uses are there); no prototype for
  `sys$getrmi` (an implicit declaration, `%CC-I-IMPLICITFUNC`); no `socklen_t`.
- **NMA counter codes:** `$NMADEF` in the node's `SYS$LIBRARY:LIB.MLB`
  (`probes/vax_nma.com`) gives NMA$C_CTLIN_BRC 1000, NMA$C_CTLIN_BSN 1001,
  NMA$M_CNT_TYP 4095, NMA$M_CNT_MAP 4096, NMA$M_CNT_WID 24576. That module has no
  confidentiality or copyright line (searched), unlike SYS$LIB_C.TLB (beszel NOTES 18).
  `LANCP SHOW DEVICE XQA0/COUNTERS` has the same "Bytes received"/"Bytes sent" lines
  the 64-bit fallback reads.
- **`_SOCKADDR_LEN` breaks the link on VAX:** it maps getaddrinfo, freeaddrinfo,
  gai_strerror and getnameinfo to `__BSD44_*` names the VAX C library doesn't have
  (`%LINK-W-NUDFSYMS`). Without it they link; the agent never reads `sa_len`.
- **The VAX C library differs in `%f`:** `%.0f` of 2.5 gives 3 (round half away from
  zero), and there is no negative zero (`%.1f` of -0.04 gives 0.0). And `0.0/0.0`
  at run time is `%SYSTEM-F-FLTDIV_F`, not a NaN: VAX floats have no NaN or infinity.
  The unit tests avoid ties and skip the NaN case on VAX.
- **Build and tests:** `build_vms.com` builds with no warnings on Compaq C 6.4, and
  all 327 unit checks pass on the VAX.
- **`--print` agrees with DCL** (with only NETMBX and TMPMBX): memory 64 MiB, 25.9%
  used (SHOW MEMORY: 33,868 of 131,072 pages in use); DUA1 1.06 GiB free (2,233,296
  blocks); page and swap files unused; 2 users; SYS$BATCH idle. With a DCL loop
  running, CPU supervisor 93.4-93.8%, executive 5.8-6.4%, interrupt 0.1-0.2%;
  MONITOR MODES over the same 14 s averaged 93.21, 6.07 and 0.21
  (`probes/vax_cpu.com`). The node ID is `vaxvms_1027`; 30 sensors.
- **`MONITOR ... /RECORD=NL:` fails on V7.3** (`-PLI-F-ENDFILE`); use
  `/SUMMARY=file` without /RECORD.
- **`HASS_LAUNCH` cannot start a process as another account on V7.3 VAX.** The
  persona is created and assumed, but the LOGINOUT process `$CREPRC` makes logs in
  as the caller (SYSTEM); the agent saw group 1 and refused, as D9 intends.
  `PRC$M_INHERIT_PERSONA` is in VAX's PRCDEF, but `$CREPRC` refuses it
  (`%SYSTEM-F-IVSTSFLG`).
- The discovery message is longer than one record in a VMS log file: `--print`
  output splits it at 8,190 characters (only the log; MQTT gets it whole).
- **`getaddrinfo()` is a stub on TCP/IP Services V5.1 for VAX:** it returns 11 for
  every name and every hint combination, numeric addresses and localhost included,
  and `gai_strerror(11)` is NULL (`probes/vax_gai.c`); the agent logged "lookup of
  ... failed: (null)". `gethostbyname()` works, so the VAX build resolves with it
  (and `inet_addr`), IPv4 only. `netdb.h` defines getaddrinfo and friends as
  macros there, so they are `#undef`ed first.
- **The agent runs as a batch job of HASS on VAX** (D11, chosen by the user): HASS
  has the BATCH login class there, and `HASS$CONTROL START` submits `HASS$RUN` to
  SYS$BATCH with `/USER=HASS`; `HASS$RUN` names its process HASS_AGENT. HASS$RUN's
  log showed "as HASS with TMPMBX,NETMBX". The job counts as SYS$BATCH's executing
  job (its queue sensors show 1 executing, state available).
- **Live in HA (2026-11-10 20:23 UTC):** device VAXVMS (`vaxvms_1027`), 24 enabled
  entities plus the 6 disabled by default, figures as `--print` gave. `HASS$CONTROL
  STOP` made HA show the sensors unavailable at once (20:25:04); START brought them
  back within 30 s, the boot time unchanged.

## 17. The VAX kit and boot (2026-11-10, asked for by the user)

- **Kit:** `tools/kit.sh vax` builds `ISSINOHO-VMS-HASS-V0001-2-1.PCSI` (0.1.2), base
  system `VMS` as vms-zlib's VAX kit, with no SSL3 dependency (D11). PCSI on V7.3
  VAX has no `/OPTIONS`: PACKAGE asks nothing, and INSTALL's questions are answered
  from the procedure (`probes/vax_install.com`, as vms-zlib's installcheck).
  `SET PROCESS/PARSE_STYLE=EXTENDED` is `%DCL-W-IVKEYW` there (no ODS-5); kit
  procedures skip it on VAX.
- **Install:** to `SYS$COMMON:[HASS]` (`HASS$ROOT` = `VAXVMS$DUA1:[SYS0.SYSCOMMON.HASS.]`).
  The hand-run tree's AGENT.CONF, MQTT.PWD, NODE_ID and PUBLISHED were carried over,
  then the hand-run tree was deleted (the password copy erased). HA kept the same
  device and its 30 entities, none new.
- **`HASS$CONFIGURE` on the existing account** keeps BATCH on VAX, and now also
  sets the account's login directory to the installed `[DATA]`: it had been left
  at the hand-run tree. It cannot make a new account on VAX (no OpenSSL for the
  password: it says so and stops). `SET FILE/OWNER` on the running batch job's
  open log gives `%SET-E-READERR`, harmlessly.
- **Boot files** (`probes/boot_lines.com 4`): `st_4` in
  `SYS$COMMON:[SYSMGR]SYSTARTUP_VMS.COM;6`, `HASS$SHUTDOWN` at the end of
  `SYSHUTDWN.COM;2` (no EXIT before it); the previous versions are the backups,
  and nothing is in SYS$SPECIFIC. Mirrored in vms-site-config.
- At boot `st_4` runs before `ENABLE AUTOSTART /QUEUES`, so the job is submitted
  to a stopped SYS$BATCH; `HASS$CONTROL` reports that as submitted, not failed.
- **Boot path, emulated:** with the agent stopped and HASS$ROOT and HASS$USER
  deassigned, `@SYS$STARTUP:HASS$STARTUP` defined both and started the agent as
  HASS. Not yet tried: a real reboot (the pending-job path).

## 18. The 0.1.2 release kits (2026-11-10)

- `tools/kit.sh` built all four 0.1.2 kits after 327 native checks on each node.
- `probes/upgrade_test.com` (batch) installed them over the running agent on x86,
  IA64 (both still on 0.1.0) and Alpha (0.1.1): PCSI upgraded in place, the agent
  restarted as HASS and reports 0.1.2, and the node IDs stayed `x86vms_1025`,
  `myi64_1026`, `axpbox_1028`.
- On the VAX, `probes/vax_reinstall.com`: PRODUCT REMOVE stopped the agent (one job
  left, none running), deassigned HASS$ROOT and HASS$USER, and kept CONF (with the
  password), DATA (node ID) and LOG; the reinstall and `HASS$STARTUP` brought it
  back as HASS, 0.1.2, `vaxvms_1027`.
- HA had fresh values from all four nodes afterwards, boot times unchanged.

## 19. A real reboot of the VAX (2026-11-10 21:48 UTC, done by the user)

- **Boot: seen working.** The VAX came up at 21:48:54 (uptime 0 00:02:39 at
  21:51:23). `st_4` defined HASS$ROOT and HASS$USER and submitted the agent's job
  to SYS$BATCH before `ENABLE AUTOSTART /QUEUES`; it ran as HASS when the queue
  started (log 21:49:08: connected, discovery of 30 sensors). HA had the new boot
  time from 21:48:52 (its clock) and fresh values from 21:48:56.
- **Shutdown: not exercised.** The reboot was a restart of the simulator, not
  SHUTDOWN.COM: `OPERATOR.LOG;14` has no shutdown messages, and the old agent's log
  ends with `%JBC-F-QUERESET, job aborted during execution because queue was reset`
  (written when the queue manager came back) and no "stop requested". HA marked the
  node unavailable at 21:47:54, a second after its last reading: the broker's last
  will, as the simulator's sockets closed (as NOTES 3 saw with kill -9).
- The job left no duplicate: one HASS_AGENT entry, executing.

## 20. An outside field test of 0.1.2 (17-24 Nov 2026), and what it changed (D12)

A tester ran the released 0.1.2 x86-64 kit on three nodes (E9.2-4 and V9.2-3,
under VMware ESXi and directly on KVM) for a week, as its own account with NETMBX
and TMPMBX, on plain MQTT and then TLS: no memory growth, one TLS session held all
day, a clean stop through SHUTDOWN.COM and start from SYSTARTUP, and refused
certificates (unknown CA, wrong address, expired, not yet valid) with nothing sent.
What needed a change, with their evidence:

- **SSL3:** one node had SSL3 V3.0-18; the agent asks `SSL3$LIBSSL_SHR32
  (LESS/EQUAL, 3., 21.)`, so it would have failed with `-SYSTEM-F-SHRIDMISMAT`, and
  nothing said which SSL3 the kit needs. Fixed (D12).
- **Queues withdrawn at shutdown:** twice, about 10 s before the stop,
  `WARN $GETQUI: status %X0004807A` (= `%JBC-E-JOBQUEDIS, system job queue manager
  is not running`), then `published discovery: 30 sensors, some removed`, then
  `stop requested`. SHUTDOWN.COM stops the queues (`$stop/queues/on_node`, its line
  634 on V9.2-3) before it runs SYSHUTDWN.COM (line 710). Seen on one node, not on
  the two others the same day: it needs a sample to fall in those seconds. Fixed
  (D12); `make test` has the case, and fails without the fix (confirmed). The
  message text was checked on x86 (2026-11-24) with the same `$GETMSG` call in a
  scratch program: `%JBC-E-JOBQUEDIS, system job queue manager is not running`.
  The queue manager was not stopped here to see the agent's own line.
- **HASS$CONFIGURE** printed `%SEARCH-I-NULLFILE` and `%SEARCH-I-NOMATCHES` when
  the group was free (an empty AUTHORIZE listing). Silenced; on x86 the check gives
  `$SEVERITY` 3 for an empty file and 1 for a match, as before.
- **Processes one fewer than SHOW SYSTEM:** 23 against 24, 24 against 25 on the
  tester's two ESXi nodes, `--print` lying between two F$PID counts. On the Alpha
  (2026-11-24), vmsotel's `probe_rmi` read `RMI$_PROCS 31` then `32` with an F$PID
  count of 31 beside it, which lists SWAPPER: not one fewer there. Documented.
- **Booted** is `SYI$_BOOTTIME`: 2 h early at each of three cold boots on a node
  whose clock came up 2 h slow until NTP stepped it, and 31.5 h early after a
  `SET TIME` forward; right after a boot with the clock right. Documented.

## 21. The 0.1.3 release kits (2026-11-24)

- `tools/kit.sh` built the x86, Alpha and VAX kits after 336 native checks on each
  node; the descriptions say `software VSI X86VMS SSL3 version minimum V3.0-22 ;`
  and the same for AXPVMS (VAX has none). IA64 was unreachable all day, so its
  0.1.3 kit is not built.
- `probes/upgrade_test.com` (batch) on x86 and Alpha, over 0.1.2:
  `%PCSI-I-FORCEDUPG, product ISSINOHO X86VMS HASS V0.1-2 implicitly removed`
  (AXPVMS the same), `HASS$CONTROL RESTART`, `HASS_AGENT is running … user HASS`,
  `hass_agent 0.1.3`, node IDs unchanged. On VAX, `probes/vax_reinstall.com`:
  removal deassigned HASS$ROOT and HASS$USER and stopped the agent; the install and
  `HASS$STARTUP` brought it back as HASS, `hass_agent 0.1.3`, the same node ID.
- HA: still four MQTT devices, no new ones; each node's Processes sensor updated
  within a minute of its restart (x86 23:46:50, Alpha 23:48:16, VAX 23:49:23 UTC).
- The agent log read as empty straight after the restart, as the tester saw: the
  C run-time buffers it. Not changed.

## 22. A second outside test round of 0.1.3 (26-29 Nov 2026), and what it changed (D13)

The same outside tester ran 0.1.3 on three x86-64 nodes (E9.2-4 and V9.2-3, two of them
under ESXi nested in KVM), as the HASS account with NETMBX and TMPMBX, over TLS. What they
saw, and what was checked here:

- **Passed, as seen there:** the upgrade over 0.1.2 in place (files, node IDs and HA history
  kept); clean stops through SHUTDOWN.COM and starts at boot; a refused install on SSL3
  V3.0-21 (`%PCSI-W-SFTREF`, `SWREFUNSAT`, nothing changed, the old agent kept running); a day
  without growth. Queue sensors: they stopped the queue manager for 2 min 17 s with the agent
  running and got `$GETQUI: %JBC-E-JOBQUEDIS ... queue sensors keep their last state until it
  answers`, no new discovery, and `$GETQUI answers again` afterwards; a real SHUTDOWN.COM
  reached the same window. Here this was only unit-tested (NOTES 20, D12); not rerun.
- **`AGENT --REMOVE` with the agent running did not stick.** It printed "device ... removed",
  but it uses the agent's client ID, so Mosquitto logged `session taken over`, the agent
  reconnected 1 s later and published 39 sensors again; HA had the device back. With
  `HASS$CONTROL STOP` first it worked (HA: `Device / service not found`). Here: the code was
  read and agrees (`ha_main.c` has one client ID for both); the sequence was not run against a
  broker. Fixed (D13).
- **PRODUCT REMOVE** (as SYSTEM, agent running): one question, the agent stopped, all kit files
  and `HASS$ROOT`/`HASS$USER` gone. Kept, beyond what README.VMS listed: `BROKER_CA.PEM`, the
  `published.` files, a `STOP.` file from the last stop, the directories `[HASS]`, `[CONF]`,
  `[DATA]`, `[LOG]`, and the site's own SYSTARTUP_VMS.COM and SYSHUTDWN.COM lines. README.VMS
  and the kit text now name them all. Their reinstall test was still to come.
- **A newer SSL3 kit in the PCSI source directory** is installed without a question (also seen
  with a sibling's kit). README now says to keep the kit in a directory of its own.
- **Details, not changed:** `AGENT.CONF_TEMPLATE` is owned by `[SYSTEM]` after an upgrade
  (0.1.2's configure had given it to HASS); it holds no secrets. HASS$CONFIGURE's NULLFILE
  fix was not reachable there (the account existed). The log reads empty just after a start
  (C run-time buffering, as in NOTES 21).
- **CPU:** the agent uses about 0.5% of one CPU on one 4-vCPU ESXi node, 0.1-0.16% on the
  others, for the same work. The tester suspects the once-a-minute `popen("show users")`
  (about 220 ms a minute there); not measured in the agent itself. Not acted on.
- **Detection of the agent by `--remove`** (D13) was built on x86 (336 native checks) and run
  there as IAIN: with WORLD it found the installed agent (HASS, the same PID as
  `HASS$CONTROL STATUS`); with NETMBX and TMPMBX only it reported "cannot tell". Then
  `AGENT --REMOVE` itself, on x86 and Alpha (2026-12-01), against a dead local port: `--remove
  refused` with the installed agent running, no connection; without WORLD the warning, then
  `connection refused`. That run showed the warning cut off by the log's line buffer: shortened.
  VAX the same day, with the 0.1.4 build: the same refusal and warning. IA64 not built (unreachable).

## 23. The 0.1.4 release kits (2026-12-01)

- `tools/kit.sh` built the x86, Alpha and VAX kits after 336 native checks on each node.
  IA64 was unreachable, so it has no 0.1.4 (or 0.1.3) kit.
- They were not installed anywhere before the release: the change is `--remove` and the
  documentation, and the built images were run from the work directories (22).
- Installed over 0.1.3 afterwards, the same day: `probes/upgrade_test.com` on x86 and Alpha
  (`install status %X00000001`), `PRODUCT INSTALL` in place and `HASS$CONTROL RESTART` on VAX
  (`SUCINSTALL`; the first in-place upgrade there). Each log: `hass_agent 0.1.4`, the same node
  ID, connected, discovery 69, 48 and 30 sensors. HA (12:30 UTC): the same four MQTT devices, no
  new one, 69, 48 and 30 entities, none unavailable; MYI64's 54 all are (IA64 is down).
- `%PCSI-I-FORCEDUPG` appeared on all three, all with `/LOG`. vms-vupdate's installs the same
  day, without `/LOG`, did not show it, which may be why the tester's did not.

## 24. A third outside test round of 0.1.4 (6-8 Dec 2026): a reinstall needed HASS$STARTUP

[Edwin Thornber](https://www.edwinthornber.com), the outside tester of NOTES 20 and 22, ran
0.1.4 (b621845) on four x86-64 nodes (E9.2-4 and V9.2-3, under ESXi nested in KVM and directly
on KVM). All four tests passed, as seen there:

- **Upgrade in place over 0.1.3:** the kept configuration and node ID were used; HA kept the
  same device, its 39 entities and unbroken history. With the kit in a directory of its own,
  PCSI took no SSL3 kit.
- **`AGENT --REMOVE` as SYSTEM with the agent running** (D13): refused, naming the agent's PID
  and `HASS$CONTROL STOP`; nothing reached Mosquitto; `$STATUS` `%X10000002`.
- **Without WORLD**, agent stopped first: the warning, whole on one line, then the device
  removed, with no "session taken over".
- **Reinstall where 0.1.3 had been removed** (two nodes): the kept node ID, `AGENT.CONF`,
  `MQTT.PWD` and certificate were used; HA gave back the same device ID.

The finding, on both reinstall nodes: `HASS$CONTROL START` refused with `refusing to run the
agent as SYSTEM, which has a system UIC; define the system logical name HASS$USER as an
account of its own (see the README)`. PRODUCT REMOVE deassigns `HASS$USER` and the
post-install (`HASS$STARTUP INSTALL`) defined only `HASS$ROOT`, so `HASS$CONTROL` fell back to
the caller. `@SYS$STARTUP:HASS$STARTUP` defined it again and started the agent. The message
pointed at setting up an account that already existed. vmsotel 0.1.1 had the same finding.

Changed: `HASS$STARTUP INSTALL` now also defines `HASS$USER` from the kept site settings, and
still starts nothing; `HASS$CONTROL`, falling back to the caller while the site settings
exist, names `@SYS$STARTUP:HASS$STARTUP` instead. README.VMS and the kit text say so (the kit
text also said only `HASS$ROOT` was deassigned). `make test` passes; it does not run DCL.

Run on x86 (2026-12-09) with a kit built by `tools/kit.sh x86` from this change (336 checks, 0
failed; still numbered 0.1.4), in a batch job as SYSTEM (`uic [SYSTEM]`), as the tester ran it.
With `HASS_AGENT is running: PID 00000433, user HASS`: `PRODUCT REMOVE` gave `ROOT after
remove: [] USER: []`; `PRODUCT INSTALL` gave `ROOT after install:
[X86VMS$DKA0:[SYS0.SYSCOMMON.HASS.]] USER: [HASS]` and no HASS_AGENT process; then
`HASS$CONTROL START`: `hass_launch: process 0000320E started as HASS`. Stopped, with
`HASS$USER` deassigned by hand, `HASS$CONTROL START` as SYSTEM said `HASS$USER is not
defined, though SYS$MANAGER:HASS$CONFIG.COM names the agent's account. Run
@SYS$STARTUP:HASS$STARTUP to define it.` (`$STATUS` `%X0000002C`, as before), and
`@SYS$STARTUP:HASS$STARTUP` then defined it and started `00003213` as HASS. In HA the same
`sensor.x86vms_*` entities were updated 17 s after the job ended. Not run on Alpha, VAX or
IA64. The x86 node is left on this build of 0.1.4.

## 25. The 0.1.5 release kits (2026-12-09)

- `tools/kit.sh` built the x86, Alpha and VAX kits after 336 native checks on each node.
  IA64 is still unreachable and has no kit after 0.1.2.
- Installed over 0.1.4 the same day with `probes/upgrade_test.com`: in batch on x86 and Alpha
  (`install status %X00000001`), and on VAX from a copy that answers PCSI's questions and names
  the kit directory (`vax.sh run` starts it in SYS$MANAGER, so the first try found no kit and
  changed nothing; status `%X00038120` is DCL-W-SKPDAT from an answer line PCSI did not ask
  for). Each: `hass_agent 0.1.5`, the same node ID (`x86vms_1025`, `axpbox_1028`,
  `vaxvms_1027`), HASS$USER defined. In HA the same devices, no duplicate entities; AXPBOX's 48
  all available, x86 and VAX sensors live.
- The reinstall itself (24) was run on x86 only, with the build of 0.1.4 that the fix was
  made in; the 0.1.5 kits were not removed and reinstalled.

## 26. A fourth outside test round: 0.1.5 removed and reinstalled (11 Dec 2026)

[Edwin Thornber](https://www.edwinthornber.com) ran the released 0.1.5 kit (955734e) on the two
nodes where 24 was found, ESXI2 (E9.2-4) and node1 (V9.2-3) (issues #2, #3 and #4). This is the
run that 25 says was not done. Passed on both, as seen there:

- **0.1.4 to 0.1.5 over the running agent, then RESTART:** the kept files and node IDs were used
  (`esxi2_1028`, `x86923_1025`).
- **PRODUCT REMOVE of 0.1.5:** `stopping: publishing offline`, both logical names gone, the
  configuration, node ID, logs and site settings kept.
- **Reinstall:** straight after PRODUCT INSTALL, `"HASS$USER" [exec] = "HASS"` and no HASS_AGENT;
  `HASS$CONTROL START` alone gave `hass_launch: process 000025BA started as HASS` (node1
  `000062D4`). HA showed the same device IDs, live: 3 devices and 116 entities, as before.

Two cosmetic findings, both changed here:

- **The upgrade's second `%DCL-I-SUPERSEDE` line was overwritten** by PCSI's progress text
  (`...100%SUPERSEDE, previous value of HASS$USER has been superseded`; #3). `HASS$STARTUP` now
  defines both logical names with `/NOLOG`, as vmsotel's does, so neither line is printed.
- **The post-install text stopped at its heading** (#4), so 0.1.5's reinstall note was never
  shown. Without `with helptext` on the `information` statement, PCSI shows only the `=prompt`
  line; vmsotel met the same thing on x86 and fixed it the same way (its findings 45, A20). Both
  statements in `kit/hass.pcsi$desc_template` now have it.

`make test` passes; it does not cover the kit. `DEFINE/NOLOG` was seen to print nothing when
superseding a name on x86 and Alpha. No kit has been built or installed with either change yet.
