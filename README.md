# Mikrotik Scripts

RouterOS configuration for an RB4011iGS+ running dual-WAN internet failover.

## Failover

`failover-config.rsc` is the canonical config. Apply it with:

```
/import file-name=failover-config.rsc
```

### Topology

| Link      | Interface | DHCP client | Distance |
|-----------|-----------|-------------|----------|
| Primary   | ether1    | client1     | 1        |
| Secondary | ether2    | client2     | 2        |

The primary is a Spectrum cable modem. The secondary is an LTE modem, reached
over ethernet rather than a `/interface lte` device.

### How it works

A `netwatch` entry probes 1.1.1.1 over ICMP. On failure `primary-down` raises
client1's `default-route-distance` to 20, which loses to the secondary's 2 and
moves traffic to ether2. On recovery `primary-up` sets it back to 1.

The part that makes this work is a pinned `/32` host route sending 1.1.1.1 out
ether1's gateway. Without it the probe follows whichever default route is
currently active, so the moment failover happens the probe succeeds over the
*backup* link and immediately restores the broken primary.

client1's `script=` property rewrites that pin's gateway on every lease change.
A stale pin is an inactive route, which silently reverts the whole design to the
flapping behaviour it exists to prevent.

### Why there is no explicit fallback-IP check

During an outage the modem often hands out a temporary `192.168.100.10/24` lease
with gateway `192.168.100.1`, and the public IP sometimes stays up while the
internet is unreachable. Neither case needs special handling: the pinned probe
follows whatever gateway the lease currently advertises, so it fails whenever the
primary cannot actually reach the internet, regardless of which address is on the
interface.

### Debounce

Probe counters showed 3481 failures out of 203042 tests, a 1.7% ICMP loss rate.
With the original `interval=2s timeout=1s`, one dropped packet triggered a
failover, producing seven down/up cycles in 25 minutes on a healthy link.

`primary-down` now reconfirms with a 5 packet burst and only demotes on 0/5.
`primary-up` restores unconditionally, because netwatch fires `up-script` only on
a down-to-up transition: a burst check there could decline and leave the router
stuck on the secondary with nothing to retrigger it.

Tuning knobs are the netwatch `interval` and `timeout`, and the `count=5` in
`primary-down`.

### Probe target

1.1.1.1 is used because `/ip dns` points at 8.8.8.8 and 8.8.4.4. Never pin an
address the router or the LAN depends on. Traffic to a pinned target dies with
the primary link by design, so pinning a live resolver would take DNS down during
every outage.

## Approaches that did not work

**VRF quarantine.** Moving ether1 into a VRF during an outage and testing with
`/ping vrf=...` cannot work. A DHCP issued address does not migrate into a VRF
when the interface changes membership, so the VRF routing table stays empty and
the recovery test never succeeds. Confirmed on ROS 7.22.1: the address stayed at
`vrf=main` and `/ip route print where routing-table=inetOutage` returned nothing.
See commit `203a351` for that version.

**Unpinned netwatch.** Covered above. Fails over correctly, then immediately
undoes itself.

**`/ip route disable [find distance=1]`.** Used by two earlier netwatch entries.
Unscoped, so it matches the pin routes as well as the default routes, and dynamic
DHCP routes cannot be disabled anyway.

## Repo notes

`.env` holds the router password on the first line and is gitignored. Device
exports are gitignored too. This repo is public: never commit a `/export`, it
carries the WAN address, serial number, NAT rules, WireGuard peers, DHCP leases
and static DNS.
