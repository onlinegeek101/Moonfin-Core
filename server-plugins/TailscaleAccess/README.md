# Tailscale Access (Jellyfin plugin)

Lets apps reach a Jellyfin server over Tailscale without turning on a
device-wide VPN, so another VPN can stay on. The plugin is independent of any
one app. It has three parts:

- **App devices.** A signed-in user's app calls `POST /TailscaleAccess/Enroll`
  and gets a fresh, single-use, pre-approved key tagged `tag:roxy`. The app
  runs Tailscale inside itself (userspace, with no VPN permission) and keeps
  its node identity after that. Tagged devices don't expire.
- **The engine.** `GET /TailscaleAccess/Client/{abi}` serves the Android
  engine library (`libroxytailnet.so`, about 20 MB, built from
  `native/tailnet`). `GET /TailscaleAccess/Info` lists each library's SHA-256.
  Apps download the engine only when remote access is turned on.
- **Invite links.** On the plugin page, an admin can make a device-sharing
  invite link for people who use the official Tailscale app, for example an
  iPhone running the web app.

## Setup

1. In the tailnet policy file, let the server's owner own the tag, and let
   tagged app devices reach only Jellyfin:

   ```jsonc
   "tagOwners": { "tag:roxy": ["autogroup:admin"] },
   "grants": [
     { "src": ["tag:roxy"], "dst": ["holonet"], "ip": ["tcp:8096"] }
   ]
   ```

   If Jellyfin isn't on the tailnet itself but behind a subnet router, use
   its LAN address as the `dst`, and tick "accept subnet routes" in the
   plugin.
2. Under Settings, OAuth clients, create a client with the **Auth Keys
   (write)** scope and the tag `tag:roxy`.
3. Install the plugin by unzipping `TailscaleAccess-jf10.11.zip` (or
   `-jf12.zip` for Jellyfin 12) into `<config>/plugins/TailscaleAccess_0.1.0.0/`,
   then restart Jellyfin.
4. On the plugin page, enter the OAuth client ID and secret, the server's
   tailnet address (for example `holonet:8096`), and optionally the users who
   may turn it on.
5. For invite links, also add a personal API access token from Settings,
   Keys. Tailscale won't create device invites with an OAuth token. These
   tokens expire after at most 90 days.

## API

| Call | Who | Returns |
| --- | --- | --- |
| `GET /TailscaleAccess/Info` | any signed-in user | `configured`, `allowed`, `target`, `acceptRoutes`, `controlUrl`, `clients{abi:{sha256,size,path}}` |
| `POST /TailscaleAccess/Enroll` `{DeviceName}` | allowed users | `authKey`, `expires`, `target`, `acceptRoutes`, `controlUrl` |
| `GET /TailscaleAccess/Client/{abi}` | any signed-in user | the engine library (`X-Sha256` header) |
| `POST /TailscaleAccess/Invite` `{Email?, MultiUse}` | admins | `inviteUrl` |

Newer engine builds can be dropped into
`<config>/plugins/configurations/TailscaleAccess/clients/<abi>/` (if the
plugin's data folder is there), and they take precedence over the ones in
the zip.

## Known limits (proof of concept)

- The app checks the library against the hash the server reports, so a
  library swapped on the server, or on plain-HTTP LAN traffic, would be
  loaded. Next step: sign builds and pin the public key in the app.
- The device-invite request body is taken from Tailscale's public API
  clients, not from the official reference, which couldn't be fetched. It
  is untested.
