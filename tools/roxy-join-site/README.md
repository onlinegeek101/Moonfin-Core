# Roxy setup-link host

- `/.well-known/assetlinks.json` makes `https://<host>/join#...` an Android App
  Link, so setup links open Roxy directly. It names the neutral app id
  `app.roxy.holonet` and the release key's SHA-256 fingerprint.
- `/join/` is the fallback if the link opens in a browser instead: one
  "Open Roxy" button that hands the fragment to `roxy://join#...`.

The setup data lives in the fragment, which browsers never send here. Deploy
the folder as-is (Cloudflare Pages, `roxy-holonet.pages.dev`). If the host
changes, build Roxy with `-P roxyJoinHost=<host> --dart-define=ROXY_JOIN_HOSTS=<host>`
and set `JOIN_HOST` in scarif's `/root/scarif/roxy-invite.conf`. If the app id
changes (`-P roxyAppId=`), update assetlinks.json and the server add-on's
Allowed apps.
