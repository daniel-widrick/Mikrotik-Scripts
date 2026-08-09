# Mikrotik internet failover - canonical config
#
# Primary   : ether1, dhcp client "client1", Spectrum cable modem, distance 1
# Secondary : ether2, dhcp client "client2", LTE modem, distance 2
#
# HOW IT WORKS
#
# A pinned /32 host route sends the netwatch probe target out ether1 no matter
# which default route is currently winning. That is the whole trick: without it
# the probe follows the active default, so as soon as failover happens the probe
# succeeds over the backup link and immediately restores the broken primary.
#
# Because the probe is pinned to ether1's gateway, the modem's fallback lease
# (192.168.100.x, gateway 192.168.100.1) is handled with no special casing -
# the probe simply goes to the modem and 1.1.1.1 stays unreachable.
#
# The pin's gateway is rewritten by client1's dhcp script on every lease change,
# so it can never go stale. A stale pin is inert (inactive route), which silently
# reverts the whole design to the flapping behaviour it exists to prevent.
#
# 1.1.1.1 is the probe target because /ip dns uses 8.8.8.8 and 8.8.4.4. Never pin
# an address the router or LAN actually depends on - during an outage it dies.
#
# Import with:  /import file-name=failover-config.rsc

:log info "failover-config: applying"

# ---------------------------------------------------------------------------
# 1. Drop the legacy netwatch entries.
#    Both were disabled and both ran "/ip route disable [find distance=1]",
#    which is unscoped: it matches the pin routes (distance=1) as well as the
#    dhcp default routes, and dynamic dhcp routes cannot be disabled anyway.
# ---------------------------------------------------------------------------
/tool netwatch remove [find type="simple"]

# Quiesce the live monitor so it cannot fire mid-reconfigure
/tool netwatch disable [find type="icmp" and host="1.1.1.1"]

# ---------------------------------------------------------------------------
# 2. Rebuild the pinned probe route.
#    The previous pair pointed at 100.64.0.1, a CGNAT gateway from an older LTE
#    setup that matches neither WAN. Both were flagged inactive with an empty
#    immediate-gw, so the pin had never once worked.
# ---------------------------------------------------------------------------
/ip route remove [find comment="netwatch-pin"]

:local gw [/ip dhcp-client get [find interface="ether1"] gateway]
:if ([:len $gw] > 0) do={
  /ip route add dst-address=1.1.1.1/32 gateway=$gw distance=1 comment="netwatch-pin"
  :log info "failover-config: pinned probe route 1.1.1.1 via $gw"
} else={
  :log error "failover-config: ether1 has no gateway, probe route NOT created"
}

# ---------------------------------------------------------------------------
# 3. Keep the pin in sync with the lease.
# ---------------------------------------------------------------------------
/ip dhcp-client set [find interface="ether1"] script=":do { :if (\$bound = 1) do={ :local gw [/ip dhcp-client get [find interface=\"ether1\"] gateway]; :if ([:len \$gw] > 0) do={ :local r [/ip route find comment=\"netwatch-pin\"]; :if ([:len \$r] = 0) do={ /ip route add dst-address=1.1.1.1/32 gateway=\$gw distance=1 comment=\"netwatch-pin\" } else={ /ip route set \$r gateway=\$gw }; :log info \"netwatch-pin: probe route now via \$gw\" } } } on-error={ :log error \"netwatch-pin: update failed\" }"

# ---------------------------------------------------------------------------
# 4. Debounce the failover decision.
#    Counters showed 3481 failed probes out of 203042 (1.7% loss). With a 2s
#    interval and a 1s timeout, one dropped ICMP packet fired a failover, which
#    is why the log held seven down/up cycles in 25 minutes on a healthy link.
#    down-script now reconfirms with a 5 packet burst before demoting.
# ---------------------------------------------------------------------------
/system script set [find name="primary-down"] source=":do { :local ok [/ping 1.1.1.1 count=5]; :if (\$ok = 0) do={ /ip dhcp-client set [find interface=\"ether1\"] default-route-distance=20; :log warning \"failover: ether1 confirmed down (0/5), switching to ether2\" } else={ :log info \"failover: ether1 down-probe not confirmed (\$ok/5), ignoring blip\" } } on-error={ :log error \"failover: primary-down error\" }"

/system script set [find name="primary-up"] source=":do { /ip dhcp-client set [find interface=\"ether1\"] default-route-distance=1; :log info \"failover: ether1 probe restored, primary back at distance 1\" } on-error={ :log error \"failover: primary-up error\" }"

# ---------------------------------------------------------------------------
# 5. Loosen the probe cadence and bring the monitor back up.
# ---------------------------------------------------------------------------
/tool netwatch set [find type="icmp" and host="1.1.1.1"] interval=10s timeout=2s
/tool netwatch enable [find type="icmp" and host="1.1.1.1"]

# ---------------------------------------------------------------------------
# 6. Remove the disabled scheduler holding the abandoned VRF draft.
#    The VRF approach does not work here: a dhcp issued address does not migrate
#    into a VRF when the interface moves, so the VRF routing table stayed empty
#    and the recovery test could never succeed.
# ---------------------------------------------------------------------------
/system scheduler remove [find name="Internet Monitor"]

:log info "failover-config: done"
