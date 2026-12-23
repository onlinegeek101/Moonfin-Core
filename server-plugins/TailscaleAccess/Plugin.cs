using Jellyfin.Plugin.TailscaleAccess.Configuration;
using MediaBrowser.Common.Configuration;
using MediaBrowser.Common.Plugins;
using MediaBrowser.Model.Plugins;
using MediaBrowser.Model.Serialization;

namespace Jellyfin.Plugin.TailscaleAccess;

/// <summary>
/// Tailscale Access: lets apps reach this server over Tailscale without a
/// device-wide VPN. It hands signed-in users a fresh, tagged, single-use
/// Tailscale key, serves the client library the app runs Tailscale with,
/// and lets an admin make device-sharing invite links for people who use
/// the official Tailscale app instead. Any client can use it; it has no
/// Roxy-specific behavior.
/// </summary>
public class Plugin : BasePlugin<PluginConfiguration>, IHasWebPages
{
    public Plugin(IApplicationPaths applicationPaths, IXmlSerializer xmlSerializer)
        : base(applicationPaths, xmlSerializer)
    {
        Instance = this;
    }

    public static Plugin? Instance { get; private set; }

    public override string Name => "Tailscale Access";

    public override Guid Id => Guid.Parse("4f6c1d0e-7b2a-4c55-9a39-1f3a0c8e5d21");

    public override string Description =>
        "Reach this server over Tailscale from apps without a device-wide VPN.";

    public IEnumerable<PluginPageInfo> GetPages() =>
    [
        new PluginPageInfo
        {
            Name = Name,
            EmbeddedResourcePath = GetType().Namespace + ".Configuration.configPage.html",
        },
    ];
}
