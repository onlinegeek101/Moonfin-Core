using MediaBrowser.Model.Plugins;

namespace Jellyfin.Plugin.TailscaleAccess.Configuration;

public class PluginConfiguration : BasePluginConfiguration
{
    /// <summary>OAuth client (scope auth_keys, owning <see cref="Tags"/>) that mints device keys.</summary>
    public string OAuthClientId { get; set; } = string.Empty;

    public string OAuthClientSecret { get; set; } = string.Empty;

    /// <summary>Space- or comma-separated tags every app device gets, e.g. "tag:roxy".</summary>
    public string Tags { get; set; } = "tag:roxy";

    /// <summary>Where apps connect on the tailnet, as host:port, e.g. "holonet:8096" or "100.101.102.103:8096".</summary>
    public string TargetAddress { get; set; } = string.Empty;

    /// <summary>Whether app devices accept subnet routes, for a TargetAddress that is a LAN address behind a subnet router.</summary>
    public bool AcceptRoutes { get; set; }

    /// <summary>Custom control server (e.g. Headscale). Empty means Tailscale's.</summary>
    public string ControlUrl { get; set; } = string.Empty;

    /// <summary>
    /// Android app ids (sent as the X-Tailscale-Access-App header) that may
    /// use the plugin. Other Jellyfin clients get 403 from every endpoint
    /// except the admin invite. Empty allows any app.
    /// </summary>
    public string AllowedApps { get; set; } = "io.github.onlinegeek101.roxy, io.github.onlinegeek101.roxy.beta";

    /// <summary>Jellyfin user ids allowed to turn on remote access. Empty allows every user.</summary>
    public string[] AllowedUserIds { get; set; } = [];

    /// <summary>How long a handed-out key stays usable, in seconds. It is single-use either way.</summary>
    public int KeyExpirySeconds { get; set; } = 600;

    /// <summary>
    /// A user-owned Tailscale API access token, needed only for invite links:
    /// Tailscale refuses device invites from OAuth client tokens. These
    /// tokens expire (at most 90 days).
    /// </summary>
    public string ApiAccessToken { get; set; } = string.Empty;

    /// <summary>Tailscale hostname of the device invite links share. Defaults to TargetAddress's host.</summary>
    public string ShareDeviceName { get; set; } = string.Empty;
}
