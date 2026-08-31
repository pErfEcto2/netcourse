# TLS and PKI in practice

A browser tells you a site is not secure and gives you nothing to work with. The
command line gives you the whole handshake. One tool does most of the job:

    openssl s_client -connect web.example.net:443 -servername web.example.net -brief </dev/null

`-connect` says where to open the socket. `-servername` sets the SNI extension,
the name the client asks for inside the handshake. `-brief` trims the output to
protocol, cipher, peer certificate and verdict. Replace it with `-showcerts` when
you want every certificate the server sent, in order, leaf first. Add
`-alpn h2,http/1.1` to see which application protocol the server actually picks.
`</dev/null` closes stdin so the command exits instead of waiting for you to type
an HTTP request by hand.

Read the verdict first:

    Verification: OK
    Verify return code: 0 (ok)

Any other return code names the failure. Code 10 is an expired certificate, 9 is
one that is not valid yet, 20 is a chain that does not reach a trust anchor, 62
is a name mismatch. Each of those is a different repair, in a different place.

When verification fails, resist `-k`. `curl -k` does not weaken the encryption,
it skips the identity check, so you get a perfectly encrypted connection to
whoever answered the socket. Use it once, to see the page while you diagnose.
A `-k` that survives into a script turns every future man in the middle into a
success.

## Verification is four separate questions

A certificate is accepted only when all four answers are yes. Does the chain
reach a certificate the client already trusts? Does the name you asked for appear
in the certificate? Is the certificate inside its validity window right now? Is it
allowed to be used for this purpose? People say "the certificate is invalid" and
stop there. Name which of the four failed, and the fix is usually obvious.

The chain question is answered mechanically. Every certificate names its issuer
and carries a signature made with the issuer's private key. The client checks
that signature with the issuer's public key, then repeats one level up, and
stops when it reaches a certificate already sitting in its own trust store.
Trust is therefore a property of the client, not of the certificate: the same
chain can verify on one machine and fail on the next, because the two machines
hold different stores. "But it works from my laptop" is a statement about the
laptop.

## The missing intermediate

A public CA does not sign your certificate with its root. It signs with an
intermediate, and the server has to send that intermediate along with the leaf.
The trust store on the client holds the root only.

This is the fault that produces the sentence "it works in my browser but curl
fails". A browser that has already seen the intermediate on another site caches
it and repairs the chain for you. It may also follow the Authority Information
Access URL and fetch the missing certificate. Command line clients do neither.
So the browser is a bad witness. Count the certificates the server sends:

    openssl s_client -connect host:443 -servername host -showcerts </dev/null 2>/dev/null \
      | grep -c "BEGIN CERTIFICATE"

For a root, one intermediate and a leaf, the correct answer is 2. The server
sends leaf and intermediate. It never needs to send the root, because a client
that does not already have the root will not trust a copy the server hands it.

## SAN, CN and SNI

Name validation reads the subjectAltName extension. The Common Name in the
subject is a leftover from the 1990s. Chrome stopped consulting it in 2017, Go
stopped in 1.15, and no public CA will issue a certificate without a SAN. OpenSSL
is more forgiving: it still falls back to the CN when there is no SAN at all,
which means `curl` can accept a certificate that every browser rejects. Do not
learn the rule from what your client tolerates. If a SAN is present, the CN is
never consulted, so a certificate with a SAN for the wrong name fails even when
its CN is right.

    openssl x509 -in leaf.crt -noout -ext subjectAltName

Wildcards match exactly one label. `DNS:*.example.net` covers shop.example.net
and nothing else: not example.net itself, and not a.b.example.net. Move a
service one level deeper in the naming scheme and the certificate that covered
it stops matching, with an error that reads as a name mismatch against a name
that looks right at a glance.

SNI is the other half. One address can host many names, and the server has to
choose a certificate before it has seen a single byte of HTTP. It chooses on the
SNI value. Send no SNI and you get the default virtual host, which is usually the
first one defined and often not the one you wanted. That is why
`openssl s_client -connect 10.0.0.5:443` and
`openssl s_client -connect 10.0.0.5:443 -servername shop.example.net` can return
two different certificates from the same socket.

## Dates, and whose clock is wrong

"Certificate is not yet valid" has two causes, and they are not the same bug. The
certificate really is dated in the future, or your clock is behind. Tell them
apart by reading both numbers:

    date -u
    openssl x509 -in leaf.crt -noout -dates

If the machine clock agrees with the rest of the world and the certificate does
not, the certificate is wrong. If several unrelated sites all fail on dates at
once, your clock is wrong. A container that inherits a broken host clock produces
exactly this, and no amount of reissuing will fix it.

## Running a private CA

Inside a lab or a private network you are the CA. A root is a self signed
certificate whose extensions say it may sign others:

    basicConstraints = critical, CA:TRUE
    keyUsage         = critical, keyCertSign, cRLSign

A leaf carries the opposite claim, plus the name and the purpose:

    basicConstraints  = critical, CA:FALSE
    keyUsage          = critical, digitalSignature, keyEncipherment
    extendedKeyUsage  = serverAuth
    subjectAltName    = DNS:shop.lab.internal

Extensions do not travel in the CSR by default, so you pass them at signing time
with `-extfile`. Forget that file and you get a certificate with no SAN and no
constraints, signed and useless.

Check what you signed before you deploy it. `openssl verify` replays the
client's chain decision offline, with inputs you control:

    $ openssl verify -CAfile root.crt leaf.crt
    leaf.crt: OK

One command, and it fails with the same reasons a client would, before nginx is
restarted and before anyone files a ticket.

Distributing the root on Debian is two commands, and the file extension has to be
`.crt` or the script skips it:

    cp root.crt /usr/local/share/ca-certificates/lab-root.crt
    update-ca-certificates

That rebuilds `/etc/ssl/certs/ca-certificates.crt`, which curl and most other
tools read. Trusting a leaf certificate directly also makes an error go away, and
it is the wrong repair: you now have to touch every client every time that one
service rotates its key.

## Mutual TLS

Server authentication proves the server. Mutual TLS adds the reverse: the server
asks the client for a certificate and verifies it against a CA of its own
choosing. In nginx that is `ssl_client_certificate` naming the CA file and
`ssl_verify_client on`.

Read both sides. A client that sends nothing gets `400 No required SSL
certificate was sent`. A client that sends a certificate the server cannot chain
gets a different rejection, and the server log names the reason. The list of CAs
the server will accept is visible from outside, which settles the argument
quickly:

    openssl s_client -connect host:443 -servername host </dev/null 2>&1 \
      | grep -A2 "Acceptable client certificate CA names"

## Lifetimes are collapsing

The maximum certificate lifetime was 825 days, then 398. The CA/Browser Forum has
agreed a schedule that takes it to 200 days in March 2026, 100 days in 2027 and
47 days in 2029. Domain validation reuse shrinks with it.

At 47 days you cannot renew by hand. A yearly calendar reminder becomes eight
renewals a year per certificate, and every one of them has to reload a service
without dropping traffic. Renewal automation stops being a nice improvement and
becomes part of the design: issue, deploy, reload, and alert when the expiry date
stops moving.
