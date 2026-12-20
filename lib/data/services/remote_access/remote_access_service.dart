/// Built-in Tailscale ("remote access") for Android: the app joins the
/// tailnet itself, with no VPN permission, so it reaches the server away
/// from home while another VPN (NordVPN, say) keeps the device's VPN slot.
///
/// The server side is the Jellyfin "Tailscale Access" plugin
/// (server-plugins/TailscaleAccess). The engine library is downloaded from
/// it only when remote access is turned on.
library;

export 'remote_access_service_stub.dart'
    if (dart.library.ffi) 'remote_access_service_io.dart';
