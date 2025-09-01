# Mikrotik internet failover
# This script is designed specifically to handle internet failover 
# between a Spectrum Cable Modem and an LTE modem. Primary internet
# comes from spectrum on ether1 and delivers an ip via DHCP.
#
# During proper function a public ip is assigned to ether1 and internet hosts are reachable
# During outages a temporary "192.168.100.10" address is often assigned
# Other times the public ip may remain but internet hosts are unreachable
#
# Because of the temporary private ip assignment, normal "ping gateway" checks
# like those of the dhcp client/route don't function fully
# and will leave the failing route in place
#
#
# To fully address this we give the primary internet dhcpclient a default route distance of 10
# We give the secondary internet dhcpclient default route distance a value of 60
# When we detect a failure, we move the primary internet to an isolated VRF
# we then us /ping vrf=inetOutage to test for connection restoration
#
#Configure script as needed and add to System>Scheduler

:local wanIP [/ip/dhcp-client/get value-name=address [find interface=ether1]]
:if ( $wanIP = "192.168.100.10/24" ) do={
  #Internet is down and router has assigned a temporary IP
  #Move the interface to a quarantined VRF for safe keeping
  /ip/vrf/add name=inetOutage interfaces=ether1
}

# If the primary interface is quarantined, test it and restore if working
:if ( [/ip/vrf/find where name="inetOutage"] != "" ) do={
  #The primary internet is currently quarantined
  #Test it and restore if working
  :if ( [/ping 1.0.0.1 vrf=inetOutage count=3] > 0 ) do={
    #Internet is restored. Remove the quarantine vrf
    /ip/vrf/remove [find where name=inetOutage]
  }
} else {
  #The primary interface is not quarantined and has a public ip
  #Test the connection and quarantine it if it fails
  :if ( [/ping 1.0.0.1 count=3] = 0 ) do={
    #The connection is down but the primary interface is active
    /ip/vrf/add name=inetOutage interfaces=ether1
  }
}

