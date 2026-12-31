{{- /*
=====================================================================================================
MANAGEMENT NETWORK ADDRESS LIST (SOC 2 G-28 (a)) — the ONE place to change it.

GLerp site pods may NOT open connections to anything listed here: the servers' management layer,
the Rancher management cluster and the jumpbox. Everything else stays reachable (the internet,
other pods and services, the cluster's own nodes). Used by policy 7 in tenant/networkpolicy.yaml.

These are Green Llama's private (RFC 1918) addresses. They are published here on purpose (owner
decision 2026-12-30): they cannot be reached from the internet, and this block is what stops a
compromised site from reaching them from inside a cluster.

WHEN TO UPDATE (any change to the management layer):
  - a server, iDRAC, Rancher node, VIP or jumpbox is ADDED      -> add its address (or widen a range)
  - one is REMOVED or re-addressed                             -> remove or change its entry
  - a new management subnet appears                            -> add the whole subnet
Keep like devices together (the network keeps addresses of a kind close together), so one range
covers future additions where possible.

RULES FOR AN ENTRY:
  - Write a CIDR that starts on its own boundary: a /32 is one address; a /31 must start on an even
    address; a /28 on a multiple of 16; a /24 on .0. (10.10.10.109/31 is WRONG: it means .108-.109
    and misses .110. Write two /32s instead.) Check with:
      python3 -c 'import ipaddress,sys; [print(ipaddress.ip_network(c)) for c in sys.argv[1:]]' CIDR...
    A wrong boundary raises an error.
  - NEVER list a cluster node, the pod range (10.42.0.0/16), the service range (10.43.0.0/16) or a
    Traefik / MetalLB load-balancer address: sites would lose their database, DNS or routing.
  - Say what the entry is for on its line, by role.

AFTER CHANGING: release the chart; each site picks up the new list on its next upgrade. Then run
soc2-readiness network-policy-draft/run-g28-checks.sh (checks C5-C8) and keep its output as evidence.

To use a different list on one cluster or site (e.g. a cluster on another network), set
tenant.networkPolicy.managementEgressBlock.blockedCIDRs; a non-empty list replaces this one.
=====================================================================================================
*/ -}}
{{- define "glerp.managementBlockedCIDRs" -}}
# Harvester servers' management subnet: the four Harvester hosts (SSH, web UI), the Harvester VIP,
# the gateways and the DHCP devices on that subnet.
- 192.168.1.0/24
# iDRACs, the servers' out-of-band consoles (.50-.53 today; the /28 holds .48-.63 for more).
- 192.168.10.48/28
# Jumpbox (admin SSH entry point), public and internal addresses.
- 192.168.10.20/32
- 10.10.10.20/32
# Rancher management cluster nodes rn01-rn04, public addresses ...
- 192.168.10.21/32
- 192.168.10.22/32
- 192.168.10.23/32
- 192.168.10.37/32
# ... and internal addresses.
- 10.10.10.21/32
- 10.10.10.22/32
- 10.10.10.23/32
- 10.10.10.37/32
# Rancher VIPs: internal VIP and API VIP (two /32s; see the /31 rule above), and the public VIP.
- 10.10.10.109/32
- 10.10.10.110/32
- 192.168.10.110/32
{{- end -}}
