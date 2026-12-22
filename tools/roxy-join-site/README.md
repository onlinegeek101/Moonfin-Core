# Roxy setup-link host

The only thing this site serves is `/.well-known/assetlinks.json`, which tells
Android that `https://<host>/join...` links belong to Roxy (an App Link), so
they open the app directly. The setup data lives in the link's fragment, which
browsers never send here.

Deploy the folder as-is to any static host at the root of a domain, e.g.
Cloudflare Pages (`roxy-holonet.pages.dev`). If the host changes, build Roxy
with `-P roxyJoinHost=<host> --dart-define=ROXY_JOIN_HOSTS=<host>` (CI reads
the `ROXY_JOIN_HOST` repository variable) and set `JOIN_HOST` in scarif's
`/root/scarif/roxy-invite.conf`.

The fingerprint is Roxy's release signing certificate (SHA-256). A build
signed with another key won't open these links.
