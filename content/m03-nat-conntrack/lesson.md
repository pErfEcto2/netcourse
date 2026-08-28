# NAT and conntrack

NAT is not a rule that rewrites a packet. It is a rule that rewrites the **first**
packet of a flow and then records what it did. Every later packet in that flow,
in both directions, is rewritten from the record. That record is a conntrack
entry, which is why stateful NAT cannot exist without connection tracking, and
why an exhausted conntrack table breaks NAT before it breaks anything else.

## Four rewrites, four places

    snat        rewrite the source to an address you name        postrouting
    masquerade  rewrite the source to whatever the outgoing      postrouting
                interface currently holds
    dnat        rewrite the destination to an address you name   prerouting
    redirect    rewrite the destination to the local machine     prerouting

The hooks are not a convention, they follow from the routing decision.
Destination rewriting has to happen before routing, because the destination is
the input to the routing decision. Source rewriting has to happen after routing,
because the source you want depends on which interface the packet leaves by.

`snat` and `masquerade` do the same job. `snat to 198.51.100.7` is one lookup and
is what you use when the address is static. `masquerade` reads the outgoing
interface's current address for every new flow, which costs slightly more and is
what you use on a link whose address is handed out by DHCP or PPP. Choosing
masquerade for a static address is not wrong, it is only more expensive.

A minimal published service and a minimal egress rule:

    table ip nat {
      chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ip daddr 198.51.100.1 tcp dport 443 dnat to 10.20.1.20:8443
      }
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "eth1" masquerade
      }
    }

NAT is not permission. A DNAT rule rewrites the destination and hands the packet
back to the routing decision, and the packet then meets your forward chain with
its **new** destination. If your forward chain drops it, the port forward does
nothing and the ruleset looks correct. Either match the new destination:

    ip daddr 10.20.1.20 tcp dport 8443 accept

or match the fact that the packet was translated, which stays right when the
internal address changes:

    ct status dnat accept

## Hairpin, and why inside is harder than outside

From outside, a port forward is easy. The client sends to 198.51.100.1, the
router DNATs it to 10.20.1.20, the server replies to the client's real address,
the reply goes back through the router, and conntrack undoes the translation.

From inside, the same request breaks. A client at 10.20.1.30 sends to
198.51.100.1, the router DNATs it to 10.20.1.20 and forwards it back out the
interface it arrived on. The server sees a request from 10.20.1.30, which is on
its own subnet, so it replies **directly** to the client and never goes near the
router. The client is waiting for a reply from 198.51.100.1 and receives one from
10.20.1.20 instead, so it sends a reset. The port forward works from a phone on
mobile data and fails from a desk in the same office.

The fix is to make the reply go back the way the request came, by rewriting the
source of the hairpinned request as well:

    oifname "eth0" ip saddr 10.20.1.0/24 ip daddr 10.20.1.20 tcp dport 8443 \
      snat to 10.20.1.1

Now the server sees the request coming from the router, replies to the router,
and the router undoes both translations. The cost is that the server's log shows
the router's address instead of the real client for internal requests.

## Reading conntrack

    conntrack -L                 list every tracked flow
    conntrack -L -p tcp --dport 8443
    conntrack -E                 live event stream, one line per state change
    conntrack -C                 how many flows are tracked right now
    conntrack -S                 per-CPU counters, including insert_failed and drop
    conntrack -D -p tcp --dport 8443    delete matching flows

Each line holds two tuples. The first is the flow as the originator sent it, the
second is the reply as the router expects to receive it. Reading them side by
side tells you exactly what NAT did:

    tcp 6 118 TIME_WAIT src=10.20.1.30 dst=198.51.100.1 sport=51244 dport=443
        src=10.20.1.20 dst=10.20.1.1 sport=8443 dport=51244 [ASSURED]

The reply tuple says the server is 10.20.1.20:8443, so DNAT happened, and it says
the reply is expected back at 10.20.1.1, so SNAT happened too. That is a working
hairpin, proved in one line.

The states are TCP states plus conntrack's own. `NEW` and `ESTABLISHED` are the
ones your rules match. `ASSURED` is a flag, not a state, and it means the flow
has seen traffic both ways, which matters because only unassured entries get
evicted early when the table fills.

## The two limits that bite

`nf_conntrack_max` is the size of the table. Fill it and the kernel logs
`nf_conntrack: table full, dropping packet` and drops **new** flows while
existing ones keep working. The symptom is a box that is fine for users who are
already connected and refuses everyone else. Check `conntrack -C` against
`sysctl net.netfilter.nf_conntrack_max`, and read `conntrack -S` for
`insert_failed`. In a container network namespace that knob is read-only, because
the table is shared with the host.

SNAT port exhaustion is the other one. Every masqueraded flow needs a unique
combination of source port and destination, so one public address gives you about
64000 concurrent flows to a single destination, less the ephemeral range your own
box is using. Past that, NAT cannot find a free tuple, `insert_failed` climbs and
connections fail intermittently while everything else looks healthy. More public
addresses or fewer flows are the only cures.

Docker adds its own chains, which is why it gives you `DOCKER-USER`: it runs
before the rules Docker generates, so that is where your policy goes. Rules you
write elsewhere lose to it.
