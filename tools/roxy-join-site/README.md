# Roxy setup-link host

The site serves one page, `/join/`, with an "Open Roxy" button. The button
hands the link's fragment (one-time Tailscale key and sign-in) to the app as
`roxy://join#...`. Browsers never send the fragment to the host, and the page
names no app ID, so nothing about the owner is public.

Deploy this folder as-is to any static host (e.g. Cloudflare Pages,
`roxy-holonet.pages.dev`). If the host changes, set `JOIN_HOST` in scarif's
`/root/scarif/roxy-invite.conf`; Roxy's `ROXY_JOIN_HOSTS` only matters if the
https App Link is re-enabled with an assetlinks.json.
