<p align="center">
  <img src="docs/images/banner.svg" alt="vms-hass: a DECterm window starting the agent, its log showing the broker connection and the discovery of 44 sensors, and its status, beside an MQTT mark" width="100%">
</p>

# vms-hass

[![Release](https://img.shields.io/github/v/release/issinoho/vms-hass?label=release)](https://github.com/issinoho/vms-hass/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/issinoho/vms-hass/total?label=downloads)](https://github.com/issinoho/vms-hass/releases)
![OpenVMS](https://img.shields.io/badge/OpenVMS-Alpha%20%7C%20IA64%20%7C%20x86--64%20%7C%20VAX-blue)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

OpenVMS systems in [Home Assistant](https://www.home-assistant.io). A native agent on
each node publishes the system's state over **MQTT**, and Home Assistant's MQTT
discovery turns each node into a **device** with typed sensors: no YAML to write. The
sensors keep history and long-term statistics, go on dashboards, and drive alerts and
automations next to everything else Home Assistant watches.

It is written for OpenVMS from scratch in C99: VSI C on x86-64, Integrity (IA64) and Alpha,
with VSI's OpenSSL 3 kit for TLS, and Compaq C on VAX. The agent connects out to the broker, so nothing listens
on the VMS system, and it runs as an unprivileged account of its own. It is
**read-only**: Home Assistant cannot act on the node.

Part of the same family as [vmsotel](https://github.com/issinoho/vmsotel),
[the beszel agent](https://github.com/issinoho/vms-beszel), [VTOP](https://github.com/issinoho/vms-vtop)
and the other [ports and tools for OpenVMS](https://openvms.issinoho.com).

**Status: 0.1.5, an early test release.** It runs on four test nodes (x86-64 E9.2-4,
IA64 V8.4-2L3, Alpha V8.4-2L2 and VAX V7.3), installed from the kit and publishing to
Home Assistant: x86-64 and IA64 since 26 October 2026, Alpha since 9 November and VAX
since 10 November 2026. An outside tester, [Edwin Thornber](https://www.edwinthornber.com), ran 0.1.2 for a week on three more x86-64
nodes (E9.2-4 and V9.2-3, under VMware ESXi and KVM): a start from `SYSTARTUP_VMS.COM`
and a clean stop through `SHUTDOWN.COM` on each, and a day on TLS to a real Mosquitto
broker in a single session; 0.1.3 fixed what they
found ([docs/NOTES.md](docs/NOTES.md) 20), 0.1.4 what their second round found (22), and
0.1.5 what their third found: a reinstall after PRODUCT REMOVE now starts without an extra step (24).
A real reboot has started the agent on VAX too. Not yet seen: a boot start on IA64 and
Alpha. See [docs/PLAN.md](docs/PLAN.md) and [docs/PHASE4.md](docs/PHASE4.md).

**On VAX** (OpenVMS V7.3, Compaq C 6.4, TCP/IP Services V5.1) there is no OpenSSL, so
the agent speaks plain MQTT only, and V7.3 can't start a process as another account, so
it runs as a batch job of its account on `SYS$BATCH` (which counts as one executing
job there). `HASS$CONFIGURE` can't make the account's random password on VAX: create
the account first (see `README.VMS`). Details in [docs/DECISIONS.md](docs/DECISIONS.md)
D11.

## What it publishes

| Group | Sensors |
| --- | --- |
| CPU | busy %, each VMS mode (user, supervisor, executive, kernel, interrupt, MP synchronisation, idle), compute queue |
| Memory | used %, free, modified page list, size |
| Paging | page and swap file use % |
| Disks | each mounted disk: used %, free, size, error count, and a **problem** sensor (mount verification, offline, errors rising) |
| Network | each LAN device: receive and transmit rates |
| System | boot time, processes, interactive users, active CPUs; the device shows the VMS version and hardware model |
| Queues | each execution queue on the node and each generic queue: state, pending and executing jobs, and a **problem** sensor (stopped, stalled, paused, unavailable) |
| Shadow sets | each set: state, full members, copy or merge progress, and a **problem** sensor |
| Cluster | members, votes and quorum (cluster members only) |

The problem sensors are ready for Home Assistant alerts and automations. A node that
stops reporting goes `unavailable` within one keepalive period (the MQTT last will),
and the device comes back by itself after a restart of the agent, the broker or Home
Assistant. Disks, LAN devices, queues and shadow sets that come or go are added to or
removed from the device as they do. While the queue manager does not answer -- as at
shutdown, where `SHUTDOWN.COM` stops it before `SYSHUTDWN.COM` stops the agent -- the
queue sensors keep their last state instead of being removed.

Two of the system sensors are what VMS records, not what `SHOW SYSTEM` prints:

- **Booted** is `SYI$_BOOTTIME`, written by the clock at boot. If the clock was wrong
  then and set right later (by NTP, or `SET TIME`), Booted is off by that correction
  until the next boot; `SHOW SYSTEM`'s Uptime counts running time, and is not.
- **Processes** is `$GETRMI`'s process count. On x86-64 and Integrity it has been one
  fewer than the processes `SHOW SYSTEM` lists; on Alpha it was not.

## Safety

- **Its own account:** `HASS$CONFIGURE` creates it in a UIC group no other account
  uses, with NETMBX and TMPMBX only and no way to log in. The agent refuses to run as
  SYSTEM or with privileges.
- **The broker password** is in a file readable by the agent's account only; the agent
  refuses one others can read, and never logs it.
- **TLS** to the broker, with its certificate and host name always verified. Without
  TLS, the agent warns at every start that the password and readings cross the network
  unencrypted.
- **It connects out**, so nothing listens on the VMS system, and it is read-only.
- **A stable identity:** the node's ID is made once from the SCS node name and system
  ID and kept, so Home Assistant keeps the device and its history across restarts.

## Installing

The kits need TCP/IP Services, VSI's SSL3 kit (not on VAX) no older than the one the kit
was built against -- V3.0-22 from 0.1.3; the kit says so, and PRODUCT INSTALL refuses an
older one (0.1.2's x86 kit needed V3.0-21 and did not say) -- and an MQTT broker that Home
Assistant uses (for example the Mosquitto app and the MQTT integration). A kit
downloaded through a non-VMS system loses its record format. As SYSTEM, restore it and
install:

    $ SET FILE/ATTRIBUTE=(RFM:FIX,LRL:8192,MRS:8192,RAT:NONE) ISSINOHO-*-HASS-V0001-5-1.PCSI
    $ PRODUCT INSTALL HASS /PRODUCER=ISSINOHO /SOURCE=dev:[dir]

Keep the kit in a directory of its own. If the source directory also holds a newer SSL3 kit,
PCSI may install that too, system-wide and unasked, instead of refusing (seen with a
sibling project's kit in the same directory).

Then:

1. In Home Assistant, make an MQTT user for the agent.
2. Create the agent's account and set the protections: `@HASS$ROOT:[COM]HASS$CONFIGURE`.
3. In `HASS$ROOT:[CONF]AGENT.CONF` (made from `AGENT.CONF_TEMPLATE`, which explains
   every setting) set `MQTT_HOST` and `MQTT_USER`; put the password alone in
   `HASS$ROOT:[CONF]MQTT.PWD`; run `HASS$CONFIGURE` again to protect both.
   `AGENT := $HASS$ROOT:[BIN]HASS_AGENT.EXE` then `AGENT --PRINT` shows what it would
   publish, without connecting.
4. `@HASS$ROOT:[COM]HASS$CONTROL START`. Within a minute the node appears in Home
   Assistant under Settings, Devices & services, MQTT. `STOP`, `RESTART` and `STATUS`
   work the same way.
5. At boot and shutdown, add `$ @SYS$STARTUP:HASS$STARTUP.COM` to
   `SYS$MANAGER:SYSTARTUP_VMS.COM` (after TCP/IP) and `$ @SYS$STARTUP:HASS$SHUTDOWN.COM`
   to `SYS$MANAGER:SYSHUTDWN.COM`.

`README.VMS` in the kit has the details; [docs/CONFIG.md](docs/CONFIG.md) lists every
setting and topic. `PRODUCT REMOVE HASS` stops the agent and keeps its configuration,
identity and log (the directories, everything in `[CONF]` and `[DATA]`, and your own lines in
the startup and shutdown files). To take the device out of Home Assistant too, stop the
agent first (`@HASS$ROOT:[COM]HASS$CONTROL STOP`), then `AGENT --REMOVE`: it refuses while
the agent runs, because it would take over the agent's connection and the agent would
publish the device again.

## Building from source

On OpenVMS, with VSI C and SSL3 (on VAX, Compaq C and no SSL):

    $ @build_vms TEST               ! the agent, its launcher and the unit tests

From Linux, `tools/kit.sh <node>` (over Telnet and FTP for the VAX) builds on a node, runs the tests there and makes the
kit. On Linux itself, `make test` runs the same unit tests against a stub platform, and
`make integration` runs the agent against a local Mosquitto.

## Artwork

`docs/images/banner.svg` and `docs/images/icon.svg` were made for this project in the
style of classic DECwindows and VT terminals, like those of its sibling ports.

## Licence

MIT. See [LICENSE](LICENSE).

OpenVMS is a trademark of VMS Software, Inc. Home Assistant is a project of the Open
Home Foundation. This project is not affiliated with either.
