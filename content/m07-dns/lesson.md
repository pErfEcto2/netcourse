# The DNS resolution path

"DNS is broken" is four different faults wearing one coat. This module gives you
the four places a lookup can die and a command that tells them apart. Once you
can name the stage, the fix is usually obvious and always someone's job.

## The path a name actually takes

An application does not speak DNS. It calls `getconf`-style resolver functions,
and those consult `/etc/nsswitch.conf`:

    hosts: files mdns4_minimal [NOTFOUND=return] dns

`files` is `/etc/hosts`. It wins, always, and it is checked first. Only if
nothing matches does the query reach `dns`, which means the stub resolver reading
`/etc/resolv.conf`. On a systemd box that file usually points at 127.0.0.53, the
systemd-resolved stub, which keeps its own cache and forwards to the real
resolver. That resolver is recursive: it walks the delegation chain from the root
down, caches what it learns, and hands you an answer. At the far end sits the
authoritative server, which holds the zone and answers from it.

Five places, then, and each can fail on its own: hosts file, stub, cache,
recursive, authoritative.

The stub and the recursive resolver are split for a reason: cost. A fresh
lookup walks root, TLD and zone servers, several round trips. The recursive
resolver pays that once and then serves every client on the site from cache
until the TTL runs out. This is also why restarting an application rarely fixes
a DNS fault: the stale answer lives in a shared cache one or two stages away,
and the restart never touches it.

One misconception to kill early: two `nameserver` lines in resolv.conf are not
load balancing. The stub asks the first, waits out a timeout of about five
seconds, then tries the second. A dead first resolver does not break lookups,
it makes every uncached one hang for the timeout, which lands on your desk as
"everything is slow" and not as "DNS is down".

## getent and dig disagree on purpose

    getent hosts db.example.com
    dig +short db.example.com A

`getent` walks the whole nsswitch path, so it sees `/etc/hosts`, it applies the
`search` domains from `resolv.conf`, and it returns both A and AAAA. `dig` talks
DNS and only DNS. It ignores nsswitch, ignores `/etc/hosts`, and sends the name
as written.

So when `getent` answers and `dig` does not, the answer came from `/etc/hosts` or
from a search-domain expansion, not from the DNS you are debugging. When `dig`
answers and `getent` does not, look at `nsswitch.conf` and at what the
application's own resolver is doing. Ask both questions every time. The gap
between them is where a whole class of "it works on my machine" lives.

Search domains produce their own version of the gap. With `search corp.internal`
in resolv.conf, `getent hosts db` and `ping db` both ask the DNS for
db.corp.internal. `dig db` sends the bare label as written and reports NXDOMAIN
for a name no application ever queried. Test the exact name the application
asks, or you spend the afternoon debugging a query that never happened.

## Reading dig

The flags line is the part people skim and it carries most of the meaning:

    ;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 47199
    ;; flags: qr aa rd ra; QUERY: 1, ANSWER: 1

`qr` is a response. `rd` means you asked for recursion, `ra` means the server
offers it. `aa` means this server is authoritative for the zone: the answer came
out of a zone file, not out of a cache. An answer with `aa` came from the origin.
An answer with `ra` and no `aa` came from a resolver, possibly from its cache.

Three flags of your own are worth having in your fingers:

    dig +trace name A       walk the delegation from the root yourself, hop by hop
    dig +norecurse @server  answer only from cache, do not go and fetch
    dig +tcp name A         force TCP, to test large answers and blocked port 53

`+norecurse` against a cache is how you ask "did you already know this?" without
warming the cache. `+trace` is how you find the exact delegation step that breaks,
because it prints each referral, and a lame delegation or a wrong NS set shows up
as the hop where the answers stop making sense.

## The three failure answers

They are not interchangeable and each one names a different owner.

REFUSED is policy. The server understood you and declined. Nothing was looked up.
Somebody's ACL says you are not allowed to ask this server this question:
`allow-query`, `allow-recursion`, an `access-control` line in unbound. This is
your access, not the data.

SERVFAIL is failure. The server tried, and could not finish. Upstream timed out,
DNSSEC validation failed, the zone is expired on a secondary, the recursion hit a
dead nameserver. The data may exist. Something in the middle broke.

NXDOMAIN is success. Resolution worked perfectly and the name does not exist.
Every server in the chain agreed. Stop debugging the servers and check the name.

One line separates the first two: if `dig @resolver` gives SERVFAIL but
`dig @authoritative` gives an answer, the fault is between the resolver and the
origin, and it is not your zone data.

A fourth failure carries no status word at all: truncation. An answer too large
for the UDP packet comes back with the tc flag set, and the client retries the
same query over TCP. dig announces the retry:

    ;; Truncated, retrying in TCP mode.

A firewall that permits UDP 53 and blocks TCP 53 passes every small answer and
kills the large ones. That shows up as one name failing while the rest of DNS
works, usually a name with many addresses or a fat TXT record. `dig +tcp`
settles it in one command.

## TTL, negative caching, and "it has not propagated"

DNS does not propagate. Nothing is pushed anywhere. Records expire from caches
and then get fetched again, and the TTL is the only thing that decides when.

The migration recipe is therefore mechanical. Days before the change, drop the
record's TTL to 300 or less and wait for the old, long TTL to expire everywhere.
Make the change. Confirm it at the authoritative server with `dig @ns1 +norecurse`.
Wait one short TTL. Raise the TTL back up.

The other half is negative caching, which is what actually bites. When a name
does not exist, the resolver caches that fact too, and the lifetime comes from the
last field of the zone's SOA record, not from the record you have added:

    dig example.com SOA +noall +authority
    example.com. 3600 IN SOA ns1.example.com. hostmaster.example.com. 2026030101 7200 900 604800 3600
                                                                                                ^^^^
                                                                                     negative TTL

Add a record that somebody queried five minutes ago and the resolvers that got
NXDOMAIN will keep saying NXDOMAIN for up to that last number, whatever your new
record's TTL says. That is the whole of "the fix has not propagated yet". The
proof takes one command: if `dig @authoritative` answers and `dig @resolver` says
NXDOMAIN, you are looking at a cached negative, and you can flush it or wait it out.

## Split horizon

One name, two answers, chosen by who is asking. Internal clients get the RFC1918
address, everyone else gets the public one. BIND does this with views: each view
carries its own copy of the zone, and `match-clients` decides which view a query
falls into. The first view whose match succeeds wins, so order matters, and the
catch-all view goes last.

Two rules keep it honest. The internal view must never be reachable from outside,
which is what an ACL on the source address is for. And an authoritative server
should not offer recursion to strangers: with `recursion no`, a query for a name
outside your zones is answered REFUSED, which is correct. A server that happily
resolves the whole internet for anyone who asks is an open resolver and will be
used to amplify attacks against other people.
