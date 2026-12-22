{{flutter_js}}
{{flutter_build_config}}

// Fonts for characters the bundled ones don't cover ship in fonts/ next to the
// app (scripts/fetch-web-fonts.sh), so browsers never ask Google Fonts for them.
// No Flutter service worker: its retired one reloads every open tab when it
// activates. Roxy's own offline shell (roxy_sw.js, registered in index.html)
// takes that scope instead.
_flutter.loader.load({
  // Roxy: CanvasKit from build/web/canvaskit too, so the app needs no CDN.
  config: { fontFallbackBaseUrl: "fonts/", canvasKitBaseUrl: "canvaskit/" },
});
