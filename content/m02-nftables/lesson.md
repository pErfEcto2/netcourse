# nftables from blank

A fresh nftables install has nothing in it. `nft list ruleset` prints an empty
line and every packet is accepted, because with no base chain there is no hook
registered and the kernel has nothing to ask. That empty start is a feature: you
build the whole policy yourself and there are no inherited rules to explain away.

## Four objects, and only four

A **table** is a namespace. It has a family and a name, and it holds everything
else. A **chain** holds rules. A **rule** is a list of match expressions followed
by a verdict. A **handle** is the number the kernel gives each object so you can
delete one without rewriting the file.

The family decides which traffic the table can see:

    inet     IPv4 and IPv6 in one table. Use this unless you have a reason not to.
    ip       IPv4 only
    ip6      IPv6 only
    bridge   frames crossing a bridge
    netdev   ingress and egress, before the rest of netfilter

Writing a policy in `ip` and then wondering why IPv6 walks straight past it is a
first-week mistake. Start with `inet`.

## Base chains: type, hook, priority

A chain becomes a **base chain** when you attach it to a netfilter hook:

    chain input {
      type filter hook input priority filter; policy drop;
    }

`type` is filter, nat or route. `hook` is one of prerouting, input, forward,
output, postrouting. `priority` orders base chains that share a hook, lowest
first. The word `filter` is the name for priority 0, `dstnat` for -100 and
`srcnat` for 100, so the NAT chains land on the correct side of the filtering.

A chain without that hook line is a regular chain. The kernel never consults it
on its own; it runs only when a rule jumps to it. Naming a chain `input` does
nothing by itself, and a policy on a regular chain is rejected outright. So when
a whole chain of rules is being ignored, read its first line before reading its
rules: no `type ... hook ...`, no traffic.

Two base chains on the same hook both get to see the packet. If the one that runs
first has `policy drop` and does not accept, the second one never runs. That is
how a leftover chain at priority -150 kills a perfect ruleset at priority 0, and
it is exactly the fight you get with Docker's own chains.

`policy` applies when a packet reaches the end of the chain without a verdict.
`policy drop` is what makes a firewall a firewall. Setting it on a live box over
SSH locks you out, so set it as part of a whole file loaded at once, never as a
separate command typed after the rules.

## Stateful filtering is one rule

    ct state established,related accept

That single rule is the entire stateful part of a firewall. Conntrack tracks
every flow it sees. A packet belonging to a flow you already allowed comes back
marked `established`, and a related flow such as an ICMP error for that
connection comes back `related`. Accept those at the top of the chain and every
rule below it only has to answer one question: which **new** connections do you
permit.

Be precise about what `established` means, because the word misleads. It is a
conntrack label, not the TCP ESTABLISHED state. Conntrack keys each flow by its
five-tuple: protocol, both addresses, both ports. A flow is `established` as
soon as conntrack has seen a packet in each direction, handshake or no
handshake, which is why the same rule covers UDP and ICMP echo. You can read
the table conntrack keeps:

    $ conntrack -L
    tcp  6 431995 ESTABLISHED src=10.20.1.1 dst=10.20.1.10 sport=51914 dport=7777 [ASSURED]

One entry per flow, with a timeout counting down; the reply to anything listed
here matches your ct state rule.

Leave that rule out and the ruleset looks correct and behaves like a black hole.
Your outbound connections send a SYN and the SYN-ACK is dropped on the way back.

Pair it with `ct state invalid drop` so packets conntrack cannot place, such as a
stray ACK from a flow that has already been forgotten, never reach your accept
rules.

## Sets and verdict maps

An anonymous set is written inline and lives inside its rule:

    tcp dport { 22, 80, 443 } accept

A named set is an object you can change without touching the rule:

    set admins { type ipv4_addr; flags interval; elements = { 10.0.9.0/24 } }
    ...
    ip saddr @admins tcp dport 22 accept

Add and remove members with `nft add element` and `nft delete element`, and give
a set `flags timeout` when you want entries to expire on their own. A verdict map
takes it one step further by storing the verdict itself:

    iifname vmap { "eth0" : jump trust, "eth1" : jump dmz }

One lookup replaces a ladder of comparisons, and it stays readable at fifty
zones.

## Load it atomically, check it first

Write the ruleset in a file. Then:

    nft -c -f /etc/nftables.conf     # parse and check, change nothing
    nft -f /etc/nftables.conf        # replace atomically

`-f` applies the whole file in one transaction. Either all of it lands or none of
it does, and there is no window where the policy is half applied. Put
`flush ruleset` at the top of the file so a reload is a replacement rather than
an append.

That flush line looks alarming, as if the box stands open between the flush and
the rules below it. It does not. The flush rides in the same transaction as
everything after it, and the kernel swaps the old ruleset for the new one in a
single step. Every packet is evaluated against either the complete old policy or
the complete new one, never against an empty middle. The lockout risk lives
elsewhere: in typing `nft add` commands one at a time against a live chain.

To read back what is loaded:

    nft list ruleset -a     # with handles, which you need in order to delete
    nft -j list ruleset     # JSON, for scripts

## Making a rule prove itself

Add `counter` to any rule and the kernel counts what matched it:

    nft add rule inet fw forward counter drop

    chain forward {
      ...
      counter packets 12 bytes 720 drop
    }

A rule with zero packets is a rule that is not doing what you think. That is the
fastest firewall diagnostic there is: reproduce the traffic, list the ruleset,
and read the counters to see which rule caught it.

When counters are not enough, trace the packet through every chain:

    nft add rule inet fw prerouting ip saddr 10.20.1.10 meta nftrace set 1
    nft monitor trace

You get a line per rule the packet touched, in order, with the verdict:

    trace id 9c1a4e inet fw forward rule ct state established,related accept (verdict accept)
    trace id 9c1a4e inet fw forward verdict accept

The trace id ties the lines of one packet together, so you can follow it even
when several flows are being traced at once. Turn it off afterwards, because
tracing is expensive.

`log prefix "drop-fwd "` on a rule sends matches to the kernel log, which is the
right tool when you need a record rather than a live watch.

## Reading an old runbook

`iptables` on a current distribution is a front end that writes nftables rules
through a shim. The rules it makes are real nftables rules in tables named
`filter`, `nat` and `mangle`, and `nft list ruleset` shows them. So a runbook
written for iptables still works, and you still need to read the syntax:

    iptables -A INPUT -p tcp --dport 22 -j ACCEPT

`-A` appends to a chain, `-p` is the protocol, `--dport` the destination port,
`-j` the target. The chain names are upper case and fixed, which is the clearest
sign you are looking at iptables rather than nftables. To convert one line:

    iptables-translate -A INPUT -p tcp --dport 22 -j ACCEPT
    nft add rule ip filter INPUT tcp dport 22 counter accept

Do not run both tools against the same policy. Read the old one, translate it,
and keep the ruleset in one file.
